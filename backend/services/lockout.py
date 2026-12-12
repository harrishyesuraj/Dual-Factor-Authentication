"""Per-device lockout after too many counted RFID failures.

Counted failure reasons are UNKNOWN_CARD, CARD_DISABLED and
CARD_USER_MISMATCH (NO_SESSION / SESSION_EXPIRED do not count).
A device with >= MAX_FAILED_ATTEMPTS counted failures within
LOCKOUT_WINDOW_SECONDS since its last GRANTED access-log row is
locked until LOCKOUT_SECONDS after its most recent counted failure.
A GRANTED row resets the count (failures at or before that log row,
by insertion id, are ignored -- this also works when tests freeze
the clock so several rows share one timestamp).
"""

from datetime import timedelta

from sqlalchemy.orm import Session

from config import settings
from database.models import AccessLog
from services import clock

COUNTED_REASONS = {"UNKNOWN_CARD", "CARD_DISABLED", "CARD_USER_MISMATCH"}


def is_locked_out(db: Session, device_id: str, now_dt=None) -> bool:
    now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()

    last_grant_id = (
        db.query(AccessLog.id)
        .filter(AccessLog.device_id == device_id, AccessLog.result == "GRANTED")
        .order_by(AccessLog.id.desc())
        .first()
    )
    since_id = last_grant_id[0] if last_grant_id else 0

    window_start = now_dt - timedelta(seconds=settings.lockout_window_seconds)
    counted_rows = (
        db.query(AccessLog)
        .filter(
            AccessLog.device_id == device_id,
            AccessLog.id > since_id,
            AccessLog.reason.in_(COUNTED_REASONS),
        )
        .all()
    )
    recent_timestamps = [
        clock.normalize(row.timestamp)
        for row in counted_rows
        if clock.normalize(row.timestamp) is not None
        and clock.normalize(row.timestamp) >= window_start
    ]
    if len(recent_timestamps) < settings.max_failed_attempts:
        return False

    most_recent = max(recent_timestamps)
    locked_until = most_recent + timedelta(seconds=settings.lockout_seconds)
    return now_dt < locked_until
