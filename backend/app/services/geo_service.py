import math
import re
import httpx
from typing import Tuple, Optional, List, Dict, Any
from app.core.config import settings

_HIGHWAY_LABEL_RE = re.compile(
    r"(?:^|\b)(?:NH|SH|MDR|AH|NE)[-\s]*\d+[A-Z]?(?:\b|$)|\b(?:national\s+highway|state\s+highway|expressway)\b",
    re.IGNORECASE,
)


def _is_highway_label(value: Optional[str]) -> bool:
    text = (value or "").strip()
    return bool(text and _HIGHWAY_LABEL_RE.search(text))


def _sanitize_landmark(value: Optional[str]) -> str:
    text = (value or "").strip()
    if not text or _is_highway_label(text):
        return ""
    return text

# Known coordinates for internal Haversine helper fallback only (never exposed as hardcoded user suggestions)
PILOT_LOCALITIES = [
    {
        "name": "Chaturshi",
        "latitude": 26.2230,
        "longitude": 85.3520,
        "block": "Minapur",
        "district": "Muzaffarpur",
        "landmark": "Near Gram Panchayat Bhavan"
    },
    {
        "name": "Benaghara",
        "latitude": 26.2080,
        "longitude": 85.3370,
        "block": "Minapur",
        "district": "Muzaffarpur",
        "landmark": "Near Middle School"
    },
    {
        "name": "Sivay Patti",
        "latitude": 26.2310,
        "longitude": 85.3610,
        "block": "Minapur",
        "district": "Muzaffarpur",
        "landmark": "Near Shiv Mandir Chowk"
    },
]

def calculate_haversine_distance(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """
    Calculate the great circle distance in kilometers between two points
    on the earth (specified in decimal degrees) using Haversine formula.
    """
    R = 6371.0 # Earth radius in kilometers

    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lon2 - lon1)

    a = (
        math.sin(delta_phi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(delta_lambda / 2.0) ** 2
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))
    distance = R * c
    return round(distance, 2)

def is_within_service_radius(store_lat: float, store_lon: float, customer_lat: float, customer_lon: float) -> Tuple[bool, float]:
    """
    Strictly verifies if distance is <= MAX_DELIVERY_RADIUS_KM (8.0 km).
    Returns (is_serviceable, distance_km).
    """
    dist = calculate_haversine_distance(store_lat, store_lon, customer_lat, customer_lon)
    return dist <= settings.MAX_DELIVERY_RADIUS_KM, dist

def get_nearest_pilot_locality(lat: float, lon: float) -> Tuple[Optional[dict], float]:
    """
    Finds the closest known pilot locality in Minapur block.
    """
    closest_loc = None
    min_dist = float("inf")
    for loc in PILOT_LOCALITIES:
        dist = calculate_haversine_distance(lat, lon, loc["latitude"], loc["longitude"])
        if dist < min_dist:
            min_dist = dist
            closest_loc = loc
    return closest_loc, min_dist


def _parse_nominatim_address(item: Dict[str, Any]) -> Dict[str, Any]:
    addr = item.get("address") or {}
    lat = float(item.get("lat") or 0.0)
    lng = float(item.get("lon") or 0.0)
    village = (
        addr.get("village")
        or addr.get("hamlet")
        or addr.get("village_district")
        or addr.get("suburb")
        or addr.get("neighbourhood")
        or addr.get("town")
        or addr.get("city")
        or addr.get("municipality")
        or ""
    )
    tola = (
        addr.get("neighbourhood")
        or addr.get("quarter")
        or addr.get("residential")
        or addr.get("isolated_dwelling")
        or ""
    )
    if tola and tola.lower() == village.lower():
        tola = ""
    if not tola and addr.get("hamlet") and addr.get("village"):
        tola = addr.get("hamlet") or ""
    block = addr.get("county") or addr.get("subdistrict") or ""
    district = addr.get("state_district") or addr.get("city_district") or addr.get("county") or ""
    panchayat = addr.get("village") or addr.get("suburb") or ""
    post_office = addr.get("suburb") or addr.get("town") or ""
    state = addr.get("state") or ""
    pin_code = addr.get("postcode") or ""
    raw_road = (addr.get("road") or addr.get("pedestrian") or addr.get("street") or addr.get("residential") or "").strip()
    raw_landmark = (
        addr.get("amenity")
        or addr.get("building")
        or addr.get("shop")
        or addr.get("place_of_worship")
        or addr.get("school")
        or addr.get("hospital")
        or (raw_road if not _is_highway_label(raw_road) else "")
        or ""
    )
    landmark = _sanitize_landmark(raw_landmark)
    display_parts = [p for p in [tola, village, block, district, state, pin_code] if p]
    seen_parts: List[str] = []
    for part in display_parts:
        if not any(part.lower() == s.lower() for s in seen_parts):
            seen_parts.append(part)
    display_name = item.get("display_name") or ", ".join(seen_parts)
    return {
        "display_name": display_name,
        "formatted_address": ", ".join(seen_parts) if seen_parts else display_name,
        "latitude": lat,
        "longitude": lng,
        "village": village,
        "tola": tola,
        "panchayat": panchayat,
        "post_office": post_office,
        "block": block,
        "district": district,
        "state": state,
        "pin_code": pin_code,
        "street": raw_road,
        "landmark": landmark,
        "source": "nominatim",
    }


async def lookup_indian_pincode(pin_code: str) -> Dict[str, Any]:
    """Queries India Post official directory for post offices, block, district, and state matching a 6-digit PIN."""
    pin = re.sub(r"\D", "", pin_code or "")
    if len(pin) != 6:
        return {"pin_code": pin, "post_offices": [], "verified": False}
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            resp = await client.get(f"https://api.postalpincode.in/pincode/{pin}")
        if resp.status_code == 200:
            payload = resp.json()
            if isinstance(payload, list) and payload:
                entry = payload[0]
                if entry.get("Status") == "Success" and isinstance(entry.get("PostOffice"), list):
                    offices = [
                        {
                            "name": po.get("Name") or "",
                            "branch_type": po.get("BranchType") or "",
                            "block": po.get("Block") or "",
                            "district": po.get("District") or "",
                            "state": po.get("State") or "",
                            "pincode": po.get("Pincode") or pin,
                        }
                        for po in entry["PostOffice"]
                        if po.get("Name")
                    ]
                    return {"pin_code": pin, "post_offices": offices, "verified": bool(offices)}
    except Exception:
        pass
    return {"pin_code": pin, "post_offices": [], "verified": False}


def _parse_google_result(result: Dict[str, Any]) -> Dict[str, Any]:
    geom = (result.get("geometry") or {}).get("location") or {}
    lat = float(geom.get("lat") or 0.0)
    lng = float(geom.get("lng") or 0.0)
    comps = result.get("address_components") or []

    def _find(*types: str) -> str:
        for t in types:
            for c in comps:
                if t in (c.get("types") or []):
                    return c.get("long_name") or ""
        return ""

    tola = _find("sublocality_level_2", "neighborhood", "sublocality_level_3")
    village = _find("locality", "sublocality_level_1", "administrative_area_level_4")
    block = _find("administrative_area_level_3")
    district = _find("administrative_area_level_2")
    state = _find("administrative_area_level_1")
    pin_code = _find("postal_code")
    formatted = result.get("formatted_address") or result.get("name") or ""
    if not village and result.get("name"):
        village = result.get("name")
    return {
        "display_name": formatted,
        "formatted_address": formatted,
        "latitude": lat,
        "longitude": lng,
        "village": village,
        "tola": tola,
        "panchayat": "",
        "post_office": _find("sublocality_level_1"),
        "block": block,
        "district": district,
        "state": state,
        "pin_code": pin_code,
        "street": _find("street_address", "route"),
        "landmark": _sanitize_landmark(_find("premise", "point_of_interest", "establishment")),
        "source": "google",
    }


async def search_places(
    query: str,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
) -> Dict[str, Any]:
    q = (query or "").strip()
    if len(q) < 2:
        return {"results": [], "source": "none"}

    google_key = settings.RESOLVED_GOOGLE_MAPS_API_KEY
    headers = {"User-Agent": "GaonBazaarVillageApp/1.0 (+https://www.apnagaonbazaar.in)"}

    if google_key:
        try:
            params: Dict[str, Any] = {
                "query": q,
                "region": "in",
                "key": google_key,
            }
            if lat is not None and lng is not None:
                params["location"] = f"{lat},{lng}"
                params["radius"] = 50000
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.get(
                    "https://maps.googleapis.com/maps/api/place/textsearch/json",
                    params=params,
                )
            if resp.status_code == 200:
                payload = resp.json()
                if payload.get("status") in ("OK", "ZERO_RESULTS"):
                    results = [_parse_google_result(r) for r in (payload.get("results") or [])[:8]]
                    return {"results": results, "source": "google"}
        except Exception:
            pass

    try:
        params = {
            "q": q,
            "format": "jsonv2",
            "addressdetails": 1,
            "countrycodes": "in",
            "limit": 8,
            "accept-language": "en",
        }
        async with httpx.AsyncClient(timeout=8.0, headers=headers) as client:
            resp = await client.get("https://nominatim.openstreetmap.org/search", params=params)
        if resp.status_code == 200:
            items = resp.json()
            if isinstance(items, list):
                results = [_parse_nominatim_address(item) for item in items[:8]]
                return {"results": results, "source": "nominatim"}
    except Exception:
        pass

    return {
        "results": [],
        "source": "unavailable",
        "warning": "Place search service is currently unreachable. Move map pin or enter address manually.",
    }


async def reverse_geocode_location(lat: float, lng: float) -> Dict[str, Any]:
    google_key = settings.RESOLVED_GOOGLE_MAPS_API_KEY
    headers = {"User-Agent": "GaonBazaarVillageApp/1.0 (+https://www.apnagaonbazaar.in)"}

    if google_key:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.get(
                    "https://maps.googleapis.com/maps/api/geocode/json",
                    params={"latlng": f"{lat},{lng}", "key": google_key},
                )
            if resp.status_code == 200:
                payload = resp.json()
                if payload.get("status") == "OK" and payload.get("results"):
                    parsed = _parse_google_result(payload["results"][0])
                    parsed["latitude"] = lat
                    parsed["longitude"] = lng
                    return parsed
        except Exception:
            pass

    try:
        parsed: Optional[Dict[str, Any]] = None
        async with httpx.AsyncClient(timeout=8.0, headers=headers) as client:
            resp = await client.get(
                "https://nominatim.openstreetmap.org/reverse",
                params={
                    "lat": lat,
                    "lon": lng,
                    "format": "jsonv2",
                    "addressdetails": 1,
                    "zoom": 18,
                    "accept-language": "en",
                },
            )
            if resp.status_code == 200:
                item = resp.json()
                if isinstance(item, dict) and not item.get("error"):
                    parsed = _parse_nominatim_address(item)

            # Rural enrichment pass: if village/locality or pin_code missing at zoom=18, query zoom=14 + Photon
            if not parsed or not (parsed.get("village") or "").strip() or not (parsed.get("pin_code") or "").strip():
                resp14 = await client.get(
                    "https://nominatim.openstreetmap.org/reverse",
                    params={
                        "lat": lat,
                        "lon": lng,
                        "format": "jsonv2",
                        "addressdetails": 1,
                        "zoom": 14,
                        "accept-language": "en",
                    },
                )
                if resp14.status_code == 200:
                    item14 = resp14.json()
                    if isinstance(item14, dict) and not item14.get("error"):
                        p14 = _parse_nominatim_address(item14)
                        if not parsed:
                            parsed = p14
                        else:
                            for k in ("village", "panchayat", "post_office", "block", "district", "state", "pin_code"):
                                if not (parsed.get(k) or "").strip() and (p14.get(k) or "").strip():
                                    parsed[k] = p14[k]

            if not parsed or not (parsed.get("village") or "").strip():
                try:
                    p_resp = await client.get(
                        "https://photon.komoot.io/reverse",
                        params={"lat": lat, "lon": lng, "lang": "en"},
                    )
                    if p_resp.status_code == 200:
                        feats = (p_resp.json() or {}).get("features") or []
                        if feats and isinstance(feats[0], dict):
                            props = feats[0].get("properties") or {}
                            if not parsed:
                                parsed = {
                                    "display_name": props.get("name") or "",
                                    "formatted_address": "",
                                    "latitude": lat,
                                    "longitude": lng,
                                    "village": "",
                                    "tola": "",
                                    "panchayat": "",
                                    "post_office": "",
                                    "block": "",
                                    "district": "",
                                    "state": "",
                                    "pin_code": "",
                                    "street": "",
                                    "landmark": "",
                                    "source": "photon",
                                }
                            cand_locality = (
                                props.get("locality")
                                or props.get("district")
                                or props.get("city")
                                or props.get("name")
                                or ""
                            ).strip()
                            if cand_locality and not _is_highway_label(cand_locality) and not (parsed.get("village") or "").strip():
                                parsed["village"] = cand_locality
                            if not (parsed.get("pin_code") or "").strip() and props.get("postcode"):
                                parsed["pin_code"] = str(props["postcode"]).strip()
                            if not (parsed.get("state") or "").strip() and props.get("state"):
                                parsed["state"] = str(props["state"]).strip()
                            if not (parsed.get("district") or "").strip() and props.get("county"):
                                parsed["district"] = str(props["county"]).strip()
                except Exception:
                    pass

        if parsed:
            parsed["latitude"] = lat
            parsed["longitude"] = lng
            parsed["landmark"] = _sanitize_landmark(parsed.get("landmark"))
            pin = (parsed.get("pin_code") or "").strip()
            if len(re.sub(r"\D", "", pin)) == 6:
                postal = await lookup_indian_pincode(pin)
                if postal.get("post_offices"):
                    parsed["postal_post_offices"] = postal["post_offices"]
                    first_po = postal["post_offices"][0]
                    if not (parsed.get("post_office") or "").strip():
                        parsed["post_office"] = first_po.get("name") or ""
                    if not (parsed.get("block") or "").strip() and first_po.get("block") and first_po.get("block") != "NA":
                        parsed["block"] = first_po["block"]
                    if not (parsed.get("district") or "").strip() and first_po.get("district"):
                        parsed["district"] = first_po["district"]
            summary_parts = [
                p for p in [
                    parsed.get("tola"),
                    parsed.get("village"),
                    parsed.get("block"),
                    parsed.get("district"),
                    parsed.get("state"),
                    parsed.get("pin_code"),
                ]
                if p and str(p).strip()
            ]
            dedup_parts: List[str] = []
            for sp in summary_parts:
                s = str(sp).strip()
                if not any(s.lower() == d.lower() for d in dedup_parts):
                    dedup_parts.append(s)
            if dedup_parts:
                parsed["formatted_address"] = ", ".join(dedup_parts)
                if not parsed.get("display_name"):
                    parsed["display_name"] = parsed["formatted_address"]
            return parsed
    except Exception:
        pass

    return {
        "display_name": f"{lat:.5f}, {lng:.5f}",
        "formatted_address": "",
        "latitude": lat,
        "longitude": lng,
        "village": "",
        "tola": "",
        "panchayat": "",
        "post_office": "",
        "block": "",
        "district": "",
        "state": "",
        "pin_code": "",
        "street": "",
        "landmark": "",
        "source": "coordinates",
    }
