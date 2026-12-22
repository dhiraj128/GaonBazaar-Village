import time
import pytest
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.services.geo_service import (
    calculate_haversine_distance,
    is_within_service_radius,
    get_nearest_pilot_locality,
)
from app.core.config import settings
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


def test_haversine_distance_calculation():
    # Minapur center to Chaturshi (~1.0 km)
    dist = calculate_haversine_distance(26.2153, 85.3456, 26.2230, 85.3520)
    assert 0.5 < dist < 2.0


def test_service_radius_enforcement():
    # Inside 8 km policy
    is_serv, dist = is_within_service_radius(26.2230, 85.3520, 26.2080, 85.3370)
    assert is_serv is True
    assert dist <= settings.MAX_DELIVERY_RADIUS_KM

    # Outside 8 km policy (e.g. Patna or Muzaffarpur town center 25 km away)
    is_serv_far, dist_far = is_within_service_radius(26.2230, 85.3520, 26.1200, 85.3900)
    assert is_serv_far is False
    assert dist_far > 8.0


def test_nearest_pilot_locality():
    loc, dist = get_nearest_pilot_locality(26.2230, 85.3520)
    assert loc is not None
    assert "Chaturshi" in loc["name"]
    assert dist < 0.1


@pytest.mark.asyncio
async def test_google_places_v1_search_and_multi_result_reverse_geocode(monkeypatch):
    """Places API (New) POST + Geocoding results[:4] scan preserve rural Chaturshi without Minapur confusion."""
    import app.services.geo_service as geo_svc

    captured_calls = []

    class _MockResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _MockClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, json=None, headers=None, **kwargs):
            captured_calls.append(("POST", url, json, headers))
            if "places.googleapis.com/v1/places:searchText" in url:
                return _MockResp(200, {
                    "places": [
                        {
                            "displayName": {"text": "Chatursi"},
                            "formattedAddress": "Chatursi, Minapur, Muzaffarpur, Bihar 843129, India",
                            "location": {"latitude": 26.32455, "longitude": 85.26390},
                            "addressComponents": [
                                {"longText": "Chatursi", "types": ["sublocality_level_1", "political"]},
                                {"longText": "Minapur", "types": ["administrative_area_level_3", "political"]},
                                {"longText": "Muzaffarpur", "types": ["administrative_area_level_2", "political"]},
                                {"longText": "Bihar", "types": ["administrative_area_level_1", "political"]},
                                {"longText": "843129", "types": ["postal_code"]},
                            ],
                        }
                    ]
                })
            return _MockResp(200, {"elements": []})

        async def get(self, url, params=None, **kwargs):
            captured_calls.append(("GET", url, params))
            if "maps.googleapis.com/maps/api/geocode/json" in url:
                return _MockResp(200, {
                    "status": "OK",
                    "results": [
                        {
                            "formatted_address": "87F7+RH7, NH527C, Minapur, Bihar 843129, India",
                            "geometry": {"location": {"lat": 26.32455, "lng": 85.26390}},
                            "address_components": [
                                {"long_name": "87F7+RH7", "types": ["plus_code"]},
                                {"long_name": "NH527C", "types": ["route"]},
                                {"long_name": "Minapur", "types": ["administrative_area_level_3"]},
                                {"long_name": "Bihar", "types": ["administrative_area_level_1"]},
                            ],
                        },
                        {
                            "formatted_address": "Chatursi, Minapur, Muzaffarpur, Bihar 843129, India",
                            "geometry": {"location": {"lat": 26.32455, "lng": 85.26390}},
                            "address_components": [
                                {"long_name": "Chatursi", "types": ["administrative_area_level_4"]},
                                {"long_name": "Minapur", "types": ["administrative_area_level_3"]},
                                {"long_name": "Muzaffarpur", "types": ["administrative_area_level_2"]},
                                {"long_name": "Bihar", "types": ["administrative_area_level_1"]},
                                {"long_name": "843129", "types": ["postal_code"]},
                            ],
                        },
                    ],
                })
            return _MockResp(200, {})

    monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _MockClient)
    monkeypatch.setenv("GOOGLE_MAPS_API_KEY", "AIzaTestBackendKeyForUnitTestsOnly12345")
    monkeypatch.setattr(settings, "GOOGLE_MAPS_API_KEY", "AIzaTestBackendKeyForUnitTestsOnly12345")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        s_res = await client.get("/api/v1/addresses/search?q=Chaturshi&lat=26.32455&lng=85.26390")
        assert s_res.status_code == 200
        s_data = s_res.json()
        assert s_data["source"] == "google"
        assert s_data["results"][0]["village"] == "Chaturshi"
        assert s_data["results"][0]["block"] == "Minapur"
        assert s_data["results"][0]["district"] == "Muzaffarpur"
        assert s_data["results"][0]["pin_code"] == "843129"

        # Verify Places API (New) POST contract + headers
        post_calls = [c for c in captured_calls if c[0] == "POST" and "places:searchText" in c[1]]
        assert len(post_calls) == 1
        assert post_calls[0][2]["textQuery"] == "Chaturshi"
        assert post_calls[0][2]["regionCode"] == "IN"
        assert "X-Goog-Api-Key" in post_calls[0][3]
        assert "places.location" in post_calls[0][3]["X-Goog-FieldMask"]

        rg_res = await client.get("/api/v1/addresses/reverse-geocode?lat=26.32455&lng=85.26390")
        assert rg_res.status_code == 200
        rg_data = rg_res.json()
        assert rg_data["source"] == "google"
        assert rg_data["village"] == "Chaturshi"
        assert rg_data["block"] == "Minapur"
        assert rg_data["district"] == "Muzaffarpur"
        assert rg_data["pin_code"] == "843129"

        diag_res = await client.get("/api/v1/addresses/geo-status")
        assert diag_res.status_code == 200
        diag = diag_res.json()
        assert diag["google_key_configured"] is True
        assert diag["places_api"] == "places.googleapis.com/v1/places:searchText"
        assert diag["operations"]["places_search"]["provider"] == "google"
        assert diag["operations"]["places_search"]["status"] == "OK"
        assert diag["operations"]["reverse_geocode"]["status"] == "OK"
        assert "AIzaTestBackendKeyForUnitTestsOnly12345" not in str(diag)


@pytest.mark.asyncio
async def test_google_denied_diagnostics_and_cross_app_coordinate_fidelity(monkeypatch):
    """Non-secret Google denial telemetry works and exact Vendor/Customer coords flow unchanged to Runner."""
    import app.services.geo_service as geo_svc

    class _DeniedMockResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _DeniedMockClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, **kwargs):
            return _DeniedMockResp(403, {"error": {"status": "PERMISSION_DENIED", "message": "Referer mismatch"}})

        async def get(self, url, params=None, **kwargs):
            return _DeniedMockResp(200, {"status": "REQUEST_DENIED", "results": []})

    monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _DeniedMockClient)
    monkeypatch.setenv("GOOGLE_MAPS_API_KEY", "AIzaTestSecretShouldNotLeakInDiagnostics")
    monkeypatch.setattr(settings, "GOOGLE_MAPS_API_KEY", "AIzaTestSecretShouldNotLeakInDiagnostics")

    ts = int(time.time() * 100) % 100000000
    vendor_phone = f"97{ts:08d}"
    cust_phone = f"95{ts:08d}"
    runner_phone = f"94{ts:08d}"
    adm_headers = {"X-Admin-Key": settings.ADMIN_API_KEY}

    vendor_lat, vendor_lng = 26.324557, 85.263908
    cust_lat, cust_lng = 26.329124, 85.268443

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Geo diagnostics records denial safely without leaking key
        await client.get("/api/v1/addresses/search?q=Chaturshi")
        await client.get("/api/v1/addresses/reverse-geocode?lat=26.32455&lng=85.26390")
        diag = (await client.get("/api/v1/addresses/geo-status")).json()
        assert diag["operations"]["places_search"]["status"] == "PERMISSION_DENIED"
        assert "AIzaTestSecret" not in str(diag)

        # Vendor saves exact store pickup coordinates
        v_headers = await issue_and_verify_test_token(client, vendor_phone, "vendor")
        await verify_test_partner_aadhaar(client, v_headers, name="Rameshwar Prasad")
        st_res = await client.post("/api/v1/stores/onboard", headers=v_headers, json={
            "shop_name": "Chaturshi Fresh Mart",
            "owner_name": "Rameshwar Prasad",
            "category": "Grocery",
            "latitude": vendor_lat,
            "longitude": vendor_lng,
            "village": "Chaturshi",
            "landmark": "Middle School Road",
            "block": "Minapur",
            "district": "Muzaffarpur",
        })
        assert st_res.status_code == 200
        store_id = st_res.json()["id"]
        assert st_res.json()["latitude"] == pytest.approx(vendor_lat, abs=1e-6)
        assert st_res.json()["longitude"] == pytest.approx(vendor_lng, abs=1e-6)

        await client.post(f"/api/v1/admin/vendors/{store_id}/approve", headers=adm_headers)
        await client.patch("/api/v1/stores/status", headers=v_headers, json={"is_online": True})
        p_res = await client.post("/api/v1/vendor/products", headers=v_headers, json={
            "custom_name_en": "Desi Chana",
            "custom_name_hi": "देसी चना",
            "category": "Grocery",
            "unit": "1 kg",
            "price": 90.0,
            "mrp": 100.0,
            "stock_quantity": 25,
            "in_stock": True,
        })
        assert p_res.status_code == 200
        prod_id = p_res.json()["id"]
        await client.patch(f"/api/v1/stores/products/{prod_id}/stock", headers=v_headers, json={"in_stock": True, "stock_quantity": 25})

        # Customer saves exact delivery coordinates & places COD order
        c_headers = await issue_and_verify_test_token(client, cust_phone, "customer")
        addr_res = await client.post("/api/v1/addresses", headers=c_headers, json={
            "title": "Home",
            "recipient_name": "Sita Devi",
            "phone": cust_phone,
            "latitude": cust_lat,
            "longitude": cust_lng,
            "village": "Chaturshi",
            "tola": "Purvi Tola",
            "landmark": "Banyan Tree",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "state": "Bihar",
            "pin_code": "843129",
            "is_default": True,
        })
        assert addr_res.status_code == 201
        addr_id = addr_res.json()["id"]

        ord_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": store_id,
            "delivery_address_id": addr_id,
            "payment_method": "COD",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert ord_res.status_code == 201
        order_id = ord_res.json()["id"]

        await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "ACCEPT"})
        await client.post(f"/api/v1/vendor/orders/{order_id}/action", headers=v_headers, json={"action": "PACK"})

        # Register fresh Runner -> starts with None coords until GPS location sent
        r_headers = await issue_and_verify_test_token(client, runner_phone, "runner")
        r_me_initial = (await client.get("/api/v1/runner/me", headers=r_headers)).json()
        assert r_me_initial["current_latitude"] is None
        assert r_me_initial["current_longitude"] is None

        runner_id = r_me_initial["id"]
        await client.post(f"/api/v1/admin/runners/{runner_id}/approve", headers=adm_headers)
        await client.patch("/api/v1/runner/status", headers=r_headers, json={"is_online": True})

        loc_res = await client.put("/api/v1/runner/location", headers=r_headers, json={"latitude": 26.32201, "longitude": 85.26102})
        assert loc_res.status_code == 200
        r_me_updated = (await client.get("/api/v1/runner/me", headers=r_headers)).json()
        assert r_me_updated["current_latitude"] == pytest.approx(26.32201, abs=1e-6)
        assert r_me_updated["current_longitude"] == pytest.approx(85.26102, abs=1e-6)

        # Accept & inspect Runner payload -> exact store & customer coordinates match without substitution
        acc_res = await client.post(f"/api/v1/runner/jobs/{order_id}/action", headers=r_headers, json={"action": "ACCEPT"})
        assert acc_res.status_code == 200
        jobs = (await client.get("/api/v1/runner/jobs", headers=r_headers)).json()
        matched = [j for j in jobs if j["id"] == order_id]
        assert len(matched) == 1
        assert matched[0]["store_latitude"] == pytest.approx(vendor_lat, abs=1e-6)
        assert matched[0]["store_longitude"] == pytest.approx(vendor_lng, abs=1e-6)
        assert matched[0]["delivery_latitude"] == pytest.approx(cust_lat, abs=1e-6)
        assert matched[0]["delivery_longitude"] == pytest.approx(cust_lng, abs=1e-6)
        assert matched[0]["distance_km"] > 0.0

        # Also verify exact zero-distance order stays 0.0 (never replaced by fake 1.2)
        same_loc_addr = (await client.post("/api/v1/addresses", headers=c_headers, json={
            "title": "Store Pickup",
            "recipient_name": "Sita Devi",
            "phone": cust_phone,
            "latitude": vendor_lat,
            "longitude": vendor_lng,
            "village": "Chaturshi",
            "landmark": "Middle School Road",
            "block": "Minapur",
            "district": "Muzaffarpur",
            "state": "Bihar",
            "pin_code": "843129",
            "is_default": False,
        })).json()["id"]
        zero_ord_res = await client.post("/api/v1/orders", headers=c_headers, json={
            "store_id": store_id,
            "delivery_address_id": same_loc_addr,
            "payment_method": "COD",
            "items": [{"product_id": prod_id, "quantity": 1}],
        })
        assert zero_ord_res.status_code == 201
        assert zero_ord_res.json()["distance_km"] == 0.0


@pytest.mark.asyncio
async def test_nearby_landmarks_villages_and_postal_block_reconciliation(monkeypatch):
    """Conflicting PIN 843129 (Bochaha) reconciles to 843128 (Minapur/Chatursi), and nearby places rank by distance."""
    import app.services.geo_service as geo_svc

    class _MockResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class _MockClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, json=None, headers=None, **kwargs):
            if "places.googleapis.com/v1/places:searchNearby" in url:
                return _MockResp(200, {
                    "places": [
                        {
                            "displayName": {"text": "NH527C"},
                            "location": {"latitude": 26.32460, "longitude": 85.26395},
                            "types": ["route"],
                        },
                        {
                            "displayName": {"text": "Minapur"},
                            "location": {"latitude": 26.2153, "longitude": 85.3456},
                            "types": ["administrative_area_level_3", "political"],
                        },
                        {
                            "displayName": {"text": "Chaturshi Middle School"},
                            "location": {"latitude": 26.32510, "longitude": 85.26440},
                            "types": ["school", "point_of_interest"],
                            "primaryType": "school",
                        },
                        {
                            "displayName": {"text": "Barhanda"},
                            "location": {"latitude": 26.33400, "longitude": 85.27400},
                            "types": ["locality", "political"],
                        },
                        {
                            "displayName": {"text": "Banghara"},
                            "location": {"latitude": 26.34200, "longitude": 85.27900},
                            "types": ["locality", "political"],
                        },
                        {
                            "displayName": {"text": "Far Town 20km"},
                            "location": {"latitude": 26.12000, "longitude": 85.39000},
                            "types": ["locality", "political"],
                        },
                    ]
                })
            return _MockResp(200, {"elements": []})

        async def get(self, url, params=None, **kwargs):
            if "maps.googleapis.com/maps/api/geocode/json" in url:
                return _MockResp(200, {
                    "status": "OK",
                    "results": [
                        {
                            "formatted_address": "Chatursi, Minapur, Muzaffarpur, Bihar 843129, India",
                            "geometry": {"location": {"lat": 26.32455, "lng": 85.26390}},
                            "address_components": [
                                {"long_name": "Chatursi", "types": ["administrative_area_level_4"]},
                                {"long_name": "Minapur", "types": ["administrative_area_level_3"]},
                                {"long_name": "Muzaffarpur", "types": ["administrative_area_level_2"]},
                                {"long_name": "Bihar", "types": ["administrative_area_level_1"]},
                                {"long_name": "843129", "types": ["postal_code"]},
                            ],
                        }
                    ],
                })
            if "api.postalpincode.in/pincode/843129" in url:
                return _MockResp(200, [{
                    "Status": "Success",
                    "PostOffice": [{"Name": "Narma", "Block": "Bochaha", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843129"}],
                }])
            if "api.postalpincode.in/postoffice/Chatursi" in url:
                return _MockResp(200, [{
                    "Status": "Success",
                    "PostOffice": [{"Name": "Chatursi", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"}],
                }])
            if "api.postalpincode.in/pincode/843128" in url:
                return _MockResp(200, [{
                    "Status": "Success",
                    "PostOffice": [
                        {"Name": "Chatursi", "Block": "Minapur", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"},
                        {"Name": "Barhanda", "Block": "Minapur", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"},
                    ],
                }])
            return _MockResp(200, {})

    monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _MockClient)
    monkeypatch.setenv("GOOGLE_MAPS_API_KEY", "AIzaTestBackendKeyNearbyAndPinCheck")
    monkeypatch.setattr(settings, "GOOGLE_MAPS_API_KEY", "AIzaTestBackendKeyNearbyAndPinCheck")

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/addresses/reverse-geocode?lat=26.32455&lng=85.26390")
        assert res.status_code == 200
        data = res.json()
        assert data["village"] == "Chaturshi"
        assert data["block"] == "Minapur"
        assert data["pin_code"] == "843128"
        assert data["pin_verified"] is True
        assert data["near_landmark"] == "Chaturshi Middle School"
        assert data["nearby_villages"] == ["Barhanda", "Banghara"]
        assert "Minapur" not in data["nearby_villages"]
        assert "Far Town 20km" not in data["nearby_villages"]

        nb = await client.get("/api/v1/addresses/nearby?lat=26.32455&lng=85.26390&village=Chaturshi&block=Minapur")
        assert nb.status_code == 200
        assert nb.json()["near_landmark"] == "Chaturshi Middle School"
        assert nb.json()["nearby_villages"] == ["Barhanda", "Banghara"]


@pytest.mark.asyncio
async def test_geo_status_probe_sanitizes_provider_errors_and_prefers_server_key(monkeypatch):
    from app.core.config import settings
    from app.services import geo_service as geo_svc

    monkeypatch.setenv("GOOGLE_MAPS_API_KEY", "AIzaLegacyFallbackKeyShouldNotBeUsed123456")
    monkeypatch.setenv("GOOGLE_MAPS_SERVER_API_KEY", "AIzaDedicatedServerKeyForRenderTest7890")
    assert settings.GOOGLE_MAPS_KEY_ENV_SOURCE == "GOOGLE_MAPS_SERVER_API_KEY"
    assert settings.RESOLVED_GOOGLE_MAPS_API_KEY == "AIzaDedicatedServerKeyForRenderTest7890"

    class _MockResp:
        def __init__(self, status_code: int, payload: dict):
            self.status_code = status_code
            self._payload = payload
            self.text = str(payload)

        def json(self):
            return self._payload

    class _MockClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def get(self, url, params=None, headers=None, **kwargs):
            if "api.ipify.org" in url:
                return _MockResp(200, {"ip": "44.226.145.213"})
            if "maps.googleapis.com/maps/api/geocode/json" in url:
                return _MockResp(
                    200,
                    {
                        "status": "REQUEST_DENIED",
                        "error_message": "This IP, site or mobile application is not authorized to use AIzaDedicatedServerKeyForRenderTest7890 from 44.226.145.213.",
                    },
                )
            if "nominatim.openstreetmap.org/reverse" in url:
                return _MockResp(
                    200,
                    {
                        "lat": "26.32455",
                        "lon": "85.26390",
                        "display_name": "SubCentre, Chatursi, Minapur, Muzaffarpur, Bihar, 843129, India",
                        "address": {
                            "village": "Chatursi",
                            "county": "Minapur",
                            "state_district": "Muzaffarpur",
                            "state": "Bihar",
                            "postcode": "843129",
                        },
                    },
                )
            if "nominatim.openstreetmap.org/search" in url:
                return _MockResp(
                    200,
                    [
                        {
                            "lat": "26.32455",
                            "lon": "85.26390",
                            "display_name": "Chaturshi, Minapur, Muzaffarpur, Bihar, 843129, India",
                            "address": {
                                "village": "Chatursi",
                                "county": "Minapur",
                                "state_district": "Muzaffarpur",
                                "state": "Bihar",
                                "postcode": "843129",
                            },
                        }
                    ],
                )
            if "api.postalpincode.in/pincode/843129" in url:
                return _MockResp(200, [{"Status": "Success", "PostOffice": [{"Name": "Narma", "Block": "Bochaha", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843129"}]}])
            if "api.postalpincode.in/postoffice/Chaturshi" in url or "api.postalpincode.in/postoffice/Chatursi" in url:
                return _MockResp(200, [{"Status": "Success", "PostOffice": [{"Name": "Chatursi", "Block": "Minapur", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"}]}])
            if "api.postalpincode.in/pincode/843128" in url:
                return _MockResp(200, [{"Status": "Success", "PostOffice": [{"Name": "Chatursi", "Block": "Minapur", "District": "Muzaffarpur", "State": "Bihar", "Pincode": "843128"}]}])
            return _MockResp(404, {})

        async def post(self, url, json=None, data=None, headers=None, **kwargs):
            if "places.googleapis.com/v1/places:search" in url:
                return _MockResp(
                    403,
                    {
                        "error": {
                            "code": 403,
                            "status": "PERMISSION_DENIED",
                            "message": "Requests from IP address 44.226.145.213 are blocked.",
                            "details": [
                                {
                                    "reason": "API_KEY_IP_ADDRESS_BLOCKED",
                                    "metadata": {"callerIp": "44.226.145.213", "service": "places.googleapis.com"},
                                }
                            ],
                        }
                    },
                )
            return _MockResp(404, {})

    monkeypatch.setattr(geo_svc.httpx, "AsyncClient", _MockClient)

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/addresses/geo-status?probe=1")
        assert res.status_code == 200
        body = res.json()
        assert body["google_key_env_source"] == "GOOGLE_MAPS_SERVER_API_KEY"
        assert body["outbound_ip"] == "44.226.145.213"
        assert body["operations"]["reverse_geocode"]["provider"] == "nominatim"
        assert body["operations"]["reverse_geocode"]["status"] == "OK"
        assert body["google_operations"]["places_nearby"]["reason"] == "API_KEY_IP_ADDRESS_BLOCKED"
        assert body["google_operations"]["places_nearby"]["caller_ip"] == "44.226.145.213"
        assert body["google_operations"]["places_search"]["reason"] == "API_KEY_IP_ADDRESS_BLOCKED"
        assert body["google_operations"]["reverse_geocode"]["status"] == "REQUEST_DENIED"
        assert "AIza" not in (body["google_operations"]["reverse_geocode"]["detail"] or "")
        assert "[REDACTED]" in (body["google_operations"]["reverse_geocode"]["detail"] or "")
        assert "IP restriction rejecting Render's outbound IP" in body["diagnosis_hint"]

        search_res = await client.get("/api/v1/addresses/search?q=Chaturshi")
        assert search_res.status_code == 200
        assert search_res.json()["results"][0]["pin_code"] == "843128"
        assert search_res.json()["results"][0]["pin_verified"] is True


def test_classify_google_diagnosis_cases():
    from app.services.geo_service import _classify_google_diagnosis

    assert "Billing" in _classify_google_diagnosis({
        "places_search": {"provider": "google", "status": "PERMISSION_DENIED", "reason": "BILLING_DISABLED", "detail": "This API method requires billing to be enabled. [service=places.googleapis.com]"},
    })
    assert "API restrictions" in _classify_google_diagnosis({
        "places_search": {"provider": "google", "status": "PERMISSION_DENIED", "reason": "API_KEY_SERVICE_BLOCKED", "detail": "Requests to this API places.googleapis.com method searchText are blocked."},
    })
    assert "Android/HTTP-referrer" in _classify_google_diagnosis({
        "places_search": {"provider": "google", "status": "PERMISSION_DENIED", "reason": "API_KEY_ANDROID_APP_BLOCKED", "detail": "Requests from this Android client application are blocked. [service=places.googleapis.com]"},
    })
    assert "IP restriction rejecting Render's outbound IP" in _classify_google_diagnosis({
        "places_search": {"provider": "google", "status": "PERMISSION_DENIED", "reason": "API_KEY_IP_ADDRESS_BLOCKED", "detail": "Requests from IP address 44.226.145.213 are blocked. [service=places.googleapis.com]"},
    })
    assert "operational" in _classify_google_diagnosis({
        "places_search": {"provider": "google", "status": "OK"},
        "places_nearby": {"provider": "google", "status": "OK"},
        "reverse_geocode": {"provider": "google", "status": "OK"},
    })
