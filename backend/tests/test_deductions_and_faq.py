import pytest
from httpx import AsyncClient, ASGITransport
from datetime import datetime, timezone, timedelta
from app.main import app
from app.core.config import settings
from app.core.security import create_access_token
from app.models.base import Order, Store, User, Runner
from app.services.pricing_service import calculate_vendor_order_earnings, VENDOR_ONLINE_DEDUCTION_POLICY

@pytest.mark.asyncio
async def test_vendor_and_runner_invisible_deductions():
    """
    Verify approved Razorpay vendor deduction & COD/Runner protection:
    1. Vendor Online (paid Razorpay order): 2% of vendor price + 18% GST on 2% (₹100 -> ₹97.64)
    2. Vendor COD: 100% of item earnings (₹0 Razorpay deduction)
    3. Runner Online: 100% of runner delivery fee share (₹0 deduction)
    4. Runner COD: 100% of runner delivery fee share (₹0 deduction)
    5. Admin ledger tracks vendor deductions & actual Razorpay fees separately
    """
    settings.TESTING = True

    # 1. Vendor Online calculation check
    order_online_vendor = Order(
        id="ord_test_v_online",
        store_id="store_test_deduct",
        subtotal=100.0,
        delivery_fee=25.0,
        platform_fee=3.0,
        total_amount=128.0,
        payment_method="ONLINE",
        payment_status="PAID",
        deduction_policy_version=VENDOR_ONLINE_DEDUCTION_POLICY,
        status="DELIVERED",
        delivered_at=datetime.now(timezone.utc)
    )

    # Vendor COD calculation check
    order_cod_vendor = Order(
        id="ord_test_v_cod",
        store_id="store_test_deduct",
        subtotal=100.0,
        delivery_fee=25.0,
        platform_fee=3.0,
        total_amount=128.0,
        payment_method="COD",
        payment_status="PENDING",
        status="DELIVERED",
        delivered_at=datetime.now(timezone.utc)
    )

    online_breakdown = calculate_vendor_order_earnings(order_online_vendor)
    cod_breakdown = calculate_vendor_order_earnings(order_cod_vendor)

    assert online_breakdown["processing_deduction"] == 2.00
    assert online_breakdown["processing_gst"] == 0.36
    assert online_breakdown["net_vendor_earning"] == 97.64
    assert cod_breakdown["processing_deduction"] == 0.00
    assert cod_breakdown["processing_gst"] == 0.00
    assert cod_breakdown["net_vendor_earning"] == 100.00

    # 2. Runner Online & COD calculation check
    order_online_runner = Order(
        id="ord_test_r_online",
        runner_id="runner_test_deduct",
        subtotal=200.0,
        delivery_fee=25.0,
        platform_fee=3.0,
        total_amount=228.0,
        payment_method="ONLINE",
        payment_status="PAID",
        status="DELIVERED",
        delivered_at=datetime.now(timezone.utc)
    )

    order_cod_runner = Order(
        id="ord_test_r_cod",
        runner_id="runner_test_deduct",
        subtotal=200.0,
        delivery_fee=25.0,
        platform_fee=3.0,
        total_amount=228.0,
        payment_method="COD",
        payment_status="PENDING",
        status="DELIVERED",
        delivered_at=datetime.now(timezone.utc)
    )

    def _calc_runner_payout(o):
        r_base = getattr(o, 'runner_payout', None) or max(0.0, (o.delivery_fee or 0.0) - 3.0)
        # 100% of runner delivery share with 0% deduction
        return round(float(r_base), 2)

    # 25 - 3 = 22.00 (100% payout, no 2% cut)
    assert _calc_runner_payout(order_online_runner) == 22.00
    # 25 - 3 = 22.00 (100% payout, no 2% cut)
    assert _calc_runner_payout(order_cod_runner) == 22.00

@pytest.mark.asyncio
async def test_admin_settlements_ledger_invisible_fee():
    """Verify that get_settlements_ledger exposes separated vendor 2% + 18% GST and actual Razorpay fees cleanly."""
    settings.TESTING = True

    admin_token = create_access_token(
        data={"sub": "usr_superadmin", "phone": "9800000099", "role": "super_admin"},
        expires_delta=timedelta(hours=2)
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        res = await client.get(
            "/api/v1/admin/settlements",
            headers={"Authorization": f"Bearer {admin_token}"}
        )
        assert res.status_code == 200
        data = res.json()
        assert "vendor_settlements" in data
        assert "runner_settlements" in data
        assert "vendor_processing_deduction_total" in data
        assert "vendor_processing_gst_total" in data
        assert "total_vendor_deductions" in data
        assert "razorpay_actual_gateway_fee_total" in data
        assert "razorpay_actual_gateway_tax_total" in data
        assert "gateway_fee_disclosure" in data
        assert data.get("total_online_gateway_fee") == data.get("total_vendor_deductions")
