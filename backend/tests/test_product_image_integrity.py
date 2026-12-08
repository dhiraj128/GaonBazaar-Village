import pytest
from httpx import AsyncClient, ASGITransport
from app.main import app

from app.services.catalog_service import (
    EXTRA_VERIFIED_CATALOG_ITEMS,
    LEGACY_BROKEN_OR_WRONG_IMAGE_MARKERS,
    MASTER_CATALOG_SEED,
)

# Prohibited broken or visually wrong legacy image identifiers
PROHIBITED_IMAGE_FRAGMENTS = list(LEGACY_BROKEN_OR_WRONG_IMAGE_MARKERS) + [
    "photo-1515543237350",  # Aquarium fish (prohibited for Dal/Pulses)
    "photo-1599488615731",  # Cooked dal bowl (prohibited for raw Dal)
]

# Authoritative curated catalog asset filenames in Supabase product-images bucket
VERIFIED_IMAGE_STANDARDS = {
    item["id"]: f"/product-images/{item['id']}.jpg"
    for item in (*MASTER_CATALOG_SEED, *EXTRA_VERIFIED_CATALOG_ITEMS)
}

@pytest.mark.asyncio
async def test_global_catalog_images_integrity():
    """Verify that every global catalog item has a verified image and no prohibited mismatched images exist."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get("/api/v1/catalog/global")
        assert res.status_code == 200, f"Failed to fetch global catalog: {res.text}"
        items = res.json()
        assert len(items) > 0, "Global catalog must not be empty"

        for item in items:
            img = item.get("image_url") or ""
            item_id = item.get("id")
            if item_id in VERIFIED_IMAGE_STANDARDS:
                assert img, f"Master catalog item {item_id} has missing image_url"
                assert item.get("image_verified") is True

            # 1. Assert no prohibited image fragment is present
            for bad in PROHIBITED_IMAGE_FRAGMENTS:
                if img:
                    assert bad not in img, (
                        f"Product {item_id} ({item.get('name_en')}) uses prohibited image fragment '{bad}': {img}"
                    )

            # 2. Assert key staple items match authoritative verified standards
            if item_id in VERIFIED_IMAGE_STANDARDS:
                expected_fragment = VERIFIED_IMAGE_STANDARDS[item_id]
                assert expected_fragment in img, (
                    f"Product {item_id} ({item.get('name_en')}) image '{img}' does not match standard '{expected_fragment}'"
                )

@pytest.mark.asyncio
async def test_store_products_images_integrity():
    """Verify that store products populated from catalog do not contain prohibited images."""
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Check products of store 1 (Sharma Kirana)
        res = await client.get("/api/v1/stores/str_01/products")
        assert res.status_code == 200
        products = res.json()
        assert len(products) > 0

        for p in products:
            img = p.get("image_url") or ""
            for bad in PROHIBITED_IMAGE_FRAGMENTS:
                if img:
                    assert bad not in img, (
                        f"Store product {p.get('id')} ({p.get('name_en')}) contains prohibited image '{bad}': {img}"
                    )
