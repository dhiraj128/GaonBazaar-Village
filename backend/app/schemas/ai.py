from pydantic import BaseModel, Field
from typing import Any, Dict, List, Literal, Optional

class AIQueryRequest(BaseModel):
    query: str
    store_id: Optional[str] = None
    language_code: Optional[str] = "auto" # hi, en, hinglish
    preferred_language: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    history: Optional[List[Dict[str, Any]]] = None
    cart_items: Optional[List[Dict[str, Any]]] = None

class MatchedProductInfo(BaseModel):
    id: str
    name_en: str
    name_hi: str
    unit: str
    price: float
    image_url: str
    category: Optional[str] = None
    subcategory: Optional[str] = None
    brand: Optional[str] = None
    store_id: Optional[str] = None
    store_name: Optional[str] = None
    in_stock: bool = True
    stock_quantity: int = 0

class AIQueryResponse(BaseModel):
    intent: str # ADD_TO_CART, SEARCH, SHOW_CART, REMOVE_FROM_CART, etc.
    query: str
    quantity: int = 1
    matched_product: Optional[MatchedProductInfo] = None
    reply: Optional[str] = None
    reply_hi: str
    reply_en: str
    confidence: float
    items: Optional[List[Dict[str, Any]]] = None
    action_payload: Optional[Dict[str, Any]] = None
    follow_up_suggestions: Optional[List[str]] = None
    candidate_products: Optional[List[MatchedProductInfo]] = None
    unavailable_items: Optional[List[str]] = None
    ai_provider: str = "deterministic"


class AIConversationRequest(BaseModel):
    turn_type: Literal["greeting", "user"] = "user"
    query: str = Field(default="", max_length=700)
    preferred_language: Literal["auto", "en", "hi", "hinglish", "bhojpuri"] = "auto"
    preferred_voice: Literal["female", "male"] = "female"
    input_mode: Literal["voice", "text"] = "voice"
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    history: List[Dict[str, Any]] = Field(default_factory=list)
    cart_items: Optional[List[Dict[str, Any]]] = None
    active_search: Optional[Dict[str, Any]] = None
    session_state: Optional[Dict[str, Any]] = None


class AIConversationResponse(BaseModel):
    action: Literal[
        "conversation",
        "catalog_search",
        "cart_add",
        "cart_update",
        "cart_remove",
        "cart_show",
        "cart_clear",
        "track_order",
        "find_stores",
        "monthly_ration",
        "recommend_products",
        "navigate_checkout",
        "open_cart",
        "limit_reached",
    ]
    reply: str = Field(default="", max_length=600)
    catalog_query: str = Field(default="", max_length=300)
    target_query: Optional[str] = Field(default=None, max_length=300)
    quantity: Optional[int] = Field(default=None, ge=1, le=99)
    pack_size: Optional[str] = Field(default=None, max_length=40)
    detected_language: Optional[Literal["en", "hi", "hinglish", "bhojpuri"]] = None
    ai_provider: Optional[str] = None
    llm_model: Optional[str] = None
    gemini_r1_ms: Optional[int] = None
    db_tool_ms: Optional[int] = None
    gemini_r2_ms: Optional[int] = None
    tool_names: Optional[List[str]] = None
    ui_events: Optional[List[Dict[str, Any]]] = None
    session_state: Optional[Dict[str, Any]] = None
    limit_reached: Optional[bool] = None
    limit_info: Optional[Dict[str, Any]] = None


class VoicePreferenceRequest(BaseModel):
    preferred_voice: Literal["female", "male"]
