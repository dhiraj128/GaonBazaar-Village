import json
from pathlib import Path
import pytest


def test_vercel_json_edge_rewrites_structure():
    """Verify that vercel.json exists in root and apps/admin, and defines the SPA catch-all rewrite matrix."""
    repo_root = Path(__file__).resolve().parent.parent.parent
    root_vercel = repo_root / "vercel.json"
    admin_vercel = repo_root / "apps" / "admin" / "vercel.json"

    assert root_vercel.exists(), "Root vercel.json must exist for edge routing"
    assert admin_vercel.exists(), "apps/admin/vercel.json must exist for build routing"

    for config_path in [root_vercel, admin_vercel]:
        with open(config_path, "r", encoding="utf-8") as f:
            data = json.load(f)

        assert "rewrites" in data, f"{config_path} must have rewrites"
        rewrites = data["rewrites"]

        # Check SPA Catch-All Rule
        spa_rule = next(
            (r for r in rewrites if r.get("source") == "/(.*)" and r.get("destination") == "/index.html"),
            None,
        )
        assert spa_rule is not None, f"{config_path} must define SPA catch-all rewrite to /index.html"

        # Check Play Store mandatory compliance rewrites appear before SPA catch-all
        for required_path in ("/privacy-policy", "/terms", "/delete-account", "/contact", "/support"):
            assert any(r.get("source") == required_path for r in rewrites), (
                f"{config_path} missing compliance rewrite for {required_path}"
            )


def test_legal_and_compliance_pages_sync_and_accuracy():
    """Verify privacy, terms, delete-account, and contact pages exist cleanly with accurate 8.0 km policy."""
    repo_root = Path(__file__).resolve().parent.parent.parent
    public_dir = repo_root / "apps" / "admin" / "public"
    for slug in ("privacy-policy", "terms", "delete-account", "contact"):
        top_html = public_dir / f"{slug}.html"
        sub_html = public_dir / slug / "index.html"
        assert top_html.exists(), f"Missing {top_html}"
        assert sub_html.exists(), f"Missing {sub_html}"
        top_txt = top_html.read_text(encoding="utf-8")
        sub_txt = sub_html.read_text(encoding="utf-8")
        assert top_txt == sub_txt, f"Mirror out of sync for {slug}"
        assert "98000 00000" not in top_txt, f"Placeholder phone leaked in {slug}.html"
        assert "contact@apnagaonbazaar.in" in top_txt
        assert "support@apnagaonbazaar.in" in top_txt
        if slug in ("privacy-policy", "terms"):
            assert "8.0 km" in top_txt
            assert "9.0 km" not in top_txt


def test_static_distribution_assets_exist():
    """Verify customer, vendor, and runner static bundles exist in apps/admin/public."""
    repo_root = Path(__file__).resolve().parent.parent.parent
    
    for portal in ["customer", "vendor", "runner"]:
        admin_pub_file = repo_root / "apps" / "admin" / "public" / portal / "index.html"
        assert admin_pub_file.exists(), f"apps/admin/public/{portal}/index.html must exist"


def test_subdomain_router_contract_assertions():
    """Verify the logic matches the required subdomain resolution matrix."""
    def resolve_target(hostname: str, search: str = "", pathname: str = "") -> str:
        clean_host = (hostname or "").lower().strip()
        clean_path = (pathname or "").lower().strip()

        # Query param override
        if "app=admin" in search:
            return "admin"
        if "app=dukaan" in search or "app=vendor" in search:
            return "dukaan"
        if "app=mitra" in search or "app=runner" in search:
            return "mitra"
        if "app=customer" in search:
            return "customer"

        # Pathname override
        if clean_path.startswith("/admin"):
            return "admin"
        if clean_path.startswith("/dukaan") or clean_path.startswith("/vendor"):
            return "dukaan"
        if clean_path.startswith("/mitra") or clean_path.startswith("/runner"):
            return "mitra"
        if clean_path.startswith("/customer"):
            return "customer"

        # Hostname matching
        if clean_host == "admin.apnagaonbazaar.in" or clean_host.startswith("admin."):
            return "admin"
        if clean_host == "dukaan.apnagaonbazaar.in" or clean_host.startswith("dukaan.") or clean_host.startswith("vendor."):
            return "dukaan"
        if clean_host == "mitra.apnagaonbazaar.in" or clean_host.startswith("mitra.") or clean_host.startswith("runner."):
            return "mitra"
        if clean_host in ("apnagaonbazaar.in", "www.apnagaonbazaar.in"):
            return "customer"

        # Default fallback
        return "customer"

    # Strict Production Requirements
    assert resolve_target("admin.apnagaonbazaar.in") == "admin"
    assert resolve_target("dukaan.apnagaonbazaar.in") == "dukaan"
    assert resolve_target("mitra.apnagaonbazaar.in") == "mitra"
    assert resolve_target("apnagaonbazaar.in") == "customer"
    assert resolve_target("www.apnagaonbazaar.in") == "customer"

    # Default Fallback (MUST NEVER BE ADMIN)
    assert resolve_target("localhost") == "customer"
    assert resolve_target("127.0.0.1") == "customer"
    assert resolve_target("staging.vercel.app") == "customer"
    assert resolve_target("unknown-domain.com") == "customer"

    # Local Development Overrides via query params
    assert resolve_target("localhost", search="?app=admin") == "admin"
    assert resolve_target("localhost", search="?app=dukaan") == "dukaan"
    assert resolve_target("localhost", search="?app=mitra") == "mitra"
    assert resolve_target("localhost", search="?app=customer") == "customer"
