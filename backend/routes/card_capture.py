"""Admin card-capture (scan-to-add) endpoints."""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import Device, STATUS_ACTIVE
from security.authorization import require_admin
from services import clock, device_manager
from services.card_capture import capture_store, Capture

router = APIRouter(
    prefix="/api/admin", tags=["admin-card-capture"],
    dependencies=[Depends(require_admin)],
)

_RATE: dict[str, list] = {}
_RATE_CAP = 10
_RATE_WINDOW = 60


def _rate_limit(admin_id: str, now_dt) -> None:
    import datetime
    entries = _RATE.setdefault(admin_id, [])
    cutoff = now_dt.timestamp() - _RATE_WINDOW
    entries[:] = [t for t in entries if t > cutoff]
    if len(entries) >= _RATE_CAP:
        raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail="Rate limit")
    entries.append(now_dt.timestamp())


def _is_online(device, now_dt) -> bool:
    return device_manager.is_online(device, now_dt)


def _capture_dict(c: Capture, now_dt) -> dict:
    seconds_left = max(0, int((c.expires_at - now_dt).total_seconds()))
    if c.status == "CAPTURED":
        return {
            "status": c.status,
            "seconds_left": seconds_left,
            "card_uid": c.card_uid,
            "already_registered": c.already_registered,
        }
    return {
        "status": c.status if c.status != "WAITING" or c.expires_at > now_dt else "EXPIRED",
        "seconds_left": seconds_left,
        "already_registered": c.already_registered,
    }


@router.post("/devices/{device_id}/card-capture", status_code=status.HTTP_201_CREATED)
def start_capture(device_id: str, db: Session = Depends(get_db), current_user=Depends(require_admin)):
    now_dt = clock.now()
    device = db.get(Device, device_id)
    if device is None:
        raise HTTPException(status_code=404, detail="Device not found")
    if device.status != STATUS_ACTIVE:
        raise HTTPException(status_code=409, detail="DEVICE_DISABLED")
    if not _is_online(device, now_dt):
        raise HTTPException(status_code=409, detail="DEVICE_OFFLINE")
    _rate_limit(current_user.user_id, now_dt)
    cap = capture_store.start(device_id, current_user.user_id, now_dt)
    # access log security event
    try:
        from database.models import AccessLog
        db.add(AccessLog(
            timestamp=clock.now(), user_id=None, device_id=device_id,
            session_id=None, card_uid=None, face_result="NOT_ATTEMPTED",
            rfid_result="NOT_ATTEMPTED", result="SECURITY_EVENT",
            reason="CARD_CAPTURE_STARTED", source_ip=None,
        ))
        db.commit()
    except Exception:
        db.rollback()
    seconds_left = max(0, int((cap.expires_at - now_dt).total_seconds()))
    return {
        "capture_id": cap.capture_id,
        "status": cap.status,
        "expires_at": clock.normalize(cap.expires_at).isoformat(),
        "seconds_left": seconds_left,
    }


@router.get("/card-capture/{capture_id}")
def get_capture(capture_id: str, db: Session = Depends(get_db), current_user=Depends(require_admin)):
    now_dt = clock.now()
    cap = capture_store.get(capture_id, now_dt)
    if cap is None or cap.admin_user_id != current_user.user_id:
        raise HTTPException(status_code=404, detail="Capture not found")
    seconds_left = max(0, int((cap.expires_at - now_dt).total_seconds()))
    if cap.status == "CAPTURED":
        return {
            "status": "CAPTURED",
            "seconds_left": seconds_left,
            "card_uid": cap.card_uid,
            "already_registered": cap.already_registered,
        }
    status_val = cap.status
    if status_val == "WAITING" and cap.expires_at <= now_dt:
        status_val = "EXPIRED"
    return {
        "status": status_val,
        "seconds_left": seconds_left,
        "already_registered": cap.already_registered,
    }


@router.post("/card-capture/{capture_id}/cancel")
def cancel_capture(capture_id: str, db: Session = Depends(get_db), current_user=Depends(require_admin)):
    now_dt = clock.now()
    cap = capture_store.cancel(capture_id, now_dt)
    if cap is None or cap.admin_user_id != current_user.user_id:
        raise HTTPException(status_code=404, detail="Capture not found")
    return {"status": cap.status}
