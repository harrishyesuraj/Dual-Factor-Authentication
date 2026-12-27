"""Admin card-capture (scan-to-add) endpoints."""

from __future__ import annotations

from collections import deque

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import AccessLog, Device, STATUS_ACTIVE
from security.authorization import require_admin
from services import clock, device_manager
from services.card_capture import Capture, capture_store

router = APIRouter(
    prefix="/api/admin",
    tags=["admin-card-capture"],
    dependencies=[Depends(require_admin)],
)

_RATE_MAX = 10
_RATE_WINDOW_SECONDS = 60
_RATE_TRACKED_ADMINS = 1000
_rate_events: dict[str, deque[float]] = {}
_rate_keys: list[str] = []


def _rate_limit(admin_user_id: str, now_dt) -> None:
    now_ts = now_dt.timestamp()
    bucket = _rate_events.setdefault(admin_user_id, deque())
    cutoff = now_ts - _RATE_WINDOW_SECONDS
    while bucket and bucket[0] <= cutoff:
        bucket.popleft()
    if len(bucket) >= _RATE_MAX:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many card capture requests",
        )
    bucket.append(now_ts)
    while len(_rate_keys) > _RATE_TRACKED_ADMINS:
        _rate_keys.pop(0)


def _ensure_rate_key_tracked(admin_user_id: str) -> None:
    if admin_user_id not in _rate_keys:
        _rate_keys.append(admin_user_id)
        while len(_rate_keys) > _RATE_TRACKED_ADMINS:
            old = _rate_keys.pop(0)
            _rate_events.pop(old, None)


def reset_card_capture_rate_limit() -> None:
    _rate_events.clear()
    _rate_keys.clear()


def _is_online(device: Device, now_dt) -> bool:
    return device_manager.is_online(device, now_dt)


def _write_security_log(
    db: Session,
    *,
    device_id: str,
    reason: str,
    source_ip: str | None,
    card_uid: str | None = None,
) -> None:
    db.add(
        AccessLog(
            timestamp=clock.now(),
            user_id=None,
            device_id=device_id,
            session_id=None,
            card_uid=card_uid,
            face_result="NOT_ATTEMPTED",
            rfid_result="NOT_ATTEMPTED",
            result="SECURITY_EVENT",
            reason=reason,
            source_ip=source_ip,
        )
    )
    db.commit()


def _public_capture(capture: Capture, now_dt) -> dict:
    seconds_left = max(
        0, int((capture.expires_at - now_dt).total_seconds())
    )
    result = {
        "status": capture.status,
        "seconds_left": seconds_left,
        "already_registered": capture.already_registered,
    }
    if capture.status == "CAPTURED":
        result["card_uid"] = capture.card_uid
    return result


@router.post(
    "/devices/{device_id}/card-capture", status_code=status.HTTP_201_CREATED
)
def start_capture(
    device_id: str,
    request: Request,
    db: Session = Depends(get_db),
    current_user=Depends(require_admin),
) -> dict:
    now_dt = clock.now()
    device = db.get(Device, device_id)
    if device is None:
        raise HTTPException(status_code=404, detail="Device not found")
    if device.status != STATUS_ACTIVE:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="DEVICE_DISABLED"
        )
    if not _is_online(device, now_dt):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="DEVICE_OFFLINE"
        )
    _ensure_rate_key_tracked(current_user.user_id)
    _rate_limit(current_user.user_id, now_dt)

    capture = capture_store.start(device_id, current_user.user_id, now_dt)
    try:
        _write_security_log(
            db,
            device_id=device_id,
            reason="CARD_CAPTURE_STARTED",
            source_ip=request.client.host if request.client else None,
        )
    except Exception:
        db.rollback()

    return {
        "capture_id": capture.capture_id,
        "status": capture.status,
        "expires_at": clock.normalize(capture.expires_at).isoformat(),
        "seconds_left": max(
            0, int((capture.expires_at - now_dt).total_seconds())
        ),
    }


@router.get("/card-capture/{capture_id}")
def get_capture(
    capture_id: str,
    db: Session = Depends(get_db),
    current_user=Depends(require_admin),
) -> dict:
    now_dt = clock.now()
    capture = capture_store.get(capture_id, now_dt)
    if capture is None or capture.admin_user_id != current_user.user_id:
        raise HTTPException(status_code=404, detail="Capture not found")
    return _public_capture(capture, now_dt)


@router.post("/card-capture/{capture_id}/cancel")
def cancel_capture(
    capture_id: str,
    db: Session = Depends(get_db),
    current_user=Depends(require_admin),
) -> dict:
    now_dt = clock.now()
    capture = capture_store.cancel(capture_id, now_dt)
    if capture is None or capture.admin_user_id != current_user.user_id:
        raise HTTPException(status_code=404, detail="Capture not found")
    return _public_capture(capture, now_dt)