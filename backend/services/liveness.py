"""In-memory liveness challenge store.

One active challenge per session, single-use, short-lived. The
direction (TURN_LEFT / TURN_RIGHT) is chosen with ``secrets``. This is
a weak presentation-attack deterrent only -- it is not antispoofing
certification. State is intentionally not persisted (restart clears
outstanding challenges).
"""

from __future__ import annotations

import secrets
import threading
from dataclasses import dataclass
from datetime import timedelta

from config import settings
from services import clock

DIRECTIONS = ("TURN_LEFT", "TURN_RIGHT")


@dataclass(frozen=True)
class Challenge:
    session_id: str
    direction: str
    expires_at: object  # aware UTC datetime


class ChallengeStore:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._challenges: dict[str, Challenge] = {}

    def issue(self, session_id: str, now_dt=None) -> Challenge:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        challenge = Challenge(
            session_id=session_id,
            direction=secrets.choice(DIRECTIONS),
            expires_at=now_dt + timedelta(seconds=settings.face_challenge_ttl_seconds),
        )
        with self._lock:
            self._challenges[session_id] = challenge
        return challenge

    def peek(self, session_id: str, now_dt=None) -> Challenge | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            challenge = self._challenges.get(session_id)
            if challenge is None:
                return None
            if clock.normalize(challenge.expires_at) <= now_dt:
                return None
            return challenge

    def consume(self, session_id: str, now_dt=None) -> Challenge | None:
        """Pop the challenge (single-use). Returns it only if unexpired;
        an expired challenge is also removed and reported as None via
        ``consume_expired`` semantics -- callers that need to distinguish
        should peek() first."""
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            challenge = self._challenges.pop(session_id, None)
        if challenge is None or clock.normalize(challenge.expires_at) <= now_dt:
            return None
        return challenge

    def pop_any(self, session_id: str) -> Challenge | None:
        with self._lock:
            return self._challenges.pop(session_id, None)

    def clear(self) -> None:
        with self._lock:
            self._challenges.clear()

    def reset(self) -> None:
        self.clear()


challenge_store = ChallengeStore()


def reset_challenges() -> None:
    challenge_store.clear()
