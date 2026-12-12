"""Injectable UTC clock.

All backend code must use now() instead of datetime.now() so tests can
freeze/advance time by calling set_override() (never sleep in tests).
"""

from __future__ import annotations

from datetime import datetime, timezone

_override: datetime | None = None


def now() -> datetime:
    """Current time as an aware UTC datetime (or the test override)."""
    if _override is not None:
        return _override
    return datetime.now(timezone.utc)


def set_override(value: datetime | None) -> None:
    global _override
    _override = normalize(value) if value is not None else None


def clear_override() -> None:
    global _override
    _override = None


def normalize(value: datetime | None) -> datetime | None:
    """Return value as aware UTC (SQLite returns naive datetimes)."""
    if value is None:
        return None
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


def to_naive_utc(value: datetime) -> datetime:
    """Naive UTC datetime, for bindings compared against SQLite columns."""
    return normalize(value).replace(tzinfo=None)
