from datetime import date, datetime, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.future import select

from app.db.session import get_db
from app.models.base import AppConfig

router = APIRouter(tags=["App Config"])

DEFAULT_APP_CONFIG: Dict[str, Any] = {
    "launch_offer_active": True,
    "launch_offer_end_date": None,
    "platform_fee": 5.0,
    "max_free_delivery_km": 3.0,
    "first_order_free_min": 99.0,
    "free_delivery_2km_min": 199.0,
    "free_delivery_3km_min": 299.0,
    "banner_badge": "GRAND LAUNCH OFFER • LIMITED TIME",
    "banner_headline": "FREE Delivery on Your 1st Order (₹99+)",
    "banner_subtext": "Plus FREE delivery on ₹199+ (within 2 km) & ₹299+ (up to 3 km) from your nearby local shops.",
}


class AppConfigResponse(BaseModel):
    launch_offer_active: bool
    launch_offer_end_date: Optional[str] = None
    platform_fee: float
    max_free_delivery_km: float
    first_order_free_min: float
    free_delivery_2km_min: float
    free_delivery_3km_min: float
    banner_badge: str
    banner_headline: str
    banner_subtext: str


def is_launch_offer_effective(cfg: Dict[str, Any], *, now_utc: Optional[datetime] = None) -> bool:
    """Evaluates launch_offer_active plus optional ISO launch_offer_end_date (if null, relies solely on boolean)."""
    if not bool(cfg.get("launch_offer_active", False)):
        return False
    raw_end = cfg.get("launch_offer_end_date")
    if raw_end is None or str(raw_end).strip() == "":
        return True
    s = str(raw_end).strip()
    now_dt = now_utc or datetime.now(timezone.utc)
    try:
        if "T" in s or len(s) > 10:
            end_dt = datetime.fromisoformat(s.replace("Z", "+00:00"))
            if end_dt.tzinfo is None:
                end_dt = end_dt.replace(tzinfo=timezone.utc)
            return now_dt <= end_dt
        end_d = date.fromisoformat(s[:10])
        return now_dt.date() <= end_d
    except ValueError:
        return True


async def fetch_active_app_config(db: AsyncSession) -> Dict[str, Any]:
    """Reads row id=1 from app_config table with safe defaults matching the launch specification."""
    cfg = dict(DEFAULT_APP_CONFIG)
    try:
        row = (await db.execute(select(AppConfig).where(AppConfig.id == 1))).scalars().first()
        if row is not None:
            cfg = {
                "launch_offer_active": bool(row.launch_offer_active),
                "launch_offer_end_date": (str(row.launch_offer_end_date).strip() or None)
                if row.launch_offer_end_date is not None
                else None,
                "platform_fee": float(row.platform_fee if row.platform_fee is not None else 5.0),
                "max_free_delivery_km": float(
                    row.max_free_delivery_km if row.max_free_delivery_km is not None else 3.0
                ),
                "first_order_free_min": float(
                    row.first_order_free_min if row.first_order_free_min is not None else 99.0
                ),
                "free_delivery_2km_min": float(
                    row.free_delivery_2km_min if row.free_delivery_2km_min is not None else 199.0
                ),
                "free_delivery_3km_min": float(
                    row.free_delivery_3km_min if row.free_delivery_3km_min is not None else 299.0
                ),
                "banner_badge": str(row.banner_badge or DEFAULT_APP_CONFIG["banner_badge"]),
                "banner_headline": str(row.banner_headline or DEFAULT_APP_CONFIG["banner_headline"]),
                "banner_subtext": str(row.banner_subtext or DEFAULT_APP_CONFIG["banner_subtext"]),
            }
    except Exception:
        pass
    return cfg


@router.get("/app-config", response_model=AppConfigResponse)
async def get_app_config(db: AsyncSession = Depends(get_db)):
    cfg = await fetch_active_app_config(db)
    cfg["launch_offer_active"] = is_launch_offer_effective(cfg)
    return AppConfigResponse(**cfg)
