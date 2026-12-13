"""Admin access-log listing with filters."""

from typing import Literal

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import AccessLog
from security.authorization import require_admin
from services import clock

router = APIRouter(
    prefix="/api/admin", tags=["admin-logs"], dependencies=[Depends(require_admin)]
)


def _log_dict(row: AccessLog) -> dict:
    ts = clock.normalize(row.timestamp)
    return {
        "id": row.id,
        "timestamp": ts.isoformat() if ts else None,
        "user_id": row.user_id,
        "device_id": row.device_id,
        "session_id": row.session_id,
        "card_uid": row.card_uid,
        "face_result": row.face_result,
        "rfid_result": row.rfid_result,
        "result": row.result,
        "reason": row.reason,
        "source_ip": row.source_ip,
    }


@router.get("/logs")
def list_logs(
    user_id: str | None = None,
    device_id: str | None = None,
    result: Literal["GRANTED", "DENIED", "SECURITY_EVENT", "FACE_VERIFIED"] | None = None,
    reason: str | None = None,
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    db: Session = Depends(get_db),
) -> dict:
    query = db.query(AccessLog)
    if user_id is not None:
        query = query.filter(AccessLog.user_id == user_id)
    if device_id is not None:
        query = query.filter(AccessLog.device_id == device_id)
    if result is not None:
        query = query.filter(AccessLog.result == result)
    if reason is not None:
        query = query.filter(AccessLog.reason == reason)
    total = query.count()
    rows = (
        query.order_by(AccessLog.timestamp.desc(), AccessLog.id.desc())
        .offset(offset)
        .limit(limit)
        .all()
    )
    return {
        "items": [_log_dict(r) for r in rows],
        "total": total,
        "limit": limit,
        "offset": offset,
    }
