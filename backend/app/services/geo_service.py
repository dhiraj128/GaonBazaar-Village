import math
import httpx
from typing import Tuple, Optional, List, Dict, Any
from app.core.config import settings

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
        or addr.get("town")
        or addr.get("city")
        or addr.get("municipality")
        or addr.get("suburb")
        or ""
    )
    tola = (
        addr.get("neighbourhood")
        or addr.get("quarter")
        or addr.get("residential")
        or addr.get("isolated_dwelling")
        or ""
    )
    if not tola and addr.get("hamlet") and addr.get("village"):
        tola = addr.get("hamlet") or ""
    block = addr.get("county") or addr.get("subdistrict") or addr.get("state_district") or ""
    district = addr.get("state_district") or addr.get("city_district") or addr.get("county") or ""
    panchayat = addr.get("village") or addr.get("suburb") or ""
    post_office = addr.get("suburb") or addr.get("town") or ""
    state = addr.get("state") or ""
    pin_code = addr.get("postcode") or ""
    display_name = item.get("display_name") or ", ".join(
        [p for p in [tola, village, block, district, state, pin_code] if p]
    )
    return {
        "display_name": display_name,
        "formatted_address": display_name,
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
        "street": addr.get("road") or addr.get("pedestrian") or addr.get("street") or addr.get("residential") or "",
        "landmark": addr.get("road") or addr.get("amenity") or "",
        "source": "nominatim",
    }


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
        "landmark": _find("route", "point_of_interest"),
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
                parsed["latitude"] = lat
                parsed["longitude"] = lng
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
