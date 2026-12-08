from pathlib import Path


def _portal_root() -> Path:
    repo_root = Path(__file__).resolve().parent.parent.parent
    return repo_root / "apps" / "admin"


def test_runner_action_buttons_vertical_stack():
    """Verify runner action buttons on active delivery screen are stacked vertically in strict order."""
    admin_root = _portal_root()
    assert (admin_root / "public" / "runner" / "index.html").exists()

    runner_tsx = (admin_root / "src" / "portals" / "runner" / "RunnerApp.tsx").read_text(encoding="utf-8")

    # Locate action controls in strict vertical sequence: Navigate -> Chat -> Call
    assert 'id="btn-navigate-customer"' in runner_tsx
    assert 'openOrderChat(' in runner_tsx
    assert 'id="cust-phone-link"' in runner_tsx

    pos_nav = runner_tsx.find('id="btn-navigate-customer"')
    pos_chat = runner_tsx.find('openOrderChat(')
    pos_call = runner_tsx.find('id="cust-phone-link"')

    assert pos_nav < pos_chat < pos_call, (
        f"Expected order: Navigate < Chat < Call. Got: nav={pos_nav}, chat={pos_chat}, call={pos_call}"
    )

    assert "flex flex-col gap-y-3 w-full" in runner_tsx


def test_touch_targets_and_otp_accessibility():
    """Verify OTP input fields and critical portal action buttons have minimum 48px touch targets."""
    admin_root = _portal_root()
    assert (admin_root / "public" / "vendor" / "index.html").exists()
    assert (admin_root / "public" / "customer" / "index.html").exists()

    runner_tsx = (admin_root / "src" / "portals" / "runner" / "RunnerApp.tsx").read_text(encoding="utf-8")
    vendor_tsx = (admin_root / "src" / "portals" / "vendor" / "VendorApp.tsx").read_text(encoding="utf-8")
    customer_order_tsx = (
        admin_root / "src" / "portals" / "customer" / "CustomerOrderDetailModal.tsx"
    ).read_text(encoding="utf-8")

    # Runner 4-digit customer delivery OTP field & pickup/complete buttons
    assert 'id="cust-delivery-otp"' in runner_tsx
    assert 'min-h-[52px]' in runner_tsx
    assert 'id="btn-complete-delivery"' in runner_tsx
    assert 'id="btn-confirm-pickup"' in runner_tsx
    assert 'min-h-[48px]' in runner_tsx

    # Vendor handover OTP input & mark-packed action
    assert 'id="handover-otp-input"' in vendor_tsx
    assert "handleOrderAction(ord.id, 'PACK')" in vendor_tsx
    assert 'min-h-[48px]' in vendor_tsx

    # Customer 2-minute cancel order button
    assert 'id="cancel-order-btn"' in customer_order_tsx
    assert 'min-h-[48px]' in customer_order_tsx


def test_collect_cash_badge_and_address_text_wrapping():
    """Verify cash badge and addresses wrap properly without horizontal clipping."""
    admin_root = _portal_root()
    runner_tsx = (admin_root / "src" / "portals" / "runner" / "RunnerApp.tsx").read_text(encoding="utf-8")
    checkout_tsx = (
        admin_root / "src" / "portals" / "customer" / "CustomerCheckoutModal.tsx"
    ).read_text(encoding="utf-8")

    assert 'id="order-payment-badge"' in runner_tsx
    assert 'break-words' in runner_tsx
    assert 'whitespace-normal' in runner_tsx
    assert 'id="order-customer-address"' in runner_tsx

    assert 'id="checkout-active-addr-title"' in checkout_tsx
    assert 'break-words' in checkout_tsx
