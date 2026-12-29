import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import event, select

from app.core.security import create_access_token
from app.db.session import AsyncSessionLocal, async_engine
from app.main import app
from app.models.base import Store, StoreProduct, User
from tests.conftest import issue_and_verify_test_token, verify_test_partner_aadhaar


@pytest.mark.asyncio
async def test_store_products_strict_pagination_column_projection_and_cache():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        v_headers = await issue_and_verify_test_token(client, "9911002211", "vendor", name="Egress Vendor")
        await verify_test_partner_aadhaar(client, v_headers, name="Egress Vendor", last_four_mobile="2211")
        st_res = await client.post(
            "/api/v1/stores/onboard",
            headers=v_headers,
            json={
                "shop_name": "Egress Test Kirana",
                "owner_name": "Egress Vendor",
                "category": "Grocery",
                "latitude": 26.2230,
                "longitude": 85.3520,
                "village": "Test Village",
                "block": "Test Block",
                "district": "Test District",
                "state": "Bihar",
                "pin_code": "843128",
                "upi_id": "egressvendor@upi",
            },
        )
        assert st_res.status_code == 200, st_res.text
        store_id = st_res.json()["id"]

        # Approve and bring store online + seed 45 approved in-stock products
        async with AsyncSessionLocal() as db:
            st = (await db.execute(select(Store).where(Store.id == store_id))).scalars().first()
            st.is_approved = True
            st.is_online = True
            st.status = "approved"
            for i in range(45):
                db.add(
                    StoreProduct(
                        id=f"sp_egress_{i:02d}",
                        store_id=store_id,
                        custom_name_en=f"Atta Pack {i:02d}",
                        custom_name_hi=f"आटा पैक {i:02d}",
                        category="Grocery",
                        unit="1 kg",
                        price=50.0 + i,
                        vendor_price=45.0 + i,
                        display_price=50.0 + i,
                        customer_price=50.0 + i,
                        image_url="https://example.com/item.webp",
                        in_stock=True,
                        stock_quantity=10,
                        approval_status="approved",
                    )
                )
            await db.commit()

        captured_sql = []

        def _capture(conn, cursor, statement, parameters, context, executemany):
            captured_sql.append(statement)

        sync_eng = async_engine.sync_engine
        event.listen(sync_eng, "before_cursor_execute", _capture)
        try:
            # Default request strictly caps at 30 items
            r1 = await client.get(f"/api/v1/stores/{store_id}/products")
            assert r1.status_code == 200
            assert len(r1.json()) == 30
            assert r1.headers["x-total-count"] == "45"
            assert r1.headers["x-limit"] == "30"
            assert r1.headers["x-offset"] == "0"
            assert r1.headers["x-has-more"] == "true"
            assert r1.headers["x-cache"] == "MISS"

            sp_queries = [q for q in captured_sql if "FROM store_products" in q and "COUNT(" not in q.upper()]
            assert len(sp_queries) == 1
            sql_lower = sp_queries[0].lower()
            assert "limit" in sql_lower and "offset" in sql_lower
            for heavy_col in (
                "admin_review_notes",
                "submitted_by_vendor_id",
                "reviewed_by",
                "platform_markup",
                "effective_markup",
            ):
                assert heavy_col not in sql_lower, f"Unexpected unused column in SELECT: {heavy_col}"

            # Requesting >30 items per page is rejected cleanly
            r_too_big = await client.get(f"/api/v1/stores/{store_id}/products?limit=100")
            assert r_too_big.status_code == 422

            # Repeat page 1 hits in-memory cache (0 store_products SELECT queries)
            captured_sql.clear()
            r1_cached = await client.get(f"/api/v1/stores/{store_id}/products")
            assert r1_cached.status_code == 200
            assert r1_cached.headers["x-cache"] == "HIT"
            assert len(r1_cached.json()) == 30
            assert not any("FROM store_products" in q for q in captured_sql)

            # Page 2 fetches remaining 15 items
            r2 = await client.get(f"/api/v1/stores/{store_id}/products?limit=30&offset=30")
            assert r2.status_code == 200
            assert len(r2.json()) == 15
            assert r2.headers["x-has-more"] == "false"

            # Vendor caller sees stripped private payload (never polluted by cached customer response)
            rv = await client.get(f"/api/v1/stores/{store_id}/products?limit=5", headers=v_headers)
            assert rv.status_code == 200
            assert len(rv.json()) == 5
            for item in rv.json():
                assert "display_price" not in item
                assert "platform_markup" not in item
                assert "item_margin" not in item

            # Updating stock immediately invalidates the store products cache
            upd = await client.patch(
                "/api/v1/stores/products/sp_egress_00/stock",
                headers=v_headers,
                json={"in_stock": False, "stock_quantity": 0},
            )
            assert upd.status_code == 200
            r_after = await client.get(f"/api/v1/stores/{store_id}/products")
            assert r_after.status_code == 200
            assert r_after.headers["x-cache"] == "MISS"
            assert r_after.headers["x-total-count"] == "44"
            assert "sp_egress_00" not in {x["id"] for x in r_after.json()}
        finally:
            event.remove(sync_eng, "before_cursor_execute", _capture)


@pytest.mark.asyncio
async def test_revoked_tokens_cached_in_memory_and_logout_immediate():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        headers = await issue_and_verify_test_token(client, "9911002222", "customer", name="Cache Cust")

        captured_sql = []

        def _capture(conn, cursor, statement, parameters, context, executemany):
            captured_sql.append(statement)

        sync_eng = async_engine.sync_engine
        event.listen(sync_eng, "before_cursor_execute", _capture)
        try:
            for _ in range(5):
                r = await client.get("/api/v1/notifications", headers=headers)
                assert r.status_code == 200
            rev_selects = [q for q in captured_sql if "revoked_tokens" in q.lower() and q.strip().upper().startswith("SELECT")]
            assert len(rev_selects) <= 1, f"Expected <=1 revoked_tokens SELECT across 5 calls, got {len(rev_selects)}"
        finally:
            event.remove(sync_eng, "before_cursor_execute", _capture)

        # Logout revokes immediately in memory + Postgres
        lr = await client.post("/api/v1/auth/logout", headers=headers)
        assert lr.status_code == 200
        after_logout = await client.get("/api/v1/notifications", headers=headers)
        assert after_logout.status_code == 401


@pytest.mark.asyncio
async def test_users_and_admin_endpoints_paginated_without_aadhaar_blob_egress(admin_headers):
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        captured_sql = []

        def _capture(conn, cursor, statement, parameters, context, executemany):
            captured_sql.append(statement)

        sync_eng = async_engine.sync_engine
        event.listen(sync_eng, "before_cursor_execute", _capture)
        try:
            rn = await client.get("/api/v1/stores/nearby?latitude=26.2230&longitude=85.3520")
            assert rn.status_code == 200
            nearby_user_queries = [q.lower() for q in captured_sql if "from users" in q.lower()]
            for q in nearby_user_queries:
                assert "aadhaar_data" not in q, "Public /stores/nearby must not select users.aadhaar_data"

            captured_sql.clear()
            rd = await client.get("/api/v1/admin/users/directory?limit=2&offset=0&scope=all", headers=admin_headers)
            assert rd.status_code == 200
            assert len(rd.json()) <= 2
            assert "x-total-count" in rd.headers
            assert not any("from orders" in q.lower() and "count(" not in q.lower() for q in captured_sql)

            captured_sql.clear()
            rc = await client.get("/api/v1/admin/customers?limit=2&offset=0&scope=all", headers=admin_headers)
            assert rc.status_code == 200
            assert len(rc.json()) <= 2
            assert "x-total-count" in rc.headers
            cust_user_queries = [q.lower() for q in captured_sql if "from users" in q.lower()]
            for q in cust_user_queries:
                assert "aadhaar_data" not in q
                assert "saved_bank_accounts" not in q
            assert not any("from orders" in q.lower() and "count(" not in q.lower() for q in captured_sql)

            captured_sql.clear()
            rv = await client.get("/api/v1/admin/vendors?limit=5&offset=0&scope=all", headers=admin_headers)
            assert rv.status_code == 200
            assert "x-total-count" in rv.headers
            for q in [q.lower() for q in captured_sql if "from users" in q.lower()]:
                assert "aadhaar_data" not in q

            captured_sql.clear()
            rr = await client.get("/api/v1/admin/runners?limit=5&offset=0&scope=all", headers=admin_headers)
            assert rr.status_code == 200
            assert "x-total-count" in rr.headers
            for q in [q.lower() for q in captured_sql if "from users" in q.lower()]:
                assert "aadhaar_data" not in q

            captured_sql.clear()
            ro = await client.get("/api/v1/admin/orders?limit=5&offset=0&scope=all", headers=admin_headers)
            assert ro.status_code == 200
            assert "x-total-count" in ro.headers
            for q in [q.lower() for q in captured_sql if "from users" in q.lower()]:
                assert "aadhaar_data" not in q
        finally:
            event.remove(sync_eng, "before_cursor_execute", _capture)
