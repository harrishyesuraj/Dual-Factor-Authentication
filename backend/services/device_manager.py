"""Device secret lifecycle and presence helpers.

Secrets are generated with secrets.token_hex(32), stored_encrypted
with Fernet, and returned in plaintext exactly once (creation or
rotation). Decryption happens only through decrypt_device_secret(),
used by the device signing/verifying flow.
"""

import secrets
from datetime import timedelta

from sqlalchemy.orm import Session

from database.models import Device
from security import crypto
from services import clock

ONLINE_WINDOW_SECONDS = 10


def new_device_secret() -> str:
    return secrets.token_hex(32)


def create_device(db: Session, device_id: str, name: str) -> tuple[Device, str]:
    secret = new_device_secret()
    device = Device(
        device_id=device_id,
        name=name,
        secret_encrypted=crypto.encrypt_secret(secret),
        status="active",
        last_seen=None,
        last_relay_state=None,
        last_ip=None,
    )
    db.add(device)
    db.flush()
    return device, secret


def rotate_device_secret(db: Session, device: Device) -> str:
    secret = new_device_secret()
    device.secret_encrypted = crypto.encrypt_secret(secret)
    db.flush()
    return secret


def decrypt_device_secret(device: Device) -> str:
    return crypto.decrypt_secret(device.secret_encrypted)


def touch_device(
    db: Session, device: Device, relay_state: str, source_ip: str | None, now_dt=None
) -> None:
    now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
    device.last_seen = now_dt
    device.last_relay_state = relay_state
    device.last_ip = source_ip
    db.flush()


def is_online(device: Device, now_dt=None) -> bool:
    now_dt = clock.normalize(now_dt) if now_dt is not None else clock.now()
    last_seen = clock.normalize(device.last_seen)
    if last_seen is None:
        return False
    return (now_dt - last_seen) <= timedelta(seconds=ONLINE_WINDOW_SECONDS)


def device_public_dict(device: Device, now_dt=None) -> dict:
    return {
        "device_id": device.device_id,
        "name": device.name,
        "status": device.status,
        "online": is_online(device, now_dt),
        "last_seen": (
            clock.normalize(device.last_seen).isoformat()
            if device.last_seen is not None
            else None
        ),
        "last_relay_state": device.last_relay_state,
        "last_ip": device.last_ip,
    }
