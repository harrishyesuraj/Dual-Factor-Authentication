"""Auth attempt (session) lifecycle.

mark_face_verified() is the ONLY function that moves an attempt from
PENDING_FACE to FACE_VERIFIED. consume_for_grant() is the ONLY code
path that can produce GRANTED (see its docstring).
"""

from __future__ import annotations

import secrets
from datetime import timedelta

from sqlalchemy import update
from sqlalchemy.orm import Session

from config import settings
from database.models import (
    ATTEMPT_CANCELLED,
    ATTEMPT_DENIED,
    ATTEMPT_EXPIRED,
    ATTEMPT_FACE_VERIFIED,
    ATTEMPT_GRANTED,
    ATTEMPT_PENDING_FACE,
    OPEN_ATTEMPT_STATUSES,
    AuthAttempt,
)
from services import clock


def new_session_id() -> str:
    return "AUTH_" + secrets.token_hex(8).upper()


def _now(value=None):
    return clock.normalize(value) if value is not None else clock.now()


def is_expired(attempt: AuthAttempt, now_dt) -> bool:
    expires_at = clock.normalize(attempt.expires_at)
    return expires_at is not None and expires_at <= now_dt


def expire_attempt_if_stale(db: Session, attempt: AuthAttempt, now_dt) -> bool:
    if attempt.status in OPEN_ATTEMPT_STATUSES and is_expired(attempt, now_dt):
        attempt.status = ATTEMPT_EXPIRED
        attempt.completed_at = now_dt
        db.flush()
        return True
    return False


def expire_stale_attempts(db: Session, device_id: str | None = None, now_dt=None) -> int:
    now_dt = _now(now_dt)
    query = db.query(AuthAttempt).filter(AuthAttempt.status.in_(OPEN_ATTEMPT_STATUSES))
    if device_id is not None:
        query = query.filter(AuthAttempt.device_id == device_id)
    count = 0
    for attempt in query.all():
        if expire_attempt_if_stale(db, attempt, now_dt):
            count += 1
    return count


def cancel_open_attempts_for_device(
    db: Session, device_id: str, now_dt=None, exclude_session_id: str | None = None
) -> int:
    now_dt = _now(now_dt)
    query = db.query(AuthAttempt).filter(
        AuthAttempt.device_id == device_id,
        AuthAttempt.status.in_(OPEN_ATTEMPT_STATUSES),
    )
    if exclude_session_id is not None:
        query = query.filter(AuthAttempt.session_id != exclude_session_id)
    cancelled = 0
    for attempt in query.all():
        if is_expired(attempt, now_dt):
            attempt.status = ATTEMPT_EXPIRED
        else:
            attempt.status = ATTEMPT_CANCELLED
            cancelled += 1
        attempt.completed_at = now_dt
        db.flush()
    return cancelled


def create_face_pending_attempt(
    db: Session, user_id: str, device_id: str, now_dt=None
) -> AuthAttempt:
    now_dt = _now(now_dt)
    cancel_open_attempts_for_device(db, device_id, now_dt)
    attempt = AuthAttempt(
        session_id=new_session_id(),
        user_id=user_id,
        device_id=device_id,
        status=ATTEMPT_PENDING_FACE,
        created_at=now_dt,
        face_verified_at=None,
        expires_at=now_dt + timedelta(seconds=settings.face_pending_ttl_seconds),
        completed_at=None,
        failure_reason=None,
    )
    db.add(attempt)
    db.flush()
    return attempt


def get_attempt(db: Session, session_id: str) -> AuthAttempt | None:
    return db.get(AuthAttempt, session_id)


def mark_face_verified(
    db: Session, session_id: str, user_id: str, now_dt=None
) -> AuthAttempt | None:
    """Move PENDING_FACE -> FACE_VERIFIED. This is the ONLY function that
    may do so. Sets expires_at = now + SESSION_TTL_SECONDS.

    Returns the attempt on success, None if the attempt does not exist,
    belongs to another user, is not pending, or has already expired.
    """
    now_dt = _now(now_dt)
    attempt = db.get(AuthAttempt, session_id)
    if attempt is None or attempt.user_id != user_id:
        return None
    if attempt.status != ATTEMPT_PENDING_FACE:
        return None
    if is_expired(attempt, now_dt):
        attempt.status = ATTEMPT_EXPIRED
        attempt.completed_at = now_dt
        db.flush()
        return None
    attempt.status = ATTEMPT_FACE_VERIFIED
    attempt.face_verified_at = now_dt
    attempt.expires_at = now_dt + timedelta(seconds=settings.session_ttl_seconds)
    db.flush()
    return attempt


def mark_face_failed(
    db: Session, session_id: str, reason: str, now_dt=None
) -> AuthAttempt | None:
    """Mark a PENDING_FACE attempt DENIED because face verification failed."""
    now_dt = _now(now_dt)
    attempt = db.get(AuthAttempt, session_id)
    if attempt is None or attempt.status != ATTEMPT_PENDING_FACE:
        return None
    attempt.status = ATTEMPT_DENIED
    attempt.failure_reason = reason
    attempt.completed_at = now_dt
    db.flush()
    return attempt


def mark_attempt_denied(
    db: Session, session_id: str, reason: str, now_dt=None
) -> AuthAttempt | None:
    """Kill an open attempt (e.g. CARD_USER_MISMATCH): DENIED + reason."""
    now_dt = _now(now_dt)
    attempt = db.get(AuthAttempt, session_id)
    if attempt is None or attempt.status not in OPEN_ATTEMPT_STATUSES:
        return None
    attempt.status = ATTEMPT_DENIED
    attempt.failure_reason = reason
    attempt.completed_at = now_dt
    db.flush()
    return attempt


def cancel_attempt(db: Session, session_id: str, now_dt=None) -> AuthAttempt | None:
    now_dt = _now(now_dt)
    attempt = db.get(AuthAttempt, session_id)
    if attempt is None:
        return None
    expire_attempt_if_stale(db, attempt, now_dt)
    if attempt.status in OPEN_ATTEMPT_STATUSES:
        attempt.status = ATTEMPT_CANCELLED
        attempt.completed_at = now_dt
        db.flush()
    return attempt


def most_recent_attempt(db: Session, device_id: str) -> AuthAttempt | None:
    return (
        db.query(AuthAttempt)
        .filter(AuthAttempt.device_id == device_id)
        .order_by(AuthAttempt.created_at.desc(), AuthAttempt.session_id.desc())
        .first()
    )


def current_face_verified_attempt(
    db: Session, device_id: str, now_dt=None
) -> AuthAttempt | None:
    """Latest unexpired FACE_VERIFIED attempt for a device, if any.

    Stale FACE_VERIFIED attempts are lazily marked EXPIRED (flushed;
    the caller owns the transaction/commit).
    """
    now_dt = _now(now_dt)
    attempts = (
        db.query(AuthAttempt)
        .filter(
            AuthAttempt.device_id == device_id,
            AuthAttempt.status == ATTEMPT_FACE_VERIFIED,
        )
        .order_by(AuthAttempt.created_at.desc(), AuthAttempt.session_id.desc())
        .all()
    )
    for attempt in attempts:
        if is_expired(attempt, now_dt):
            attempt.status = ATTEMPT_EXPIRED
            attempt.completed_at = now_dt
            db.flush()
            continue
        return attempt
    return None


def consume_for_grant(db: Session, session_id: str, now_dt=None) -> bool:
    """Atomically consume a FACE_VERIFIED attempt into GRANTED.

    This is the ONLY code path that can produce GRANTED: a single
    conditional UPDATE that flips FACE_VERIFIED -> GRANTED only while
    the attempt is still face-verified and unexpired. Exactly one
    caller can win (rowcount == 1); concurrent/duplicate callers see
    rowcount == 0 and must be DENIED. Returns True iff this call
    consumed the attempt.
    """
    now_dt = _now(now_dt)
    naive_now = clock.to_naive_utc(now_dt)
    stmt = (
        update(AuthAttempt)
        .where(AuthAttempt.session_id == session_id)
        .where(AuthAttempt.status == ATTEMPT_FACE_VERIFIED)
        .where(AuthAttempt.expires_at > naive_now)
        .where(AuthAttempt.face_verified_at.is_not(None))
        .values(status=ATTEMPT_GRANTED, completed_at=naive_now)
    )
    result = db.execute(stmt)
    db.commit()
    return result.rowcount == 1


def attempt_results(attempt: AuthAttempt, now_dt=None) -> tuple[str, str, int, str]:
    """Derive (face_result, rfid_result, seconds_left, reason) for status."""
    now_dt = _now(now_dt)
    if attempt.face_verified_at is not None:
        face_result = "PASSED"
    elif attempt.status == ATTEMPT_DENIED:
        face_result = "FAILED"
    else:
        face_result = "NOT_ATTEMPTED"

    if attempt.status == ATTEMPT_GRANTED:
        rfid_result = "PASSED"
    elif attempt.status == ATTEMPT_DENIED and attempt.face_verified_at is not None:
        rfid_result = "FAILED"
    else:
        rfid_result = "NOT_ATTEMPTED"

    if attempt.status in OPEN_ATTEMPT_STATUSES:
        delta = clock.normalize(attempt.expires_at) - now_dt
        seconds_left = max(0, int(delta.total_seconds()))
    else:
        seconds_left = 0

    return face_result, rfid_result, seconds_left, attempt.failure_reason or ""
