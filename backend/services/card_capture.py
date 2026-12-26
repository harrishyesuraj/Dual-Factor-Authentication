"""In-memory card capture store for admin scan-to-add enrollment."""

from __future__ import annotations

import secrets
import threading
from dataclasses import dataclass
from datetime import timedelta

from config import settings
from services import clock


@dataclass
class Capture:
    capture_id: str
    device_id: str
    admin_user_id: str
    status: str  # WAITING | CAPTURED | EXPIRED | CANCELLED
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
        cutoff = now_dt - timedelta(minutes=10)
        to_drop = []
        for cid, c in self._captures.items():
            if c.status in ("CAPTURED", "EXPIRED", "CANCELLED"):
                if clock.normalize(c.created_at) is not None and clock.normalize(c.created_at) < cutoff:
                    to_drop.append(cid)
            elif clock.normalize(c.expires_at) is not None and clock.normalize(c.expires_at) <= now_dt:
                c.status = "EXPIRED"
                if clock.normalize(c.created_at) is not None and clock.normalize(c.created_at) < cutoff:
                    to_drop.append(cid)
        for cid in to_drop:
            self._captures.pop(cid, None)

    def _cancel_waiting_for_device_locked(self, device_id: str) -> None:
        for c in self._captures.values():
            if c.device_id == device_id and c.status == "WAITING":
                c.status = "CANCELLED"

    def start(self, device_id: str, admin_user_id: str, now_dt=None) -> Capture:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            self._cancel_waiting_for_device_locked(device_id)
            # cap
            while len(self._captures) >= self._max_size:
                # prune finished/expired older than 10 min already; evict oldest finished
                oldest = None
                for cid, c in self._captures.items():
                    if c.status != "WAITING":
                        if oldest is None or clock.normalize(c.created_at) < clock.normalize(
                            self._captures[oldest].created_at
                        ):
                            oldest = cid
                if oldest is None:
                    # evict oldest waiting
                    oldest = min(
                        self._captures,
                        key=lambda cid: clock.normalize(self._captures[cid].created_at),
                    )
                self._captures.pop(oldest, None)
            cap = Capture(
                capture_id=secrets.token_hex(16),
                device_id=device_id,
                admin_user_id=admin_user_id,
                status="WAITING",
                created_at=now_dt,
                expires_at=now_dt + timedelta(seconds=settings.card_capture_ttl_seconds),
            )
            self._captures[cap.capture_id] = cap
            return cap

    def get(self, capture_id: str, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            c = self._captures.get(capture_id)
            if c is None:
                return None
            if c.status == "WAITING" and clock.normalize(c.expires_at) is not None and clock.normalize(c.expires_at) <= now_dt:
                c.status = "EXPIRED"
            return c

    def cancel(self, capture_id: str, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            c = self._captures.get(capture_id)
            if c is None:
                return None
            if c.status == "WAITING":
                c.status = "CANCELLED"
            return c

    def find_waiting_for_device(self, device_id: str, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            for c in self._captures.values():
                if c.device_id == device_id and c.status == "WAITING":
                    if clock.normalize(c.expires_at) is not None and clock.normalize(c.expires_at) <= now_dt:
                        c.status = "EXPIRED"
                        continue
                    return c
            return None

    def capture(self, capture_id: str, card_uid: str, already_registered: bool, now_dt=None) -> Capture | None:
        now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
        with self._lock:
            self._prune_locked(now_dt)
            c = self._captures.get(capture_id)
            if c is None or c.status != "WAITING":
                return None
            if clock.normalize(c.expires_at) is not None and clock.normalize(c.expires_at) <= now_dt:
                c.status = "EXPIRED"
                return None
            c.status = "CAPTURED"
            c.card_uid = card_uid
            c.already_registered = already_registered
            return c


capture_store = CaptureStore()


def reset_capture_store() -> None:
    with capture_store._lock:
        capture_store._captures.clear()

