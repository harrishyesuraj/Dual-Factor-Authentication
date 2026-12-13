"""Operator/app session API (prefix /api/auth).

Creating a session moves it to PENDING_FACE. Face verification lives
in routes/face.py and is the only path that moves a session to
FACE_VERIFIED, via session_manager.mark_face_verified().
"""

from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import STATUS_ACTIVE, Device, User
from schemas import StartAuthRequest
from services import clock, device_manager, session_manager

router = APIRouter(prefix="/api/auth", tags=["auth"])

_RATE_LIMIT_PER_MINUTE = 10
_MAX_RATE_LIMIT_KEYS = 1000
_start_timestamps: dict[str, list] = {}


def reset_start_rate_limits() -> None:
    _start_timestamps.clear()


def _prune_start_rate_limits(now_dt) -> None:
    """Expire old entries and cap the number of tracked IPs so the
    in-memory map cannot grow without limit."""
    cutoff = now_dt - timedelta(seconds=60)
    for key in list(_start_timestamps):
        stamps = [t for t in _start_timestamps[key] if t > cutoff]
        if stamps:
            _start_timestamps[key] = stamps
        else:
            del _start_timestamps[key]
    while len(_start_timestamps) > _MAX_RATE_LIMIT_KEYS:
        oldest_key = min(
            _start_timestamps, key=lambda k: max(_start_timestamps[k])
        )
        del _start_timestamps[oldest_key]


def _rate_limit_allows(source_ip: str | None, now_dt) -> bool:
    _prune_start_rate_limits(now_dt)
    key = source_ip or "unknown"
    cutoff = now_dt - timedelta(seconds=60)
    stamps = [t for t in _start_timestamps.get(key, []) if t > cutoff]
    if len(stamps) >= _RATE_LIMIT_PER_MINUTE:
        _start_timestamps[key] = stamps
        return False
    stamps.append(now_dt)
    _start_timestamps[key] = stamps
    # Prune again after inserting so the cap holds exactly.
    _prune_start_rate_limits(now_dt)
    return True


def _iso(value) -> str | None:
    normalized = clock.normalize(value)
    return normalized.isoformat() if normalized is not None else None


@router.post("/start")
def start_auth(
    payload: StartAuthRequest,
    request: Request,
    db: Session = Depends(get_db),
) -> dict:
    source_ip = request.client.host if request.client else None
    now_dt = clock.now()
    if not _rate_limit_allows(source_ip, now_dt):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many requests",
        )

    user = (
        db.query(User).filter(User.employee_id == payload.employee_id).first()
    )
    device = db.get(Device, payload.device_id)
    if (
        user is None
        or user.status != STATUS_ACTIVE
        or device is None
        or device.status != STATUS_ACTIVE
        or not device_manager.is_online(device, now_dt)
    ):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="DEVICE_OFFLINE"
        )

    attempt = session_manager.create_face_pending_attempt(
        db, user.user_id, device.device_id, now_dt
    )
    db.commit()
    return {
        "session_id": attempt.session_id,
        "status": attempt.status,
        "expires_at": _iso(attempt.expires_at),
    }


@router.get("/{session_id}/status")
def auth_status(
    session_id: str, db: Session = Depends(get_db)
) -> dict:
    attempt = session_manager.get_attempt(db, session_id)
    if attempt is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        )
    now_dt = clock.now()
    session_manager.expire_attempt_if_stale(db, attempt, now_dt)
    db.commit()
    face_result, rfid_result, seconds_left, reason = session_manager.attempt_results(
        attempt, now_dt
    )
    return {
        "session_id": attempt.session_id,
        "user_id": attempt.user_id,
        "device_id": attempt.device_id,
        "status": attempt.status,
        "face_result": face_result,
        "rfid_result": rfid_result,
        "seconds_left": seconds_left,
        "reason": reason,
        "expires_at": _iso(attempt.expires_at),
    }


@router.post("/{session_id}/cancel")
def cancel_auth(
    session_id: str, db: Session = Depends(get_db)
) -> dict:
    attempt = session_manager.cancel_attempt(db, session_id, clock.now())
    if attempt is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        )
    db.commit()
    return {"session_id": attempt.session_id, "status": attempt.status}
