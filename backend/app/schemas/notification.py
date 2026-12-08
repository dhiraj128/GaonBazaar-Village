from pydantic import BaseModel
from typing import Optional, Dict, Any

class NotificationResponse(BaseModel):
    id: str
    user_id: str
    title: str
    title_hi: Optional[str] = None
    body: str
    body_hi: Optional[str] = None
    type: str
    reference_type: Optional[str] = None
    reference_id: Optional[str] = None
    is_read: bool
    created_at: str
    timestamp: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = None

class MarkNotificationReadRequest(BaseModel):
    notification_id: str
