from types import SimpleNamespace
import pytest
from httpx import AsyncClient, ASGITransport
from app.core.config import Settings, clean_and_normalize_database_url
from app.main import app, validate_production_configuration

def test_supabase_direct_to_pooler_normalization():
    # Direct IPv6 Supabase host must be rewritten to AWS IPv4 pooler
    direct_url = "postgresql://postgres:mysecretpassword@db.vxewgvrjhjpntfvsmuez.supabase.co:5432/postgres"
    async_url = clean_and_normalize_database_url(direct_url, is_async=True)
    sync_url = clean_and_normalize_database_url(direct_url, is_async=False)
    
    assert "aws-0-ap-south-1.pooler.supabase.com" in async_url
    assert "postgres.vxewgvrjhjpntfvsmuez:mysecretpassword" in async_url
    assert async_url.startswith("postgresql+asyncpg://")
    assert sync_url.startswith("postgresql://")

def test_password_special_characters_encoded():
    # Passwords with special characters like # and @ must be properly percent-encoded
    raw_url = "postgresql://postgres:P@ss#word!99@db.vxewgvrjhjpntfvsmuez.supabase.co:5432/postgres"
    async_url = clean_and_normalize_database_url(raw_url, is_async=True)
    
    assert "P%40ss%23word%2199" in async_url
    assert "aws-0-ap-south-1.pooler.supabase.com:5432" in async_url

def test_pooler_url_preserves_custom_port_and_user_ref():
    # Pooler on port 6543
    pooler_url = "postgresql://postgres:Secret123@aws-0-ap-south-1.pooler.supabase.com:6543/postgres"
    async_url = clean_and_normalize_database_url(pooler_url, is_async=True)
    
    assert "postgres.vxewgvrjhjpntfvsmuez:Secret123" in async_url
    assert ":6543" in async_url

def test_sqlite_urls_unaltered():
    sqlite_url = "sqlite:///./gaonbazaar.db"
    async_url = clean_and_normalize_database_url(sqlite_url, is_async=True)
    sync_url = clean_and_normalize_database_url(sqlite_url, is_async=False)
    
    assert async_url == "sqlite+aiosqlite:///./gaonbazaar.db"
    assert sync_url == "sqlite:///./gaonbazaar.db"

@pytest.mark.asyncio
async def test_health_endpoints():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        # Both GET and HEAD must succeed with 200 on /health and / (for UptimeRobot free tier monitoring)
        for path in ("/health", "/"):
            res_get = await client.get(path)
            assert res_get.status_code == 200
            res_head = await client.head(path)
            assert res_head.status_code == 200
            assert res_head.content == b""

        res = await client.get("/health")
        assert res.status_code == 200
        data = res.json()
        assert data["status"] == "healthy"
        assert "service" in data
        assert "database" in data

        # /health/db must return connection info
        res_db = await client.get("/health/db")
        assert res_db.status_code == 200
        db_data = res_db.json()
        assert db_data["status"] in ["connected", "disconnected"]


def test_production_configuration_requires_postgresql():
    valid_pg = SimpleNamespace(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key",
        ADMIN_API_KEY="prod-admin-key",
        TESTING=False,
        DATABASE_URL="postgresql://postgres:Secret@db.vxewgvrjhjpntfvsmuez.supabase.co:5432/postgres",
        ASYNC_DATABASE_URL="postgresql+asyncpg://postgres.vxewgvrjhjpntfvsmuez:Secret@aws-0-ap-south-1.pooler.supabase.com:5432/postgres",
        RESOLVED_SYNC_DATABASE_URL="postgresql://postgres.vxewgvrjhjpntfvsmuez:Secret@aws-0-ap-south-1.pooler.supabase.com:5432/postgres",
    )
    validate_production_configuration(valid_pg)

    sqlite_fallback = SimpleNamespace(**{
        **valid_pg.__dict__,
        "DATABASE_URL": "sqlite+aiosqlite:///./gaonbazaar.db",
        "ASYNC_DATABASE_URL": "sqlite+aiosqlite:///./gaonbazaar.db",
        "RESOLVED_SYNC_DATABASE_URL": "sqlite:///./gaonbazaar.db",
    })
    with pytest.raises(RuntimeError, match="PostgreSQL"):
        validate_production_configuration(sqlite_fallback)

    empty_db = SimpleNamespace(**{**valid_pg.__dict__, "DATABASE_URL": ""})
    with pytest.raises(RuntimeError, match="PostgreSQL"):
        validate_production_configuration(empty_db)

    dev_sqlite = SimpleNamespace(**{**sqlite_fallback.__dict__, "ENVIRONMENT": "development"})
    validate_production_configuration(dev_sqlite)


def test_settings_derives_sync_url_from_postgres_database_url_without_sqlite_fallback(monkeypatch):
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.delenv("SYNC_DATABASE_URL", raising=False)
    prod_settings = Settings(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key-secure-32bytes",
        ADMIN_API_KEY="prod-admin-api-key-secure-32bytes",
        TESTING=False,
        DATABASE_URL="postgresql://postgres.rxomrimztenhwqbpirho:P%40ss#1@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
    )
    assert prod_settings.SYNC_DATABASE_URL is None
    assert prod_settings.ASYNC_DATABASE_URL == (
        "postgresql+asyncpg://postgres.rxomrimztenhwqbpirho:P%40ss%231@aws-0-ap-south-1.pooler.supabase.com:6543/postgres"
    )
    assert prod_settings.RESOLVED_SYNC_DATABASE_URL == (
        "postgresql://postgres.rxomrimztenhwqbpirho:P%40ss%231@aws-0-ap-south-1.pooler.supabase.com:6543/postgres"
    )
    validate_production_configuration(prod_settings)

    # Legacy default SYNC_DATABASE_URL placeholder must not override valid PostgreSQL DATABASE_URL
    prod_with_legacy_placeholder = Settings(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key-secure-32bytes",
        ADMIN_API_KEY="prod-admin-api-key-secure-32bytes",
        TESTING=False,
        DATABASE_URL="postgresql://postgres.rxomrimztenhwqbpirho:Secret123@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
        SYNC_DATABASE_URL="sqlite:///./gaonbazaar.db",
    )
    assert prod_with_legacy_placeholder.RESOLVED_SYNC_DATABASE_URL.startswith(
        "postgresql://postgres.rxomrimztenhwqbpirho:"
    )
    validate_production_configuration(prod_with_legacy_placeholder)

    # Explicit production SYNC_DATABASE_URL (e.g. session pooler port 5432) is preserved
    prod_with_explicit_sync = Settings(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key-secure-32bytes",
        ADMIN_API_KEY="prod-admin-api-key-secure-32bytes",
        TESTING=False,
        DATABASE_URL="postgresql://postgres.rxomrimztenhwqbpirho:Secret123@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
        SYNC_DATABASE_URL="postgresql://postgres.rxomrimztenhwqbpirho:Secret123@aws-0-ap-south-1.pooler.supabase.com:5432/postgres",
    )
    assert prod_with_explicit_sync.RESOLVED_SYNC_DATABASE_URL.endswith(":5432/postgres")
    validate_production_configuration(prod_with_explicit_sync)

    # Custom explicit non-default SQLite SYNC_DATABASE_URL in production must still fail closed
    prod_with_explicit_bad_sync = Settings(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key-secure-32bytes",
        ADMIN_API_KEY="prod-admin-api-key-secure-32bytes",
        TESTING=False,
        DATABASE_URL="postgresql://postgres.rxomrimztenhwqbpirho:Secret123@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
        SYNC_DATABASE_URL="sqlite:///./forbidden_override.db",
    )
    with pytest.raises(RuntimeError, match="PostgreSQL"):
        validate_production_configuration(prod_with_explicit_bad_sync)

    # Local dev defaults still use SQLite cleanly when ENVIRONMENT != production
    local_defaults = Settings(ENVIRONMENT="development")
    assert local_defaults.ASYNC_DATABASE_URL == "sqlite+aiosqlite:///./gaonbazaar.db"
    assert local_defaults.RESOLVED_SYNC_DATABASE_URL == "sqlite:///./gaonbazaar.db"
    validate_production_configuration(local_defaults)

    # Production without DATABASE_URL still fails closed on SQLite default
    prod_default_sqlite = Settings(
        ENVIRONMENT="production",
        SECRET_KEY="prod-jwt-secret-key-secure-32bytes",
        ADMIN_API_KEY="prod-admin-api-key-secure-32bytes",
        TESTING=False,
    )
    with pytest.raises(RuntimeError, match="PostgreSQL"):
        validate_production_configuration(prod_default_sqlite)
