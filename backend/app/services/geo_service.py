import asyncio
import difflib
import logging
import math
import re
import time
import unicodedata
import httpx
from typing import Tuple, Optional, List, Dict, Any
from app.core.config import settings

_ROUTE_CACHE: Dict[Tuple[float, float, float, float], Tuple[float, float, str]] = {}
_ROUTE_DETAILS_CACHE: Dict[Tuple[float, float, float, float], Tuple[float, float, Optional[int], str, List[List[float]]]] = {}
_ROUTE_CACHE_TTL_SECONDS = 300.0
_PINCODE_CACHE: Dict[str, Tuple[float, Dict[str, Any]]] = {}
_PINCODE_CACHE_TTL_SECONDS = 86400.0
_POSTOFFICE_NAME_CACHE: Dict[str, Tuple[float, List[Dict[str, Any]]]] = {}
_SEARCH_CACHE: Dict[Tuple[str, Optional[float], Optional[float]], Tuple[float, Dict[str, Any]]] = {}
_SEARCH_CACHE_TTL_SECONDS = 300.0
_NEARBY_CACHE: Dict[Tuple[float, float, str], Tuple[float, Dict[str, Any]]] = {}
_NEARBY_CACHE_TTL_SECONDS = 600.0
_SHARED_HTTP_LIMITS = httpx.Limits(max_keepalive_connections=20, max_connections=40, keepalive_expiry=60.0)


def _geo_cache_enabled() -> bool:
    return (
        not getattr(settings, "TESTING", False)
        and str(getattr(settings, "ENVIRONMENT", "")).lower() != "test"
    )


def _strip_accents(text: Optional[str]) -> str:
    raw = str(text or "").strip()
    if not raw:
        return ""
    norm = unicodedata.normalize("NFKD", raw)
    return "".join(ch for ch in norm if not unicodedata.combining(ch))


def _is_same_place_name(a: Optional[str], b: Optional[str]) -> bool:
    na = re.sub(r"[^a-z0-9\u0900-\u097f]+", " ", _strip_accents(a).lower()).strip()
    nb = re.sub(r"[^a-z0-9\u0900-\u097f]+", " ", _strip_accents(b).lower()).strip()
    return bool(na and nb and na == nb)


def _is_known_district_alias(value: Optional[str], district: Optional[str]) -> bool:
    if not value or not district:
        return False
    if _is_same_place_name(value, district):
        return True
    v_norm = _strip_accents(value).lower().strip()
    d_norm = _strip_accents(district).lower().strip()
    equiv_pairs = (
        ({"purba champaran", "east champaran", "purvi champaran"}, {"purba champaran", "east champaran", "purvi champaran"}),
        ({"paschim champaran", "west champaran", "pashchim champaran"}, {"paschim champaran", "west champaran", "pashchim champaran"}),
        ({"prayagraj", "allahabad"}, {"prayagraj", "allahabad"}),
        ({"bengaluru", "bangalore"}, {"bengaluru", "bangalore"}),
        ({"gurugram", "gurgaon"}, {"gurugram", "gurgaon"}),
        ({"ahmednagar", "ahilyanagar"}, {"ahmednagar", "ahilyanagar"}),
    )
    for g1, _ in equiv_pairs:
        if v_norm in g1 and d_norm in g1:
            return True
    return False

_logger = logging.getLogger(__name__)

_PLUS_CODE_RE = re.compile(r"^[A-Z0-9]{4}\+[A-Z0-9]{2,4}$")

_LAST_GEO_DIAGNOSTICS: Dict[str, Any] = {
    "places_search": {"provider": "none", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
    "places_nearby": {"provider": "none", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
    "reverse_geocode": {"provider": "none", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
}

_LAST_GOOGLE_DIAGNOSTICS: Dict[str, Any] = {
    "places_search": {"provider": "google", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
    "places_nearby": {"provider": "google", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
    "reverse_geocode": {"provider": "google", "status": "not_run", "http_status": None, "detail": None, "reason": None, "caller_ip": None},
}

_API_KEY_SECRET_RE = re.compile(r"AIza[0-9A-Za-z_-]{10,}|([?&]key=)[^&\s\"']+", re.IGNORECASE)
_IP_IN_MSG_RE = re.compile(r"\b(\d{1,3}(?:\.\d{1,3}){3})\b")


def _sanitize_provider_error(raw: Any, max_len: int = 240) -> str:
    text = str(raw or "").strip()
    if not text:
        return ""
    text = _API_KEY_SECRET_RE.sub("[REDACTED]", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text[:max_len]


def _extract_google_v1_error(payload: Any, fallback_http: Optional[int]) -> Tuple[str, str, Optional[str], Optional[str]]:
    if not isinstance(payload, dict):
        return (f"HTTP_{fallback_http}" if fallback_http else "UNKNOWN"), "", None, None
    err_obj = payload.get("error")
    if not isinstance(err_obj, dict):
        return (f"HTTP_{fallback_http}" if fallback_http else "UNKNOWN"), "", None, None
    err_status = str(err_obj.get("status") or (f"HTTP_{fallback_http}" if fallback_http else "UNKNOWN"))
    detail = _sanitize_provider_error(err_obj.get("message"))
    reason: Optional[str] = None
    caller_ip: Optional[str] = None
    for det in err_obj.get("details") or []:
        if not isinstance(det, dict):
            continue
        if not reason and det.get("reason"):
            reason = _sanitize_provider_error(det.get("reason"), 80)
        meta = det.get("metadata")
        if isinstance(meta, dict):
            if not caller_ip and meta.get("callerIp"):
                caller_ip = _sanitize_provider_error(meta.get("callerIp"), 64)
            svc = meta.get("service")
            if svc and svc not in detail:
                detail = _sanitize_provider_error(f"{detail} [service={svc}]")
    if not caller_ip and detail:
        m = _IP_IN_MSG_RE.search(detail)
        if m:
            caller_ip = m.group(1)
    return err_status, detail, reason, caller_ip


def _record_geo_diagnostic(
    op: str,
    provider: str,
    status: str,
    http_status: Optional[int] = None,
    *,
    detail: Optional[str] = None,
    reason: Optional[str] = None,
    caller_ip: Optional[str] = None,
) -> None:
    entry = {
        "provider": provider,
        "status": str(status)[:64],
        "http_status": http_status,
        "detail": _sanitize_provider_error(detail) or None,
        "reason": (_sanitize_provider_error(reason, 80) or None) if reason else None,
        "caller_ip": (_sanitize_provider_error(caller_ip, 64) or None) if caller_ip else None,
    }
    _LAST_GEO_DIAGNOSTICS[op] = entry
    if provider == "google":
        _LAST_GOOGLE_DIAGNOSTICS[op] = dict(entry)


def _classify_google_diagnosis(ops: Dict[str, Any]) -> str:
    reasons = {
        str(v.get("reason") or "").strip().lower()
        for v in ops.values()
        if isinstance(v, dict) and v.get("reason")
    }
    statuses = {
        str(v.get("status") or "").strip().lower()
        for v in ops.values()
        if isinstance(v, dict) and v.get("status")
    }
    details = " ".join(
        str(v.get("detail") or "").strip().lower()
        for v in ops.values()
        if isinstance(v, dict) and v.get("detail")
    )

    if "billing_disabled" in reasons or "billing" in details:
        return "Google Cloud Billing is disabled or unlinked on the project."
    if reasons & {"api_key_android_app_blocked", "api_key_ios_app_blocked", "api_key_http_referrer_blocked"} or any(
        p in details for p in ("android client application", "ios client application", "referer", "referrer")
    ):
        return "Render backend key has Android/HTTP-referrer restriction; backend needs a server key (None/IP restriction)."
    if "api_key_ip_address_blocked" in reasons or any(
        p in details for p in ("requests from ip", "ip, site or mobile application", "ip address")
    ):
        return "Google backend key has an IP restriction rejecting Render's outbound IP."
    if "api_key_service_blocked" in reasons or "service_disabled" in reasons or any(
        p in details
        for p in (
            "requests to this api",
            "has not been used in project",
            "is disabled",
            "not authorized to use this api",
        )
    ):
        return "Required Google API (Geocoding API or Places API (New)) is not enabled or is excluded by the backend key's API restrictions."
    if "api_key_invalid" in reasons or "api key not valid" in details:
        return "Google Maps server API key is invalid."
    if "missing_key" in statuses:
        return "Google Maps server API key environment variable is missing on Render."
    if statuses == {"not_run"}:
        return "Run /api/v1/addresses/geo-status?probe=1 to probe Google Geocoding and Places API (New)."
    if ops and all(
        isinstance(v, dict) and v.get("provider") == "google" and v.get("status") == "OK"
        for v in ops.values()
    ):
        return "Google Geocoding API and Places API (New) are operational."
    return "Check upstream provider error details."


def get_geo_diagnostics() -> Dict[str, Any]:
    """Returns non-secret operational telemetry for geocoding and Places API (New)."""
    ops = {k: dict(v) for k, v in _LAST_GEO_DIAGNOSTICS.items()}
    google_ops = {k: dict(v) for k, v in _LAST_GOOGLE_DIAGNOSTICS.items()}
    return {
        "google_key_configured": bool(settings.RESOLVED_GOOGLE_MAPS_API_KEY),
        "google_key_env_source": settings.GOOGLE_MAPS_KEY_ENV_SOURCE,
        "places_api": "places.googleapis.com/v1/places:searchText",
        "places_nearby_api": "places.googleapis.com/v1/places:searchNearby",
        "geocoding_api": "maps.googleapis.com/maps/api/geocode/json",
        "operations": ops,
        "google_operations": google_ops,
        "diagnosis_hint": _classify_google_diagnosis(google_ops),
    }


async def probe_geo_providers() -> Dict[str, Any]:
    """Runs a sanitized live probe of Google Geocoding, Places (New), and egress IP."""
    outbound_ip: Optional[str] = None
    try:
        async with httpx.AsyncClient(timeout=3.0) as client:
            ip_resp = await client.get("https://api.ipify.org?format=json")
            if ip_resp.status_code == 200:
                outbound_ip = str((ip_resp.json() or {}).get("ip") or "").strip() or None
    except Exception:
        pass

    try:
        await reverse_geocode_location(26.32455, 85.26390)
    except Exception:
        pass
    try:
        await search_places("Chaturshi", lat=26.32455, lng=85.26390)
    except Exception:
        pass
    try:
        await fetch_nearby_references(26.32455, 85.26390, current_village="Chaturshi", current_block="Minapur")
    except Exception:
        pass

    diag = get_geo_diagnostics()
    diag["outbound_ip"] = outbound_ip
    return diag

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

def has_valid_coordinates(lat: Optional[float], lon: Optional[float]) -> bool:
    """Validates geographic coordinates, rejecting missing values, NaNs, out-of-range values, and (0.0, 0.0)."""
    if lat is None or lon is None:
        return False
    try:
        lat_f = float(lat)
        lon_f = float(lon)
    except (TypeError, ValueError):
        return False
    if not (math.isfinite(lat_f) and math.isfinite(lon_f)):
        return False
    if abs(lat_f) < 1e-6 and abs(lon_f) < 1e-6:
        return False
    return abs(lat_f) <= 90.0 and abs(lon_f) <= 180.0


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


def try_calculate_haversine_distance(
    lat1: Optional[float],
    lon1: Optional[float],
    lat2: Optional[float],
    lon2: Optional[float],
) -> Optional[float]:
    """Safely computes Haversine straight-line distance in km, returning None when either point lacks valid coordinates."""
    if not has_valid_coordinates(lat1, lon1) or not has_valid_coordinates(lat2, lon2):
        return None
    return calculate_haversine_distance(float(lat1), float(lon1), float(lat2), float(lon2))


def estimate_delivery_minutes(
    distance_km: Optional[float],
    *,
    include_prep_buffer: bool = False,
) -> Optional[int]:
    """
    Dynamically estimates travel/delivery duration in minutes from straight-line distance.
    Assumes ~20 km/h rural bike speed (~3 min/km) plus optional store prep buffer when pre-pickup.
    Returns None when distance is unavailable.
    """
    if distance_km is None:
        return None
    dist = max(0.0, float(distance_km))
    if include_prep_buffer:
        return max(10, min(90, int(round(10.0 + dist * 3.0))))
    buffer_mins = 2.0 if dist > 0.1 else 0.0
    return max(1, min(90, int(round(dist * 3.0 + buffer_mins))))


def resolve_store_delivery_radius_km(store: Any = None, fallback_km: Optional[float] = None) -> float:
    """Resolve effective delivery radius for a store (store-specific > platform default)."""
    default_km = float(
        fallback_km
        if fallback_km is not None and float(fallback_km) > 0
        else (getattr(settings, "MAX_DELIVERY_RADIUS_KM", None) or getattr(settings, "DEFAULT_DELIVERY_RADIUS_KM", 8.0) or 8.0)
    )
    max_cap = float(getattr(settings, "MAX_CONFIGURABLE_DELIVERY_RADIUS_KM", 50.0) or 50.0)
    if store is not None:
        raw_store = getattr(store, "delivery_radius_km", None)
        if raw_store is not None:
            try:
                val = float(raw_store)
                if val > 0:
                    return round(min(val, max_cap), 2)
            except (TypeError, ValueError):
                pass
    return round(min(default_km, max_cap), 2)


def is_within_service_radius(
    store_lat: float,
    store_lon: float,
    customer_lat: float,
    customer_lon: float,
    *,
    max_radius_km: Optional[float] = None,
) -> Tuple[bool, float]:
    """
    Strictly verifies if straight-line Haversine distance is <= effective store/platform radius.
    Returns (is_serviceable, distance_km).
    """
    limit = float(max_radius_km) if max_radius_km is not None and float(max_radius_km) > 0 else float(settings.MAX_DELIVERY_RADIUS_KM)
    dist = calculate_haversine_distance(store_lat, store_lon, customer_lat, customer_lon)
    return dist <= limit, dist


def _decode_encoded_polyline(encoded: str) -> List[List[float]]:
    """Decode a Google Maps encoded polyline string into [[lat, lng], ...] coordinates."""
    if not encoded:
        return []
    coords: List[List[float]] = []
    index = 0
    lat = 0
    lng = 0
    length = len(encoded)
    try:
        while index < length:
            shift = 0
            result = 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            lat += ~(result >> 1) if (result & 1) else (result >> 1)

            shift = 0
            result = 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            lng += ~(result >> 1) if (result & 1) else (result >> 1)
            coords.append([round(lat / 1e5, 6), round(lng / 1e5, 6)])
    except Exception:
        return []
    return coords


def _parse_google_duration_minutes(raw_duration: Any) -> Optional[int]:
    if not isinstance(raw_duration, str):
        return None
    m = re.match(r"^(\d+(?:\.\d+)?)s$", raw_duration.strip())
    if not m:
        return None
    secs = float(m.group(1))
    return max(1, int(math.ceil(secs / 60.0)))


async def calculate_road_route_details(
    origin_lat: float,
    origin_lon: float,
    dest_lat: float,
    dest_lon: float,
) -> Dict[str, Any]:
    """
    Compute real road-route distance, ETA duration, and decoded road polyline points
    using Google Routes API / OSRM with bounded timeouts and deterministic Haversine fallback.
    """
    straight_km = calculate_haversine_distance(origin_lat, origin_lon, dest_lat, dest_lon)
    if straight_km < 0.05 or getattr(settings, "TESTING", False) or str(getattr(settings, "ENVIRONMENT", "")).lower() == "test":
        return {
            "distance_km": straight_km,
            "duration_minutes": None,
            "source": "approximate_straight_line",
            "route_points": [],
        }

    cache_key = (round(origin_lat, 4), round(origin_lon, 4), round(dest_lat, 4), round(dest_lon, 4))
    now_ts = time.time()
    cached = _ROUTE_DETAILS_CACHE.get(cache_key)
    if cached and (now_ts - cached[0]) < 180.0:
        return {
            "distance_km": cached[1],
            "duration_minutes": cached[2],
            "source": cached[3],
            "route_points": cached[4],
        }

    # 1. Try Google Routes API with polyline & duration
    gmaps_key = getattr(settings, "RESOLVED_GOOGLE_MAPS_API_KEY", "") or ""
    if gmaps_key:
        try:
            async with httpx.AsyncClient(timeout=2.8) as client:
                resp = await client.post(
                    "https://routes.googleapis.com/directions/v2:computeRoutes",
                    headers={
                        "X-Goog-Api-Key": gmaps_key,
                        "X-Goog-FieldMask": "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline",
                        "Content-Type": "application/json",
                    },
                    json={
                        "origin": {"location": {"latLng": {"latitude": origin_lat, "longitude": origin_lon}}},
                        "destination": {"location": {"latLng": {"latitude": dest_lat, "longitude": dest_lon}}},
                        "travelMode": "TWO_WHEELER",
                    },
                )
            if resp.status_code == 200:
                routes = (resp.json() or {}).get("routes") or []
                if routes and routes[0].get("distanceMeters") is not None:
                    r0 = routes[0]
                    road_km = round(max(straight_km, float(r0["distanceMeters"]) / 1000.0), 2)
                    dur_mins = _parse_google_duration_minutes(r0.get("duration"))
                    encoded = ((r0.get("polyline") or {}).get("encodedPolyline") or "").strip()
                    pts = _decode_encoded_polyline(encoded)
                    _ROUTE_DETAILS_CACHE[cache_key] = (now_ts, road_km, dur_mins, "google_routes", pts)
                    _ROUTE_CACHE[cache_key] = (now_ts, road_km, "google_routes")
                    return {
                        "distance_km": road_km,
                        "duration_minutes": dur_mins,
                        "source": "google_routes",
                        "route_points": pts,
                    }
        except Exception as exc:
            _logger.debug("Google Routes API route details fallback to OSRM/Haversine: %s", exc)

    # 2. Try OSRM road router with GeoJSON geometry
    try:
        async with httpx.AsyncClient(timeout=2.8) as client:
            url = (
                f"https://router.project-osrm.org/route/v1/driving/"
                f"{origin_lon:.6f},{origin_lat:.6f};{dest_lon:.6f},{dest_lat:.6f}"
                "?overview=simplified&geometries=geojson"
            )
            resp = await client.get(url)
        if resp.status_code == 200:
            routes = (resp.json() or {}).get("routes") or []
            if routes and routes[0].get("distance") is not None:
                r0 = routes[0]
                road_km = round(max(straight_km, float(r0["distance"]) / 1000.0), 2)
                raw_dur = r0.get("duration")
                dur_mins = max(1, int(math.ceil(float(raw_dur) / 60.0))) if isinstance(raw_dur, (int, float)) else None
                raw_coords = ((r0.get("geometry") or {}).get("coordinates") or [])
                pts = [
                    [round(float(c[1]), 6), round(float(c[0]), 6)]
                    for c in raw_coords
                    if isinstance(c, (list, tuple)) and len(c) >= 2
                ]
                _ROUTE_DETAILS_CACHE[cache_key] = (now_ts, road_km, dur_mins, "osrm_road", pts)
                _ROUTE_CACHE[cache_key] = (now_ts, road_km, "osrm_road")
                return {
                    "distance_km": road_km,
                    "duration_minutes": dur_mins,
                    "source": "osrm_road",
                    "route_points": pts,
                }
    except Exception as exc:
        _logger.debug("OSRM route details fallback to Haversine: %s", exc)

    return {
        "distance_km": straight_km,
        "duration_minutes": None,
        "source": "approximate_straight_line",
        "route_points": [],
    }


async def calculate_road_route_distance(
    origin_lat: float,
    origin_lon: float,
    dest_lat: float,
    dest_lon: float,
) -> Tuple[float, str]:
    """
    Compute actual driving road-route distance using Google Routes API / OSRM when network & non-test mode allow,
    with bounded timeout and deterministic Haversine fallback.
    Returns (distance_km, source_label).
    """
    straight_km = calculate_haversine_distance(origin_lat, origin_lon, dest_lat, dest_lon)
    if straight_km < 0.05 or getattr(settings, "TESTING", False) or str(getattr(settings, "ENVIRONMENT", "")).lower() == "test":
        return straight_km, "approximate_straight_line"

    cache_key = (round(origin_lat, 4), round(origin_lon, 4), round(dest_lat, 4), round(dest_lon, 4))
    now_ts = time.time()
    cached = _ROUTE_CACHE.get(cache_key)
    if cached and (now_ts - cached[0]) < _ROUTE_CACHE_TTL_SECONDS:
        return cached[1], cached[2]

    # 1. Try Google Routes API if key configured
    gmaps_key = getattr(settings, "RESOLVED_GOOGLE_MAPS_API_KEY", "") or ""
    if gmaps_key:
        try:
            async with httpx.AsyncClient(timeout=2.5) as client:
                resp = await client.post(
                    "https://routes.googleapis.com/directions/v2:computeRoutes",
                    headers={
                        "X-Goog-Api-Key": gmaps_key,
                        "X-Goog-FieldMask": "routes.distanceMeters",
                        "Content-Type": "application/json",
                    },
                    json={
                        "origin": {"location": {"latLng": {"latitude": origin_lat, "longitude": origin_lon}}},
                        "destination": {"location": {"latLng": {"latitude": dest_lat, "longitude": dest_lon}}},
                        "travelMode": "TWO_WHEELER",
                    },
                )
            if resp.status_code == 200:
                routes = (resp.json() or {}).get("routes") or []
                if routes and routes[0].get("distanceMeters") is not None:
                    road_km = round(max(straight_km, float(routes[0]["distanceMeters"]) / 1000.0), 2)
                    _ROUTE_CACHE[cache_key] = (now_ts, road_km, "google_routes")
                    return road_km, "google_routes"
        except Exception as exc:
            _logger.debug("Google Routes API distance fallback to OSRM/Haversine: %s", exc)

    # 2. Try OSRM public router
    try:
        async with httpx.AsyncClient(timeout=2.5) as client:
            url = (
                f"https://router.project-osrm.org/route/v1/driving/"
                f"{origin_lon:.6f},{origin_lat:.6f};{dest_lon:.6f},{dest_lat:.6f}?overview=false"
            )
            resp = await client.get(url)
        if resp.status_code == 200:
            routes = (resp.json() or {}).get("routes") or []
            if routes and routes[0].get("distance") is not None:
                road_km = round(max(straight_km, float(routes[0]["distance"]) / 1000.0), 2)
                _ROUTE_CACHE[cache_key] = (now_ts, road_km, "osrm_road")
                return road_km, "osrm_road"
    except Exception as exc:
        _logger.debug("OSRM distance fallback to Haversine: %s", exc)

    return straight_km, "approximate_straight_line"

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


_POI_PREFIX_RE = re.compile(
    r"^(?:sub[\s-]*cent(?:re|er)|aphc|phc|hwc|health\s+sub[\s-]*cent(?:re|er)|"
    r"primary\s+school|middle\s+school|high\s+school|govt\.?\s+school|"
    r"anganwadi(?:\s+cent(?:re|er))?|gram\s+panchayat|panchayat\s+bhavan|post\s+office)"
    r"[\s,:\-]*",
    re.IGNORECASE,
)

_GENERIC_POI_WORDS = {
    "subcentre",
    "subcenter",
    "sub centre",
    "sub center",
    "school",
    "primary school",
    "middle school",
    "high school",
    "hospital",
    "clinic",
    "dispensary",
    "panchayat",
    "panchayat bhavan",
    "gram panchayat",
    "post office",
    "market",
    "chowk",
    "road",
}

_RURAL_VILLAGE_ALIASES: Dict[str, str] = {
    "chatursi": "Chaturshi",
    "benaghara": "Banghara",
    "tubanaghara": "Banghara",
    "tubnaghara": "Banghara",
    "bangiyara": "Banghara",
    "bangiyra": "Banghara",
    "dubangra": "Banghara",
    "sivay patti": "Siwaipatti",
}

_SEARCH_VARIANT_EXPANSIONS: Dict[str, List[str]] = {
    "chaturshi": ["Chatursi"],
    "chatursi": ["Chaturshi"],
    "bangiyara": ["Banghara"],
    "dubangra": ["Banghara"],
    "benaghara": ["Banghara"],
    "tubanaghara": ["Banghara"],
    "tubnaghara": ["Banghara"],
    "sivay patti": ["Siwaipatti"],
    "tengari": ["Tengrari"],
}


def _extract_village_from_poi(raw_text: Optional[str]) -> str:
    """Extracts a rural settlement name from OSM POI tags like 'SubCentre, Chatursi'."""
    text = (raw_text or "").strip()
    if not text or _is_highway_label(text):
        return ""
    cleaned = _POI_PREFIX_RE.sub("", text).strip(" ,.-:")
    if not cleaned or _is_highway_label(cleaned):
        return ""
    if cleaned.lower() in _GENERIC_POI_WORDS:
        return ""
    # Skip overly generic numeric-only values
    if cleaned.isdigit():
        return ""
    return _normalize_rural_village_spelling(cleaned)


def _normalize_rural_village_spelling(name: Optional[str]) -> str:
    text = (name or "").strip()
    if not text:
        return ""
    return _RURAL_VILLAGE_ALIASES.get(text.lower(), text)


def _parse_nominatim_address(item: Dict[str, Any]) -> Dict[str, Any]:
    addr = item.get("address") or {}
    lat = float(item.get("lat") or 0.0)
    lng = float(item.get("lon") or 0.0)
    block = (addr.get("county") or addr.get("subdistrict") or "").strip()
    district = (addr.get("state_district") or addr.get("city_district") or addr.get("district") or "").strip()
    state = (addr.get("state") or "").strip()
    if _is_division_label(district):
        district = block if block and not _is_division_label(block) else ""
        block = ""
    if _is_division_label(block):
        block = ""

    def _is_admin_or_district(val: str) -> bool:
        if not val:
            return True
        if _is_division_label(val) or _is_highway_label(val):
            return True
        if _is_same_place_name(val, block) or _is_same_place_name(val, state):
            return True
        if _is_known_district_alias(val, district):
            return True
        # Bordering district tag (e.g. OSM county='Pūrba Champāran' when state_district='Muzaffarpur')
        if _strip_accents(val).lower().strip() in {"purba champaran", "east champaran", "paschim champaran", "west champaran"}:
            return True
        return False

    raw_village = ""
    for k in ("village", "hamlet", "village_district", "suburb", "neighbourhood", "town", "city", "municipality"):
        cand = str(addr.get(k) or "").strip()
        if cand and not _is_admin_or_district(cand):
            raw_village = cand
            break
    if not raw_village:
        for poi_key in ("healthcare", "amenity", "place", "school", "office", "building"):
            candidate = _extract_village_from_poi(addr.get(poi_key))
            if candidate and not _is_admin_or_district(candidate):
                raw_village = candidate
                break
    if not raw_village:
        cand_name = _extract_village_from_poi(item.get("name"))
        if cand_name and not _is_admin_or_district(cand_name):
            raw_village = cand_name
    village = _normalize_rural_village_spelling(raw_village)
    if village and _is_admin_or_district(village):
        village = ""
    tola = (
        addr.get("neighbourhood")
        or addr.get("quarter")
        or addr.get("residential")
        or addr.get("isolated_dwelling")
        or ""
    )
    if tola and (_is_same_place_name(tola, village) or _is_admin_or_district(tola)):
        tola = ""
    if not tola and addr.get("hamlet") and addr.get("village"):
        h_cand = str(addr.get("hamlet") or "").strip()
        if not _is_admin_or_district(h_cand):
            tola = h_cand
    raw_pan = _normalize_rural_village_spelling(addr.get("village") or addr.get("suburb") or "")
    panchayat = raw_pan if (raw_pan and not _is_admin_or_district(raw_pan)) else ""
    raw_po = str(addr.get("suburb") or addr.get("town") or "").strip()
    post_office = raw_po if (raw_po and not _is_admin_or_district(raw_po)) else ""
    pin_code = (addr.get("postcode") or "").strip()
    raw_road = (addr.get("road") or addr.get("pedestrian") or addr.get("street") or addr.get("residential") or "").strip()
    raw_landmark = (
        addr.get("amenity")
        or addr.get("healthcare")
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
    display_name = ", ".join(seen_parts) if seen_parts else (item.get("display_name") or "")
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
    """Queries India Post official directory for post offices, block, district, and state matching a 6-digit PIN (24h cached)."""
    pin = re.sub(r"\D", "", pin_code or "")
    if len(pin) != 6:
        return {"pin_code": pin, "post_offices": [], "verified": False}
    use_cache = _geo_cache_enabled()
    now_ts = time.time()
    hit = _PINCODE_CACHE.get(pin) if use_cache else None
    if hit and (now_ts - hit[0]) < _PINCODE_CACHE_TTL_SECONDS:
        return hit[1]
    try:
        async with httpx.AsyncClient(timeout=4.0, limits=_SHARED_HTTP_LIMITS) as client:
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
                    out = {"pin_code": pin, "post_offices": offices, "verified": bool(offices)}
                    if use_cache:
                        _PINCODE_CACHE[pin] = (now_ts, out)
                    return out
    except Exception:
        pass
    return {"pin_code": pin, "post_offices": [], "verified": False}


async def lookup_indian_postoffices_by_name(name: str) -> List[Dict[str, Any]]:
    """Queries India Post official directory by post office / village name (24h cached)."""
    clean = re.sub(r"\s+", " ", (name or "").strip())
    if len(clean) < 3 or re.fullmatch(r"\d+", clean):
        return []
    use_cache = _geo_cache_enabled()
    key = clean.lower()
    now_ts = time.time()
    hit = _POSTOFFICE_NAME_CACHE.get(key) if use_cache else None
    if hit and (now_ts - hit[0]) < _PINCODE_CACHE_TTL_SECONDS:
        return hit[1]
    try:
        async with httpx.AsyncClient(timeout=3.8, limits=_SHARED_HTTP_LIMITS) as client:
            resp = await client.get(f"https://api.postalpincode.in/postoffice/{clean}")
        if resp.status_code == 200:
            payload = resp.json()
            if isinstance(payload, list) and payload:
                entry = payload[0]
                if entry.get("Status") == "Success" and isinstance(entry.get("PostOffice"), list):
                    offices = [
                        {
                            "name": str(po.get("Name") or "").strip(),
                            "branch_type": str(po.get("BranchType") or "").strip(),
                            "block": ("" if str(po.get("Block") or "").strip().upper() == "NA" else str(po.get("Block") or "").strip()),
                            "district": str(po.get("District") or "").strip(),
                            "state": str(po.get("State") or "").strip(),
                            "pincode": re.sub(r"\D", "", str(po.get("Pincode") or "")),
                        }
                        for po in entry["PostOffice"]
                        if po.get("Name")
                    ]
                    if use_cache:
                        _POSTOFFICE_NAME_CACHE[key] = (now_ts, offices)
                    return offices
    except Exception:
        pass
    return []


async def lookup_indian_pincode_by_locality(
    locality: str,
    block: Optional[str] = None,
    district: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Queries India Post official directory by post office / village name and validates against block/district."""
    clean_loc = (locality or "").strip()
    if len(clean_loc) < 3:
        return None

    candidates: List[str] = [clean_loc]
    loc_lower = clean_loc.lower()
    for alias, normalized in _RURAL_VILLAGE_ALIASES.items():
        if normalized.lower() == loc_lower and alias.title() not in candidates:
            candidates.append(alias.title())

    target_block = (block or "").strip().lower()
    target_district = (district or "").strip().lower()

    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            for cand in candidates[:3]:
                resp = await client.get(f"https://api.postalpincode.in/postoffice/{cand}")
                if resp.status_code != 200:
                    continue
                payload = resp.json()
                if not isinstance(payload, list) or not payload:
                    continue
                entry = payload[0]
                if entry.get("Status") != "Success" or not isinstance(entry.get("PostOffice"), list):
                    continue
                pin_candidates: List[str] = []
                for po in entry["PostOffice"]:
                    po_pin = re.sub(r"\D", "", str(po.get("Pincode") or ""))
                    if len(po_pin) != 6:
                        continue
                    po_dist = str(po.get("District") or "").strip().lower()
                    if target_district and po_dist and target_district != po_dist:
                        continue
                    if po_pin not in pin_candidates:
                        pin_candidates.append(po_pin)
                for candidate_pin in pin_candidates[:3]:
                    verified_postal = await lookup_indian_pincode(candidate_pin)
                    offices = verified_postal.get("post_offices") or []
                    if not offices:
                        continue
                    if target_block:
                        office_blocks = {
                            str(o.get("block") or "").strip().lower()
                            for o in offices
                            if str(o.get("block") or "").strip() not in ("", "na")
                        }
                        if office_blocks and target_block not in office_blocks:
                            continue
                    return verified_postal
    except Exception:
        pass
    return None


async def fetch_nearby_references(
    lat: float,
    lng: float,
    *,
    current_village: str = "",
    current_block: str = "",
    current_district: str = "",
    current_state: str = "",
) -> Dict[str, Any]:
    """
    Finds genuinely nearby verified landmarks (<= 1.5 km) and neighboring villages (0.25-5.0 km)
    using Google Places API (New) SearchNearby and OSM Overpass coordinate fallbacks.
    Never invents places or promotes administrative blocks.
    """
    # Check 10-minute ~55m grid cache for nearby references
    use_nb_cache = _geo_cache_enabled()
    nb_key = (round(float(lat) * 2000.0) / 2000.0, round(float(lng) * 2000.0) / 2000.0, (current_village or "").strip().lower())
    now_ts = time.time()
    cached_nb = _NEARBY_CACHE.get(nb_key) if use_nb_cache else None
    if cached_nb and (now_ts - cached_nb[0]) < _NEARBY_CACHE_TTL_SECONDS:
        return dict(cached_nb[1])

    excluded = {
        v.strip().lower()
        for v in (current_village, current_block, current_district, current_state, "india")
        if v and v.strip()
    }
    if current_village:
        for alias, norm in _RURAL_VILLAGE_ALIASES.items():
            if norm.lower() == current_village.strip().lower():
                excluded.add(alias.lower())

    landmark_candidates: List[Tuple[int, float, str]] = []
    village_candidates: List[Tuple[float, str]] = []

    google_key = settings.RESOLVED_GOOGLE_MAPS_API_KEY
    if google_key:
        try:
            v1_headers = {
                "Content-Type": "application/json",
                "X-Goog-Api-Key": google_key,
                "X-Goog-FieldMask": (
                    "places.displayName,places.location,places.types,"
                    "places.primaryType,places.formattedAddress"
                ),
            }
            v1_body = {
                "maxResultCount": 20,
                "rankPreference": "DISTANCE",
                "locationRestriction": {
                    "circle": {
                        "center": {"latitude": lat, "longitude": lng},
                        "radius": 3500.0,
                    }
                },
            }
            async with httpx.AsyncClient(timeout=3.8, limits=_SHARED_HTTP_LIMITS) as client:
                resp = await client.post(
                    "https://places.googleapis.com/v1/places:searchNearby",
                    json=v1_body,
                    headers=v1_headers,
                )
            if resp.status_code == 200:
                places = (resp.json() or {}).get("places") or []
                _record_geo_diagnostic(
                    "places_nearby",
                    "google",
                    "OK" if places else "ZERO_RESULTS",
                    200,
                )
                settlement_types = {
                    "locality",
                    "sublocality",
                    "sublocality_level_1",
                    "sublocality_level_2",
                    "administrative_area_level_4",
                    "neighborhood",
                }
                preferred_landmark_types = {
                    "hindu_temple",
                    "place_of_worship",
                    "mosque",
                    "church",
                    "school",
                    "primary_school",
                    "secondary_school",
                    "hospital",
                    "pharmacy",
                    "grocery_store",
                    "supermarket",
                    "store",
                    "market",
                    "post_office",
                    "bus_station",
                    "local_government_office",
                }
                for place in places:
                    loc = place.get("location") or {}
                    p_lat = loc.get("latitude")
                    p_lng = loc.get("longitude")
                    if p_lat is None or p_lng is None:
                        continue
                    dist_km = calculate_haversine_distance(lat, lng, float(p_lat), float(p_lng))
                    raw_name = str(((place.get("displayName") or {}).get("text")) or "").strip()
                    if (
                        not raw_name
                        or _PLUS_CODE_RE.match(raw_name)
                        or _is_highway_label(raw_name)
                    ):
                        continue
                    norm_name = _normalize_rural_village_spelling(raw_name)
                    lower_name = norm_name.lower()
                    if lower_name in excluded:
                        continue
                    p_types = set(place.get("types") or [])
                    if place.get("primaryType"):
                        p_types.add(str(place["primaryType"]))
                    if "administrative_area_level_3" in p_types or "administrative_area_level_2" in p_types:
                        continue
                    if p_types & settlement_types and "point_of_interest" not in p_types and "establishment" not in p_types:
                        if 0.25 <= dist_km <= 5.0:
                            village_candidates.append((dist_km, norm_name))
                    elif dist_km <= 1.5 and "political" not in p_types:
                        sanitized = _sanitize_landmark(raw_name)
                        if not sanitized or sanitized.lower() in excluded:
                            continue
                        extracted_poi = _extract_village_from_poi(sanitized)
                        if extracted_poi and extracted_poi.lower() in excluded and not (p_types & preferred_landmark_types):
                            continue
                        score = 0 if (p_types & preferred_landmark_types) else 1
                        landmark_candidates.append((score, dist_km, sanitized))
            else:
                try:
                    err_status, err_detail, err_reason, caller_ip = _extract_google_v1_error(
                        resp.json(), resp.status_code
                    )
                except Exception:
                    err_status, err_detail, err_reason, caller_ip = f"HTTP_{resp.status_code}", "", None, None
                _record_geo_diagnostic(
                    "places_nearby",
                    "google",
                    err_status,
                    resp.status_code,
                    detail=err_detail,
                    reason=err_reason,
                    caller_ip=caller_ip,
                )
                _logger.warning(
                    "Google Places SearchNearby non-200 status=%s reason=%s detail=%s",
                    err_status,
                    err_reason,
                    err_detail,
                )
        except Exception as exc:
            _record_geo_diagnostic("places_nearby", "google", f"ERROR_{type(exc).__name__}", None)
    else:
        _record_geo_diagnostic("places_nearby", "google", "MISSING_KEY", None)

    # Skip slow Overpass call when Google already gave us a landmark and caller already knows the village
    if (not landmark_candidates) or (not current_village and len(village_candidates) < 2):
        headers = {"User-Agent": "GaonBazaarVillageApp/1.0 (+https://www.apnagaonbazaar.in)"}
        try:
            async with httpx.AsyncClient(timeout=3.2, headers=headers, limits=_SHARED_HTTP_LIMITS) as client:
                if hasattr(client, "post"):
                    ov_q = (
                        "[out:json][timeout:4];("
                        f'node["place"~"village|hamlet"](around:4500,{lat},{lng});'
                        f'node["amenity"~"place_of_worship|school|hospital|clinic|pharmacy|marketplace|post_office"](around:1200,{lat},{lng});'
                        f'node["shop"](around:1200,{lat},{lng});'
                        f'node["man_made"="water_tower"](around:1200,{lat},{lng});'
                        ");out body 25;"
                    )
                    ov_resp = await client.post(
                        "https://overpass-api.de/api/interpreter",
                        data={"data": ov_q},
                        headers={"Accept": "application/json", **headers},
                        timeout=4.0,
                    )
                    if ov_resp.status_code == 200:
                        for el in (ov_resp.json() or {}).get("elements") or []:
                            tags = el.get("tags") or {}
                            e_lat = el.get("lat")
                            e_lng = el.get("lon")
                            if e_lat is None or e_lng is None:
                                continue
                            raw_nm = str(tags.get("name:en") or tags.get("name") or "").strip()
                            if not raw_nm or _is_highway_label(raw_nm):
                                continue
                            dist_km = calculate_haversine_distance(lat, lng, float(e_lat), float(e_lng))
                            if tags.get("place") in ("village", "hamlet"):
                                norm_v = _normalize_rural_village_spelling(raw_nm)
                                if norm_v.lower() not in excluded and 0.25 <= dist_km <= 4.5:
                                    village_candidates.append((dist_km, norm_v))
                            elif dist_km <= 1.2:
                                lm = _sanitize_landmark(raw_nm)
                                if lm and lm.lower() not in excluded:
                                    landmark_candidates.append((0, dist_km, lm))
        except Exception:
            pass

    landmark_candidates.sort(key=lambda item: (item[0], item[1]))
    near_landmark = landmark_candidates[0][2] if landmark_candidates else ""
    near_dist_m = int(round(landmark_candidates[0][1] * 1000)) if landmark_candidates else None

    village_candidates.sort(key=lambda item: item[0])
    nearby_villages: List[str] = []
    seen_v: set = set()
    for _, v_name in village_candidates:
        v_key = v_name.lower()
        if v_key in seen_v or v_key in excluded:
            continue
        seen_v.add(v_key)
        nearby_villages.append(v_name)
        if len(nearby_villages) >= 2:
            break

    nb_out = {
        "near_landmark": near_landmark,
        "nearby_landmark_distance_m": near_dist_m,
        "nearby_villages": nearby_villages,
    }
    if use_nb_cache:
        _NEARBY_CACHE[nb_key] = (now_ts, dict(nb_out))
    return nb_out


def _extract_google_components(comps: List[Dict[str, Any]], *types: str) -> str:
    for t in types:
        for c in comps:
            if t in (c.get("types") or []):
                text = str(c.get("longText") or c.get("long_name") or "").strip()
                if text:
                    return text
    return ""


def _is_division_label(value: Optional[str]) -> bool:
    text = (value or "").strip().lower()
    return bool(text and "division" in text)


def _strip_division_and_fix_hierarchy(item: Dict[str, Any]) -> Dict[str, Any]:
    """Never allow an administrative Division (e.g. 'Tirhut Division') in District or Block,
    and prevent District from being shifted into Block."""
    blk = str(item.get("block") or "").strip()
    dist = str(item.get("district") or "").strip()
    if _is_division_label(dist):
        # Google shifted District into administrative_area_level_3 (block) and Division into level_2 (district)
        if blk and not _is_division_label(blk):
            item["district"] = blk
            item["block"] = ""
        else:
            item["district"] = ""
    if _is_division_label(blk):
        item["block"] = ""
    if item.get("block") and item.get("district") and item["block"].strip().lower() == item["district"].strip().lower():
        item["block"] = ""
    return item


_REVERSE_GEOCODE_CACHE: Dict[Tuple[float, float], Tuple[float, Dict[str, Any]]] = {}
_REVERSE_CACHE_TTL_SECONDS = 900.0


def _parse_google_result(
    result: Dict[str, Any],
    extra_results: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    geom = (result.get("geometry") or {}).get("location") or {}
    loc_v1 = result.get("location") or {}
    lat = float(geom.get("lat") if geom.get("lat") is not None else (loc_v1.get("latitude") or 0.0))
    lng = float(geom.get("lng") if geom.get("lng") is not None else (loc_v1.get("longitude") or 0.0))

    result_stack = [result] + list(extra_results or [])[:6]
    combined_comps: List[Dict[str, Any]] = []
    for item in result_stack:
        combined_comps.extend(item.get("addressComponents") or item.get("address_components") or [])

    def _find(*types: str) -> str:
        return _extract_google_components(combined_comps, *types)

    raw_block = _find("administrative_area_level_3")
    raw_district = _find("administrative_area_level_2")
    state = _find("administrative_area_level_1")
    pin_code = _find("postal_code")

    # Detect Division shift FIRST (e.g. Bihar: level_2='Tirhut Division', level_3='Muzaffarpur', locality='Minapur')
    division_shifted = _is_division_label(raw_district)
    if division_shifted:
        district = raw_block if (raw_block and not _is_division_label(raw_block)) else ""
        block = ""
    else:
        district = raw_district
        block = raw_block if not _is_division_label(raw_block) else ""
    if block and district and _is_same_place_name(block, district):
        block = ""

    raw_locality = _find("locality")
    admin_reject = {
        s.lower()
        for s in (
            "india",
            state,
            district,
            raw_district if division_shifted else "",
            raw_block if division_shifted else "",
            block,
        )
        if s and s.strip()
    }

    def _is_admin_tok(tok: str) -> bool:
        clean = (tok or "").strip()
        if not clean:
            return True
        if _PLUS_CODE_RE.match(clean) or _is_highway_label(clean) or _is_division_label(clean):
            return True
        if re.match(r"^\d{6}$", clean):
            return True
        low = _strip_accents(clean).lower()
        if low in admin_reject:
            return True
        if _is_known_district_alias(clean, district):
            return True
        if re.search(r"\b(?:unnamed\s+road|road|marg|lane|gali|highway)\b", low):
            return True
        return False

    tola = _find("sublocality_level_2", "neighborhood", "sublocality_level_3")
    if tola and _is_admin_tok(tola):
        tola = ""

    # 1. Structured rural settlement component vs Division-shifted India layout:
    # In India (e.g. Bihar 'Tirhut Division', Maharashtra 'Nashik Division'), Google geocoding
    # puts District in level_3, Block/Taluka ('Minapur'/'Rahata') in sublocality_level_1 or admin_level_4,
    # and the ACTUAL Village/Town ('Chatursi'/'Surjan Pakri'/'Puran Pakri'/'Saghari'/'Shirdi') in locality!
    subloc_cand = _find("sublocality_level_1", "administrative_area_level_4", "sublocality")
    if subloc_cand and _is_admin_tok(subloc_cand):
        subloc_cand = ""
    loc_cand = raw_locality if (raw_locality and not _is_admin_tok(raw_locality)) else ""

    formatted = str(result.get("formattedAddress") or result.get("formatted_address") or result.get("name") or "").strip()
    display_name_raw = result.get("displayName")
    place_name = (
        str(display_name_raw.get("text") or "")
        if isinstance(display_name_raw, dict)
        else str(result.get("name") or "")
    ).strip()

    village = ""
    if division_shifted and loc_cand and subloc_cand and not _is_same_place_name(loc_cand, subloc_cand):
        # Verified real Google India pattern: locality=Village/Town, sublocality_level_1/level_4=Block/Taluka
        village = loc_cand
        if not block:
            block = subloc_cand
    elif subloc_cand:
        village = subloc_cand

    # 2. On Google Places searchText results (e.g. 'Raghai', 'Siwaipatti', 'Barhanda', 'Chaturshi'),
    # displayName.text holds the actual village/settlement name whereas 'locality' is often the Block ('Minapur')!
    res_types = set(result.get("types") or [])
    is_geo_or_place = bool(
        res_types & {
            "locality",
            "sublocality",
            "sublocality_level_1",
            "sublocality_level_2",
            "administrative_area_level_4",
            "neighborhood",
            "political",
            "postal_code",
            "route",
            "plus_code",
        }
    )
    if not village and place_name and not _is_admin_tok(place_name):
        if is_geo_or_place or not (res_types & {"store", "grocery_store", "restaurant", "point_of_interest", "establishment"}):
            cand_pn = _extract_village_from_poi(place_name)
            if cand_pn and not _is_admin_tok(cand_pn):
                village = cand_pn

    # 3. Inspect formatted_address across political/sublocality/plus_code results BEFORE falling back to locality
    # (critical in rural Bihar/India where locality='Minapur' hides the actual village like 'Chaturshi'/'Raghai'/'Tengrari')
    if not village:
        preferred_results = [
            it for it in result_stack
            if set(it.get("types") or []) & {"sublocality", "sublocality_level_1", "administrative_area_level_4", "neighborhood", "political", "plus_code"}
            and not (set(it.get("types") or []) & {"administrative_area_level_1", "administrative_area_level_2", "administrative_area_level_3", "country"})
        ] + result_stack
        for it in preferred_results:
            fmt = str(it.get("formattedAddress") or it.get("formatted_address") or "").strip()
            if not fmt:
                continue
            for raw_tok in fmt.split(","):
                tok = raw_tok.strip()
                if _is_admin_tok(tok):
                    continue
                if raw_locality and _is_same_place_name(tok, raw_locality):
                    continue
                # Strip trailing state/pin glued to token e.g. 'Bihar 843128'
                tok_no_pin = re.sub(r"\s+\d{6}$", "", tok).strip()
                if _is_admin_tok(tok_no_pin):
                    continue
                extracted = _extract_village_from_poi(tok_no_pin)
                if extracted and not _is_admin_tok(extracted) and not (raw_locality and _is_same_place_name(extracted, raw_locality)):
                    # Skip obvious shop/house/store names from formatted_address tokens
                    low_ex = extracted.lower()
                    if any(w in low_ex for w in ("store", "kirana", "dukan", "dukaan", "shop", "mart", "medical", "pharmacy", "xerox", "mandir", "temple", "mosque", "masjid", "vidyalaya", "vidalya", "school", "college", "hospital", "clinic", "bank", "atm", "house", "villa")):
                        continue
                    village = extracted
                    break
            if village:
                break

    # 4. Only fall back to 'locality' if no finer settlement token existed AND we are NOT masking a Division-shifted block
    if not village and raw_locality and not _is_admin_tok(raw_locality):
        # If Division-shifted and raw_locality looks like the block while place_name was something else, leave village blank for Nominatim/India Post enrichment
        if not division_shifted:
            village = raw_locality
        elif not place_name or _is_same_place_name(place_name, raw_locality):
            village = raw_locality

    village = _normalize_rural_village_spelling(village)
    if village and (block and _is_same_place_name(village, block)):
        village = ""

    # On Division-shifted responses, if raw_locality != village and block is still blank, raw_locality is usually the Block (e.g. 'Minapur')
    if division_shifted and not block and raw_locality and not _is_admin_tok(raw_locality):
        if not village or not _is_same_place_name(village, raw_locality):
            block = raw_locality

    post_office = _find("sublocality_level_1")
    if post_office and (
        (block and _is_same_place_name(post_office, block))
        or _is_division_label(post_office)
    ):
        post_office = ""

    parsed = {
        "display_name": formatted or place_name,
        "formatted_address": formatted or place_name,
        "latitude": lat,
        "longitude": lng,
        "village": village,
        "tola": tola,
        "panchayat": "",
        "post_office": post_office,
        "block": block,
        "district": district,
        "state": state,
        "pin_code": pin_code,
        "street": _find("street_address", "route"),
        "landmark": _sanitize_landmark(_find("premise", "point_of_interest", "establishment")),
        "source": "google",
    }
    return _strip_division_and_fix_hierarchy(parsed)


def _parse_google_v1_place(place: Dict[str, Any]) -> Dict[str, Any]:
    return _parse_google_result(place)


async def _enrich_nominatim_rural_fields(
    client: httpx.AsyncClient,
    parsed: Optional[Dict[str, Any]],
    lat: float,
    lng: float,
    headers: Dict[str, str],
) -> Optional[Dict[str, Any]]:
    """Queries Nominatim zoom=18/14, Photon, and Overpass for rural settlement names without promoting block."""
    if parsed is None or not (parsed.get("village") or "").strip() or not (parsed.get("pin_code") or "").strip():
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
                nom18 = _parse_nominatim_address(item)
                if not parsed:
                    parsed = nom18
                else:
                    block_name = (parsed.get("block") or nom18.get("block") or "").strip()
                    for k in ("village", "tola", "panchayat", "post_office", "block", "district", "state", "pin_code", "landmark"):
                        val = (nom18.get(k) or "").strip()
                        if not val:
                            continue
                        if k in ("village", "panchayat") and block_name and val.lower() == block_name.lower():
                            continue
                        if not (parsed.get(k) or "").strip():
                            parsed[k] = val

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
                p14_block = (p14.get("block") or (parsed.get("block") if parsed else "") or "").strip()
                if not parsed:
                    if (p14.get("village") or "").strip().lower() == p14_block.lower():
                        p14["village"] = ""
                        p14["panchayat"] = ""
                    parsed = p14
                else:
                    for k in ("village", "panchayat", "post_office", "block", "district", "state", "pin_code"):
                        val14 = (p14.get(k) or "").strip()
                        if not val14:
                            continue
                        if k in ("village", "panchayat") and p14_block and val14.lower() == p14_block.lower():
                            continue
                        if not (parsed.get(k) or "").strip():
                            parsed[k] = val14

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
                    block_name = (parsed.get("block") or str(props.get("county") or "")).strip().lower()
                    cand_locality = (
                        _extract_village_from_poi(props.get("locality"))
                        or _extract_village_from_poi(props.get("city"))
                        or _extract_village_from_poi(props.get("name"))
                        or ""
                    ).strip()
                    if (
                        cand_locality
                        and not _is_highway_label(cand_locality)
                        and cand_locality.lower() != block_name
                        and not (parsed.get("village") or "").strip()
                    ):
                        parsed["village"] = _normalize_rural_village_spelling(cand_locality)
                    if not (parsed.get("pin_code") or "").strip() and props.get("postcode"):
                        parsed["pin_code"] = str(props["postcode"]).strip()
                    if not (parsed.get("state") or "").strip() and props.get("state"):
                        parsed["state"] = str(props["state"]).strip()
                    if not (parsed.get("district") or "").strip() and props.get("county"):
                        parsed["district"] = str(props["county"]).strip()
        except Exception:
            pass

    if parsed and not (parsed.get("village") or "").strip() and hasattr(client, "post"):
        try:
            ov_q = (
                f'[out:json][timeout:4];'
                f'(node["place"~"village|hamlet|locality"](around:2500,{lat},{lng});'
                f'node["healthcare"](around:2500,{lat},{lng}););out body 10;'
            )
            ov_resp = await client.post(
                "https://overpass-api.de/api/interpreter",
                data={"data": ov_q},
                headers={"Accept": "application/json", **headers},
                timeout=4.0,
            )
            if ov_resp.status_code == 200:
                els = (ov_resp.json() or {}).get("elements") or []
                best_dist = float("inf")
                best_name = ""
                block_lower = (parsed.get("block") or "").strip().lower()
                for el in els:
                    tags = el.get("tags") or {}
                    raw_nm = tags.get("name:en") or tags.get("name") or ""
                    nm = _extract_village_from_poi(raw_nm)
                    if not nm or nm.lower() == block_lower:
                        continue
                    d = calculate_haversine_distance(lat, lng, float(el.get("lat") or 0), float(el.get("lon") or 0))
                    if d < best_dist:
                        best_dist = d
                        best_name = nm
                if best_name:
                    parsed["village"] = best_name
        except Exception:
            pass

    return parsed


async def _finalize_reverse_geocode(parsed: Dict[str, Any], lat: float, lng: float) -> Dict[str, Any]:
    parsed["latitude"] = lat
    parsed["longitude"] = lng
    parsed["village"] = _normalize_rural_village_spelling(parsed.get("village"))
    parsed["landmark"] = _sanitize_landmark(parsed.get("landmark"))

    pin = re.sub(r"\D", "", (parsed.get("pin_code") or "").strip())
    # Run India Post PIN lookup (24h cached) and nearby landmark/village lookup (10m cached) in parallel
    if len(pin) == 6:
        postal, nearby = await asyncio.gather(
            lookup_indian_pincode(pin),
            fetch_nearby_references(
                lat,
                lng,
                current_village=parsed.get("village") or "",
                current_block=parsed.get("block") or "",
                current_district=parsed.get("district") or "",
                current_state=parsed.get("state") or "",
            ),
        )
    else:
        postal = {"pin_code": pin, "post_offices": [], "verified": False}
        nearby = await fetch_nearby_references(
            lat,
            lng,
            current_village=parsed.get("village") or "",
            current_block=parsed.get("block") or "",
            current_district=parsed.get("district") or "",
            current_state=parsed.get("state") or "",
        )

    detected_v = (parsed.get("village") or "").strip().lower()
    block_lower = (parsed.get("block") or "").strip().lower()
    pin_conflicts_with_block = False
    if postal.get("post_offices") and block_lower:
        known_blocks = {
            str(po.get("block") or "").strip().lower()
            for po in postal["post_offices"]
            if str(po.get("block") or "").strip() not in ("", "na")
        }
        has_matching_po = bool(
            detected_v
            and any(
                _normalize_rural_village_spelling(po.get("name")).lower() == detected_v
                for po in postal["post_offices"]
            )
        )
        if known_blocks and block_lower not in known_blocks and not has_matching_po:
            pin_conflicts_with_block = True

    if detected_v and (pin_conflicts_with_block or len(pin) != 6 or not postal.get("post_offices")):
        reconciled = await lookup_indian_pincode_by_locality(
            parsed.get("village") or "",
            block=parsed.get("block"),
            district=parsed.get("district"),
        )
        if reconciled and reconciled.get("post_offices"):
            postal = reconciled
            parsed["pin_code"] = reconciled["pin_code"]
            parsed["pin_verified"] = True
        elif pin_conflicts_with_block:
            # Do not keep an unrelated neighboring block's PIN if a village lookup had no verified replacement
            parsed["pin_verified"] = False
    elif postal.get("post_offices"):
        parsed["pin_verified"] = True

    if postal.get("post_offices"):
        parsed["postal_post_offices"] = postal["post_offices"]
        # Official India Post Block-vs-Village swap guard (works across all 600k+ Indian villages):
        # If Google reversed them (e.g. village='Minapur', block='Chatursi' while India Post says block='Minapur',
        # or village='Rahata', block='Shirdi' while India Post says block='Rahta'), swap them back!
        known_blocks_norm = {
            _strip_accents(str(po.get("block") or "")).lower().strip()
            for po in postal["post_offices"]
            if str(po.get("block") or "").strip().lower() not in ("", "na")
        }

        def _matches_known_block(name_val: str) -> bool:
            nv = _strip_accents(name_val).lower().strip()
            if not nv or not known_blocks_norm:
                return False
            if nv in known_blocks_norm:
                return True
            return any(difflib.SequenceMatcher(None, nv, kb).ratio() >= 0.84 for kb in known_blocks_norm)

        cur_v_raw = (parsed.get("village") or "").strip()
        cur_b_raw = (parsed.get("block") or "").strip()
        if cur_v_raw and cur_b_raw and _matches_known_block(cur_v_raw) and not _matches_known_block(cur_b_raw):
            parsed["village"] = _normalize_rural_village_spelling(cur_b_raw)
            parsed["block"] = cur_v_raw
            if _is_same_place_name(parsed.get("post_office"), cur_v_raw):
                parsed["post_office"] = ""
            detected_v = (parsed.get("village") or "").strip().lower()

        matched_po = None
        if len(postal["post_offices"]) == 1:
            matched_po = postal["post_offices"][0]
        elif detected_v:
            for po in postal["post_offices"]:
                po_norm = _normalize_rural_village_spelling(po.get("name")).lower()
                if po_norm == detected_v or detected_v in po_norm or po_norm in detected_v:
                    matched_po = po
                    break
        first_po = matched_po or postal["post_offices"][0]
        if matched_po and not (parsed.get("post_office") or "").strip():
            parsed["post_office"] = matched_po.get("name") or ""
        if not (parsed.get("block") or "").strip() and first_po.get("block") and first_po.get("block") != "NA":
            parsed["block"] = first_po["block"]
        if (not (parsed.get("district") or "").strip() or _is_division_label(parsed.get("district"))) and first_po.get("district"):
            parsed["district"] = first_po["district"]
        # Final guard: never leave a Division or shifted Block/District in village/panchayat/post_office
        _strip_division_and_fix_hierarchy(parsed)
        if not (parsed.get("block") or "").strip() and first_po.get("block") and first_po.get("block") != "NA":
            parsed["block"] = first_po["block"]
        if not (parsed.get("district") or "").strip() and first_po.get("district"):
            parsed["district"] = first_po["district"]

    # Always enforce clean village/panchayat/post_office hierarchy regardless of provider source
    _strip_division_and_fix_hierarchy(parsed)
    blk_now = (parsed.get("block") or "").strip()
    dist_now = (parsed.get("district") or "").strip()
    if blk_now and _is_same_place_name(parsed.get("panchayat"), blk_now):
        parsed["panchayat"] = ""
    if dist_now and _is_known_district_alias(parsed.get("panchayat"), dist_now):
        parsed["panchayat"] = ""
    if _is_division_label(parsed.get("panchayat")):
        parsed["panchayat"] = ""
    if blk_now and _is_same_place_name(parsed.get("village"), blk_now):
        parsed["village"] = ""
    if dist_now and _is_known_district_alias(parsed.get("village"), dist_now):
        parsed["village"] = ""
    if _is_division_label(parsed.get("village")):
        parsed["village"] = ""
    if blk_now and _is_same_place_name(parsed.get("post_office"), blk_now) and not (parsed.get("village") or "").strip():
        parsed["post_office"] = ""

    near_lm = (nearby.get("near_landmark") or "").strip()
    if not near_lm and (parsed.get("landmark") or "").strip():
        cand_lm = (parsed.get("landmark") or "").strip()
        if cand_lm.lower() != (parsed.get("village") or "").strip().lower():
            near_lm = cand_lm
    parsed["near_landmark"] = near_lm
    parsed["nearby_landmark_distance_m"] = nearby.get("nearby_landmark_distance_m")
    parsed["nearby_villages"] = nearby.get("nearby_villages") or []
    if not (parsed.get("landmark") or "").strip() and near_lm:
        parsed["landmark"] = near_lm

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
        parsed["display_name"] = parsed["formatted_address"]
    return parsed


def _normalize_search_key(text: str) -> str:
    cleaned = re.sub(r"[^a-z0-9\u0900-\u097f]+", " ", str(text or "").lower()).strip()
    return re.sub(r"\s+", " ", cleaned)


def _deduplicate_and_rank_places(
    items: List[Dict[str, Any]],
    query: str,
    *,
    bias_lat: Optional[float] = None,
    bias_lng: Optional[float] = None,
    limit: int = 10,
) -> List[Dict[str, Any]]:
    """Deduplicates multi-provider place results and ranks exact > prefix > spelling > nearby."""
    q_key = _normalize_search_key(query)
    dedup: Dict[str, Dict[str, Any]] = {}
    has_bias = has_valid_coordinates(bias_lat, bias_lng)

    for raw in items:
        if not isinstance(raw, dict):
            continue
        r_lat = raw.get("latitude")
        r_lng = raw.get("longitude")
        if not has_valid_coordinates(r_lat, r_lng):
            continue
        village = str(raw.get("village") or "").strip()
        disp = str(raw.get("display_name") or raw.get("formatted_address") or "").strip()
        district = str(raw.get("district") or raw.get("block") or "").strip()
        state = str(raw.get("state") or "").strip()
        pin = re.sub(r"\D", "", str(raw.get("pin_code") or ""))

        primary_name = village or (disp.split(",")[0].strip() if disp else "")
        p_key = _normalize_search_key(primary_name)
        d_key = _normalize_search_key(district)
        s_key = _normalize_search_key(state)
        if not p_key:
            continue

        # Collapse identical village/locality rows inside the same district/state
        # (prefer the entry that carries a valid 6-digit PIN code or verified directory source).
        key = f"{p_key}|{d_key}|{s_key}"
        existing = dedup.get(key)
        if existing is not None:
            ex_v = str(existing.get("village") or "").strip()
            new_v = str(raw.get("village") or "").strip()
            ex_pin = re.sub(r"\D", "", str(existing.get("pin_code") or ""))
            ex_src = str(existing.get("source") or "")
            new_src = str(raw.get("source") or "")
            replace = (
                (bool(new_v) and not bool(ex_v))
                or (new_src == "village_directory" and ex_src != "village_directory")
                or (len(pin) == 6 and len(ex_pin) != 6 and bool(new_v))
            )
            if not replace:
                continue
        dedup[key] = raw

    def _score(item: Dict[str, Any]) -> Tuple[int, int, int, float]:
        village = _normalize_search_key(item.get("village") or "")
        disp = _normalize_search_key(item.get("display_name") or "")
        pin = re.sub(r"\D", "", str(item.get("pin_code") or ""))
        if q_key and (village == q_key or (len(q_key) == 6 and q_key.isdigit() and pin == q_key and village)):
            tier = 0
        elif q_key and village.startswith(q_key):
            tier = 1
        elif q_key and (q_key in village or disp.startswith(q_key)):
            tier = 2
        elif item.get("source") == "village_directory":
            tier = 2
        elif q_key and q_key in disp:
            tier = 3
        else:
            tier = 4
        empty_v_penalty = 0 if village else 1
        pin_penalty = 0 if len(pin) == 6 else 1
        dist_km = (
            calculate_haversine_distance(float(bias_lat), float(bias_lng), float(item["latitude"]), float(item["longitude"]))
            if has_bias
            else 0.0
        )
        return (tier, empty_v_penalty, pin_penalty, dist_km)

    ranked = sorted(dedup.values(), key=_score)
    return ranked[:limit]


async def search_places(
    query: str,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
    directory_matches: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    q = re.sub(r"\s+", " ", (query or "").strip())
    if len(q) < 2:
        return {"results": [], "source": "none"}

    has_bias = has_valid_coordinates(lat, lng)
    use_sc_cache = _geo_cache_enabled()
    sc_key = (
        _normalize_search_key(q),
        round(float(lat), 1) if has_bias else None,
        round(float(lng), 1) if has_bias else None,
    )
    now_ts = time.time()
    cached_sc = _SEARCH_CACHE.get(sc_key) if use_sc_cache else None
    if not directory_matches and cached_sc and (now_ts - cached_sc[0]) < _SEARCH_CACHE_TTL_SECONDS:
        return cached_sc[1]

    google_key = settings.RESOLVED_GOOGLE_MAPS_API_KEY
    headers = {"User-Agent": "GaonBazaarVillageApp/1.0 (+https://www.apnagaonbazaar.in)"}
    collected: List[Dict[str, Any]] = []
    sources_used: List[str] = []

    # 0. Real verified village_directory entries passed from DB (never synthetic coords)
    if directory_matches:
        collected.extend(directory_matches)
        sources_used.append("village_directory")

    digits_only = re.sub(r"\D", "", q)
    is_pincode_query = len(digits_only) == 6 and q == digits_only

    search_queries = [q]
    for token, replacements in _SEARCH_VARIANT_EXPANSIONS.items():
        if token in q.lower():
            for rep in replacements:
                expanded = re.sub(re.escape(token), rep, q, flags=re.IGNORECASE)
                if expanded not in search_queries:
                    search_queries.append(expanded)

    async def _query_google() -> List[Dict[str, Any]]:
        if not google_key:
            _record_geo_diagnostic("places_search", "google", "MISSING_KEY", None)
            return []
        try:
            v1_headers = {
                "Content-Type": "application/json",
                "X-Goog-Api-Key": google_key,
                "X-Goog-FieldMask": (
                    "places.displayName,places.formattedAddress,"
                    "places.location,places.addressComponents,places.types"
                ),
            }
            v1_body: Dict[str, Any] = {
                "textQuery": q,
                "regionCode": "IN",
                "languageCode": "en",
                "pageSize": 10,
            }
            if has_bias:
                v1_body["locationBias"] = {
                    "circle": {
                        "center": {"latitude": float(lat), "longitude": float(lng)},
                        "radius": 50000.0,
                    }
                }
            async with httpx.AsyncClient(timeout=4.0, limits=_SHARED_HTTP_LIMITS) as client:
                resp = await client.post(
                    "https://places.googleapis.com/v1/places:searchText",
                    json=v1_body,
                    headers=v1_headers,
                )
            if resp.status_code == 200:
                payload = resp.json() or {}
                places = payload.get("places") or []
                g_results = [_parse_google_v1_place(p) for p in places[:10]]
                _record_geo_diagnostic("places_search", "google", "OK" if g_results else "ZERO_RESULTS", 200)
                return g_results
            try:
                err_status, err_detail, err_reason, caller_ip = _extract_google_v1_error(resp.json(), resp.status_code)
            except Exception:
                err_status, err_detail, err_reason, caller_ip = f"HTTP_{resp.status_code}", "", None, None
            _record_geo_diagnostic(
                "places_search", "google", err_status, resp.status_code,
                detail=err_detail, reason=err_reason, caller_ip=caller_ip,
            )
            _logger.warning(
                "Google Places API (New) non-200 status=%s http=%s reason=%s detail=%s",
                err_status, resp.status_code, err_reason, err_detail,
            )
        except Exception as exc:
            _record_geo_diagnostic("places_search", "google", f"ERROR_{type(exc).__name__}", None)
            _logger.warning("Google Places API (New) failed exc=%s", type(exc).__name__)
        return []

    async def _query_nominatim() -> List[Dict[str, Any]]:
        out: List[Dict[str, Any]] = []
        try:
            async with httpx.AsyncClient(timeout=3.8, headers=headers, limits=_SHARED_HTTP_LIMITS) as client:
                nom_tasks = []
                for candidate_q in search_queries[:2]:
                    params: Dict[str, Any] = {
                        "q": candidate_q,
                        "format": "jsonv2",
                        "addressdetails": 1,
                        "countrycodes": "in",
                        "limit": 10,
                        "accept-language": "en",
                    }
                    if has_bias:
                        params["viewbox"] = (
                            f"{float(lng) - 1.0},{float(lat) + 1.0},"
                            f"{float(lng) + 1.0},{float(lat) - 1.0}"
                        )
                        params["bounded"] = 0
                    nom_tasks.append(client.get("https://nominatim.openstreetmap.org/search", params=params))
                resps = await asyncio.gather(*nom_tasks, return_exceptions=True)
                for resp in resps:
                    if resp is not None and not isinstance(resp, BaseException) and getattr(resp, "status_code", None) == 200:
                        items = resp.json()
                        if isinstance(items, list) and items:
                            out.extend(_parse_nominatim_address(item) for item in items[:10])
        except Exception:
            pass
        return out

    async def _query_photon() -> List[Dict[str, Any]]:
        out: List[Dict[str, Any]] = []
        try:
            ph_params: Dict[str, Any] = {"q": q, "limit": 10, "lang": "en"}
            if has_bias:
                ph_params["lat"] = float(lat)
                ph_params["lon"] = float(lng)
            async with httpx.AsyncClient(timeout=3.2, headers=headers, limits=_SHARED_HTTP_LIMITS) as client:
                ph_resp = await client.get("https://photon.komoot.io/api", params=ph_params)
            if ph_resp.status_code == 200:
                feats = (ph_resp.json() or {}).get("features") or []
                for f in feats[:10]:
                    if not isinstance(f, dict):
                        continue
                    props = f.get("properties") or {}
                    if str(props.get("countrycode") or "").upper() != "IN":
                        continue
                    coords = (f.get("geometry") or {}).get("coordinates") or []
                    if len(coords) < 2:
                        continue
                    p_lng, p_lat = float(coords[0]), float(coords[1])
                    blk = str(props.get("county") or "").strip()
                    dist = str(props.get("district") or props.get("county") or "").strip()
                    if _is_division_label(dist):
                        dist = blk if blk and not _is_division_label(blk) else ""
                        blk = ""
                    v_cand = (
                        _extract_village_from_poi(props.get("locality"))
                        or _extract_village_from_poi(props.get("name"))
                        or _normalize_rural_village_spelling(props.get("city") or "")
                    )
                    if blk and _is_same_place_name(v_cand, blk):
                        v_cand = ""
                    if dist and _is_known_district_alias(v_cand, dist):
                        v_cand = ""
                    disp_parts = [p for p in [v_cand, blk, dist, props.get("state"), props.get("postcode")] if p]
                    dedup_disp: List[str] = []
                    for dp in disp_parts:
                        if not any(dp.lower() == x.lower() for x in dedup_disp):
                            dedup_disp.append(dp)
                    out.append({
                        "display_name": ", ".join(dedup_disp) if dedup_disp else str(props.get("name") or ""),
                        "formatted_address": ", ".join(dedup_disp),
                        "latitude": p_lat,
                        "longitude": p_lng,
                        "village": v_cand,
                        "tola": "",
                        "panchayat": "",
                        "post_office": "",
                        "block": blk,
                        "district": dist,
                        "state": str(props.get("state") or "").strip(),
                        "pin_code": str(props.get("postcode") or "").strip(),
                        "street": str(props.get("street") or "").strip(),
                        "landmark": _sanitize_landmark(props.get("name")),
                        "source": "photon",
                    })
        except Exception:
            pass
        return out

    async def _query_india_post() -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
        if is_pincode_query:
            po_info = await lookup_indian_pincode(digits_only)
            return list(po_info.get("post_offices") or []), []
        first_tok = q.split(",")[0].strip()
        if len(first_tok) >= 3 and re.match(r"^[A-Za-z\s.\-]+$", first_tok):
            offices = await lookup_indian_postoffices_by_name(first_tok)
            return [], offices
        return [], []

    # Run all providers in PARALLEL (cuts search from 7-8s down to ~1-2.5s!)
    g_results, nom_results, ph_results, (pin_post_offices, name_post_offices) = await asyncio.gather(
        _query_google(),
        _query_nominatim(),
        _query_photon(),
        _query_india_post(),
    )

    if g_results:
        collected.extend(g_results)
        sources_used.append("google")
    if nom_results:
        # Reconcile wrong bordering PIN codes on top 2 Nominatim results (India Post is 24h cached!)
        for item in nom_results[:2]:
            v_nm = _normalize_rural_village_spelling(item.get("village"))
            blk_nm = (item.get("block") or "").strip()
            dist_nm = (item.get("district") or "").strip()
            cur_pin = re.sub(r"\D", "", str(item.get("pin_code") or ""))
            if v_nm and blk_nm and len(cur_pin) == 6:
                po_info = await lookup_indian_pincode(cur_pin)
                blocks = {
                    str(po.get("block") or "").strip().lower()
                    for po in po_info.get("post_offices") or []
                    if str(po.get("block") or "").strip() not in ("", "na")
                }
                if blocks and blk_nm.lower() not in blocks:
                    rec = await lookup_indian_pincode_by_locality(v_nm, block=blk_nm, district=dist_nm)
                    if rec and rec.get("pin_code"):
                        item["pin_code"] = rec["pin_code"]
                        item["pin_verified"] = True
                        item["village"] = v_nm
                        parts = [p for p in [v_nm, blk_nm, dist_nm, item.get("state"), rec["pin_code"]] if p]
                        item["display_name"] = ", ".join(parts)
                        item["formatted_address"] = item["display_name"]
        collected.extend(nom_results)
        sources_used.append("nominatim")
        if _LAST_GEO_DIAGNOSTICS.get("places_search", {}).get("provider") != "google" or _LAST_GEO_DIAGNOSTICS.get("places_search", {}).get("status") != "OK":
            _record_geo_diagnostic("places_search", "nominatim", "OK", 200)
    if ph_results:
        collected.extend(ph_results)
        sources_used.append("photon")

    # Enrich real Indian village/BO matches from India Post when Google/Nominatim masked the village with a Block name (e.g. 'Minapur')
    if name_post_offices and not is_pincode_query:
        q_norm = _normalize_search_key(q.split(",")[0])
        matched_pos = [
            po for po in name_post_offices
            if q_norm in _normalize_search_key(po.get("name") or "")
            or _normalize_search_key(po.get("name") or "") in q_norm
        ] or name_post_offices[:6]
        pin_seen = set()
        for po in matched_pos[:8]:
            po_name = _normalize_rural_village_spelling(po.get("name") or "")
            po_dist = str(po.get("district") or "").strip()
            po_state = str(po.get("state") or "").strip()
            po_pin = str(po.get("pincode") or "").strip()
            po_blk = str(po.get("block") or "").strip()
            if not po_name or len(po_pin) != 6:
                continue
            # Try to reuse real coordinates from Google/Nominatim/Photon matching the same district/PIN
            coord_src = None
            for existing in collected:
                ex_dist = str(existing.get("district") or "").strip()
                ex_pin = re.sub(r"\D", "", str(existing.get("pin_code") or ""))
                if (ex_pin and ex_pin == po_pin) or (po_dist and _is_known_district_alias(ex_dist, po_dist)):
                    if has_valid_coordinates(existing.get("latitude"), existing.get("longitude")):
                        coord_src = existing
                        break
            if coord_src is not None:
                c_lat = float(coord_src["latitude"])
                c_lng = float(coord_src["longitude"])
                # Resolve block from existing result or India Post PIN directory if empty
                if not po_blk and coord_src.get("block") and not _is_same_place_name(coord_src.get("block"), po_name):
                    cand_blk = str(coord_src["block"]).strip()
                    if difflib.SequenceMatcher(None, _strip_accents(cand_blk).lower(), _strip_accents(po_name).lower()).ratio() < 0.72:
                        po_blk = cand_blk
                if not po_blk and coord_src.get("village") and not _is_same_place_name(coord_src.get("village"), po_name):
                    cand_v = str(coord_src["village"]).strip()
                    # Avoid stuffing spelling variants (e.g. 'Sewaipatti' for 'Siwaipatti') into block!
                    if (
                        not _is_known_district_alias(cand_v, po_dist)
                        and difflib.SequenceMatcher(None, _strip_accents(cand_v).lower(), _strip_accents(po_name).lower()).ratio() < 0.72
                    ):
                        po_blk = cand_v
                if not po_blk:
                    pin_info = await lookup_indian_pincode(po_pin)
                    for ref_po in pin_info.get("post_offices") or []:
                        rb = str(ref_po.get("block") or "").strip()
                        if rb and rb.upper() != "NA":
                            po_blk = rb
                            break
                if po_blk and (_is_same_place_name(po_blk, po_name) or difflib.SequenceMatcher(None, _strip_accents(po_blk).lower(), _strip_accents(po_name).lower()).ratio() >= 0.72):
                    po_blk = ""
                dedup_tag = f"{po_name.lower()}|{po_dist.lower()}|{po_pin}"
                if dedup_tag not in pin_seen:
                    pin_seen.add(dedup_tag)
                    parts = [p for p in [po_name, po_blk, po_dist, po_state, po_pin] if p]
                    collected.append({
                        "display_name": ", ".join(parts),
                        "formatted_address": ", ".join(parts),
                        "latitude": c_lat,
                        "longitude": c_lng,
                        "village": po_name,
                        "tola": "",
                        "panchayat": "",
                        "post_office": po.get("name") or po_name,
                        "block": po_blk,
                        "district": po_dist,
                        "state": po_state,
                        "pin_code": po_pin,
                        "street": "",
                        "landmark": "",
                        "source": "india_post_verified",
                    })
        if pin_seen and "india_post" not in sources_used:
            sources_used.append("india_post")

    # For 6-digit PIN code queries, attach real India Post office names around the PIN center
    if is_pincode_query and pin_post_offices and collected:
        center = collected[0]
        c_lat = float(center["latitude"])
        c_lng = float(center["longitude"])
        for po in pin_post_offices[:8]:
            po_name = str(po.get("name") or "").strip()
            if not po_name:
                continue
            po_blk = str(po.get("block") or center.get("block") or "").strip()
            po_dist = str(po.get("district") or center.get("district") or "").strip()
            po_state = str(po.get("state") or center.get("state") or "").strip()
            parts = [p for p in [po_name, po_blk, po_dist, po_state, digits_only] if p]
            collected.append({
                "display_name": ", ".join(parts),
                "formatted_address": ", ".join(parts),
                "latitude": c_lat,
                "longitude": c_lng,
                "village": po_name,
                "tola": "",
                "panchayat": "",
                "post_office": po_name,
                "block": po_blk,
                "district": po_dist,
                "state": po_state,
                "pin_code": digits_only,
                "street": "",
                "landmark": f"PO {po_name}",
                "source": "india_post_pin",
            })
        if "india_post" not in sources_used:
            sources_used.append("india_post")

    final_results = _deduplicate_and_rank_places(
        collected,
        q,
        bias_lat=lat if has_bias else None,
        bias_lng=lng if has_bias else None,
        limit=10,
    )
    # If we have exact/prefix matches to the user's village query, drop unrelated block-only fallback rows (e.g. 'Minapur' when user typed 'Raghai')
    q_norm_final = _normalize_search_key(q.split(",")[0])
    if not is_pincode_query and q_norm_final:
        exact_or_prefix = [
            r for r in final_results
            if _normalize_search_key(r.get("village") or "").startswith(q_norm_final)
            or q_norm_final in _normalize_search_key(r.get("village") or "")
        ]
        if exact_or_prefix:
            final_results = exact_or_prefix[:10]

    if final_results:
        out = {
            "results": final_results,
            "source": "+".join(sources_used) if sources_used else "nominatim",
            "post_offices": pin_post_offices if is_pincode_query else [],
        }
        if use_sc_cache and not directory_matches:
            _SEARCH_CACHE[sc_key] = (now_ts, out)
        return out

    return {
        "results": [],
        "source": "unavailable" if not sources_used else "+".join(sources_used),
        "post_offices": pin_post_offices if is_pincode_query else [],
        "warning": "Place search service is currently unreachable. Move map pin or enter address manually.",
    }


async def reverse_geocode_location(lat: float, lng: float) -> Dict[str, Any]:
    # ~55m rounded grid cache to eliminate repeated external geocoder calls & cut latency
    use_rg_cache = _geo_cache_enabled()
    rg_key = (round(float(lat) * 2000.0) / 2000.0, round(float(lng) * 2000.0) / 2000.0)
    now_ts = time.time()
    cached_rg = _REVERSE_GEOCODE_CACHE.get(rg_key) if use_rg_cache else None
    if cached_rg and (now_ts - cached_rg[0]) < _REVERSE_CACHE_TTL_SECONDS:
        out = dict(cached_rg[1])
        out["latitude"] = lat
        out["longitude"] = lng
        return out

    google_key = settings.RESOLVED_GOOGLE_MAPS_API_KEY
    headers = {"User-Agent": "GaonBazaarVillageApp/1.0 (+https://www.apnagaonbazaar.in)"}

    if google_key:
        try:
            async def _rg_google():
                async with httpx.AsyncClient(timeout=4.5, limits=_SHARED_HTTP_LIMITS) as client:
                    return await client.get(
                        "https://maps.googleapis.com/maps/api/geocode/json",
                        params={"latlng": f"{lat},{lng}", "language": "en", "key": google_key},
                    )

            async def _rg_nominatim():
                try:
                    async with httpx.AsyncClient(timeout=4.0, headers=headers, limits=_SHARED_HTTP_LIMITS) as ec:
                        return await _enrich_nominatim_rural_fields(ec, None, lat, lng, headers)
                except Exception:
                    return None

            # Run Google Geocoding and Nominatim rural cross-check in PARALLEL for fast exact village detection
            resp, nom_res = await asyncio.gather(_rg_google(), _rg_nominatim(), return_exceptions=True)
            if isinstance(nom_res, BaseException):
                nom_res = None
            if resp is not None and not isinstance(resp, BaseException) and getattr(resp, "status_code", None) == 200:
                payload = resp.json() or {}
                g_status = str(payload.get("status") or "UNKNOWN")
                if g_status == "OK" and payload.get("results"):
                    g_results = payload["results"]
                    parsed = _parse_google_result(g_results[0], extra_results=g_results[1:6])
                    parsed["source"] = "google"
                    _record_geo_diagnostic("reverse_geocode", "google", "OK", 200)
                    if nom_res:
                        used_nom = False
                        blk_c = (parsed.get("block") or nom_res.get("block") or "").strip()
                        dist_c = (parsed.get("district") or nom_res.get("district") or "").strip()
                        nom_v = _normalize_rural_village_spelling(nom_res.get("village"))
                        nom_v_valid = bool(
                            nom_v
                            and not _is_same_place_name(nom_v, blk_c)
                            and not _is_known_district_alias(nom_v, dist_c)
                            and not _is_division_label(nom_v)
                        )
                        cur_v = (parsed.get("village") or "").strip()
                        if nom_v_valid and (
                            not cur_v
                            or _is_same_place_name(cur_v, blk_c)
                            or _is_known_district_alias(cur_v, dist_c)
                        ):
                            parsed["village"] = nom_v
                            used_nom = True
                        if not (parsed.get("block") or "").strip() and (nom_res.get("block") or "").strip() and not _is_division_label(nom_res.get("block")):
                            parsed["block"] = nom_res["block"]
                            used_nom = True
                        if not (parsed.get("district") or "").strip() and (nom_res.get("district") or "").strip() and not _is_division_label(nom_res.get("district")):
                            parsed["district"] = nom_res["district"]
                            used_nom = True
                        if not (parsed.get("pin_code") or "").strip() and (nom_res.get("pin_code") or "").strip():
                            parsed["pin_code"] = nom_res["pin_code"]
                            used_nom = True
                        if not (parsed.get("post_office") or "").strip() and (nom_res.get("post_office") or "").strip():
                            po_n = nom_res["post_office"]
                            if not _is_same_place_name(po_n, parsed.get("block")):
                                parsed["post_office"] = po_n
                                used_nom = True
                        if not (parsed.get("tola") or "").strip() and (nom_res.get("tola") or "").strip():
                            parsed["tola"] = nom_res["tola"]
                            used_nom = True
                        if used_nom:
                            parsed["source"] = "google+nominatim"
                    final_out = await _finalize_reverse_geocode(parsed, lat, lng)
                    if use_rg_cache:
                        _REVERSE_GEOCODE_CACHE[rg_key] = (now_ts, dict(final_out))
                    return final_out
                err_detail = _sanitize_provider_error(payload.get("error_message"))
                err_ip_match = _IP_IN_MSG_RE.search(err_detail)
                _record_geo_diagnostic(
                    "reverse_geocode", "google", g_status, 200,
                    detail=err_detail, caller_ip=err_ip_match.group(1) if err_ip_match else None,
                )
                _logger.warning("Google Geocoding API non-OK status=%s detail=%s", g_status, err_detail)
                if nom_res:
                    _record_geo_diagnostic("reverse_geocode", nom_res.get("source") or "nominatim", "OK", 200)
                    final_out = await _finalize_reverse_geocode(nom_res, lat, lng)
                    if use_rg_cache:
                        _REVERSE_GEOCODE_CACHE[rg_key] = (now_ts, dict(final_out))
                    return final_out
            elif resp is not None and not isinstance(resp, BaseException) and hasattr(resp, "status_code"):
                err_status = f"HTTP_{resp.status_code}"
                err_detail = ""
                err_reason = None
                caller_ip = None
                try:
                    err_payload = resp.json() or {}
                    if isinstance(err_payload.get("error"), dict):
                        err_status, err_detail, err_reason, caller_ip = _extract_google_v1_error(
                            err_payload, resp.status_code
                        )
                    else:
                        err_status = str(err_payload.get("status") or err_status)
                        err_detail = _sanitize_provider_error(err_payload.get("error_message"))
                        m_ip = _IP_IN_MSG_RE.search(err_detail)
                        caller_ip = m_ip.group(1) if m_ip else None
                except Exception:
                    pass
                _record_geo_diagnostic(
                    "reverse_geocode", "google", err_status, resp.status_code,
                    detail=err_detail, reason=err_reason, caller_ip=caller_ip,
                )
                _logger.warning(
                    "Google Geocoding API HTTP status=%s provider_status=%s reason=%s detail=%s",
                    resp.status_code, err_status, err_reason, err_detail,
                )
                if nom_res:
                    _record_geo_diagnostic("reverse_geocode", nom_res.get("source") or "nominatim", "OK", 200)
                    final_out = await _finalize_reverse_geocode(nom_res, lat, lng)
                    if use_rg_cache:
                        _REVERSE_GEOCODE_CACHE[rg_key] = (now_ts, dict(final_out))
                    return final_out
            elif isinstance(resp, BaseException):
                _record_geo_diagnostic("reverse_geocode", "google", f"ERROR_{type(resp).__name__}", None)
                _logger.warning("Google Geocoding API failed exc=%s", type(resp).__name__)
                if nom_res:
                    _record_geo_diagnostic("reverse_geocode", nom_res.get("source") or "nominatim", "OK", 200)
                    final_out = await _finalize_reverse_geocode(nom_res, lat, lng)
                    if use_rg_cache:
                        _REVERSE_GEOCODE_CACHE[rg_key] = (now_ts, dict(final_out))
                    return final_out
        except Exception as exc:
            _record_geo_diagnostic("reverse_geocode", "google", f"ERROR_{type(exc).__name__}", None)
            _logger.warning("Google Geocoding API failed exc=%s", type(exc).__name__)
    else:
        _record_geo_diagnostic("reverse_geocode", "google", "MISSING_KEY", None)

    try:
        parsed: Optional[Dict[str, Any]] = None
        async with httpx.AsyncClient(timeout=8.0, headers=headers) as client:
            parsed = await _enrich_nominatim_rural_fields(client, None, lat, lng, headers)

        if parsed:
            _record_geo_diagnostic("reverse_geocode", parsed.get("source") or "nominatim", "OK", 200)
            return await _finalize_reverse_geocode(parsed, lat, lng)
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
