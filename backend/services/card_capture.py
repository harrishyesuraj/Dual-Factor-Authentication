"""In-memory card capture store for admin scan-to-add enrollment.

One WAITING capture per device; a new start cancels the old one. Entries
are pruned when finished or expired and older than 10 minutes. Expiry is
evaluated lazily using the injectable clock.
"""

from __future__ import annotations

import secrets
import threading
from dataclasses import dataclass
from datetime import timedelta

from config import settings
from services import clock

WAITING = "WAITING"
CAPTURED = "CAPTURED"
EXPIRED = "EXPIRED"
CANCELLED = "CANCELLED"
FINISHED = (CAPTURED, EXPIRED, CANCELLED)
RETENTION_SECONDS = 10 * 60


@dataclass
class Capture:
    capture_id: str
    device_id: str
    admin_user_id: str
    status: str
    created_at: object
    expires_at: object
    card_uid: str | None = None
    already_registered: bool = False


class CaptureStore:
    def __init__(self, max_size: int = 256) -> None:
        self._lock = threading.Lock()
        self._captures: dict[str, Capture] = {}
        self._max_size = max_size

    def __len__(self) -> int:
        with self._lock:
            return len(self._captures)

    def _prune_locked(self, now_dt) -> None:
        cutoff = now_dt - timedelta(seconds=RETENTION_SECONDS)
        expired_waiting: list[str] = []
        to_drop: list[str] = []
        for capture_id, capture in self._captures.items():
            created = clock.normalize(capture.created_at)
            finished = capture.status in FINISHED
            waiting_expired = (
                capture.status == WAITING
                and clock.normalize(capture.expires_at) is not None
                and clock.normalize(capture.expires_at) <= now_dt
            )
            if waiting_expired:
                capture.status = EXPIRED
                finished = True
            if finished and created is not None and created < cutoff:
                to_drop.append(capture_id)
        for capture_id in to_drop:
            self._captures.pop(capture_id, None)

    def _cancel_waiting_for_device_locked(self, device_id: str) -> None:
        for capture in self._captures.values():
            if capture.device_id == device_id and capture.status == WAITING:
                capture.status = CANCELLED

    def _evict_oldest_locked(self, now_dt) -> None:
        # Keep finished entries only long enough to be readable until their
        # 10-minute retention; if at capacity and nothing finished, evict
        # the oldest WAITING entry.
        finished = [c for c in self._captures.values() if c.status in FINISHED]
        if finished:
            oldest = min(
                finished, key=lambda c: clock.normalize(c.created_at)
            )
            self._captures.pop(oldest.capture_id, None)
            return
        waiting = [c for c in self._captures.values() if c.status == WAITING]
        if waiting:
            oldest = min(waiting, key=lambda c: clock.normalize(c.created_at))
            self._captures.pop(oldest.capture_id, None)

    def start(self, device_id: str, admin_user_id: str, now_dt=None) -> Capture:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            self._cancel_waiting_for_device_locked(device_id)
            while len(self._captures) >= self._max_size:
                self._evict_oldest_locked(now_dt)
            capture = Capture(
                capture_id=secrets.token_hex(16),
                device_id=device_id,
                admin_user_id=admin_user_id,
                status=WAITING,
                created_at=now_dt,
                expires_at=now_dt
                + timedelta(seconds=settings.card_capture_ttl_seconds),
            )
            self._captures[capture.capture_id] = capture
            return capture

    def _refresh_locked(self, capture: Capture, now_dt) -> Capture:
        if (
            capture.status == WAITING
            and clock.normalize(capture.expires_at) is not None
            and clock.normalize(capture.expires_at) <= now_dt
        ):
            capture.status = EXPIRED
        return capture

    def get(self, capture_id: str, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            capture = self._captures.get(capture_id)
            if capture is None:
                return None
            return self._refresh_locked(capture, now_dt)

    def cancel(self, capture_id: str, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            capture = self._captures.get(capture_id)
            if capture is None:
                return None
            if capture.status == WAITING:
                capture.status = CANCELLED
            return self._refresh_locked(capture, now_dt)

    def find_waiting_for_device(
        self, device_id: str, now_dt=None
    ) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            for capture in self._captures.values():
                if (
                    capture.device_id == device_id
                    and capture.status == WAITING
                ):
                    refreshed = self._refresh_locked(capture, now_dt)
                    if refreshed.status == WAITING:
                        return refreshed
            return None

    def capture(
        self,
        capture_id: str,
        card_uid: str,
        already_registered: bool,
        now_dt=None,
    ) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            capture = self._captures.get(capture_id)
            if capture is None or capture.status != WAITING:
                return None
            if (
                clock.normalize(capture.expires_at) is not None
                and clock.normalize(capture.expires_at) <= now_dt
            ):
                capture.status = EXPIRED
                return None
            capture.status = CAPTURED
            capture.card_uid = card_uid
            capture.already_registered = already_registered
            return capture


capture_store = CaptureStore()


def reset_capture_store() -> None:
    with capture_store._lock:
        capture_store._captures.clear()