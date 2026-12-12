"""Test configuration: temporary SQLite DB, frozen injectable clock.

Environment variables are set BEFORE any backend module is imported.
No test sleeps; time is advanced with services.clock.set_override().
"""

import itertools
import os
import secrets as secrets_module
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

_tmpdir = tempfile.mkdtemp(prefix="backend-tests-")
_db_path = Path(_tmpdir) / "test.db"

os.environ["JWT_SECRET"] = "test-jwt-secret-for-pytest-only-0123456789abcdef"

from cryptography.fernet import Fernet  # noqa: E402

os.environ["APP_ENCRYPTION_KEY"] = Fernet.generate_key().decode("utf-8")
os.environ["DATABASE_URL"] = f"sqlite:///{_db_path.as_posix()}"
os.environ["ENABLE_DEV_ENDPOINTS"] = "false"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from config import settings  # noqa: E402
from database.database import SessionLocal  # noqa: E402
from database.models import (  # noqa: E402
    AccessLog,
    AuthAttempt,
    Card,
    Device,
    FaceTemplate,
    SeenNonce,
    User,
)
from main import app  # noqa: E402
from routes import admin_auth, authentication  # noqa: E402
from security import crypto  # noqa: E402
from security.authorization import compute_mac  # noqa: E402
from security.passwords import hash_password  # noqa: E402
from services import clock, session_manager  # noqa: E402

BASE_TIME = datetime(2026, 1, 1, 12, 0, 0, tzinfo=timezone.utc)
TEST_SECRET = "test-secret-0123456789abcdef"
DEVICE_ID = "ESP32_001"

_nonce_counter = itertools.count(1)


def next_nonce() -> str:
    return f"{next(_nonce_counter):032x}"


def advance_clock(seconds: float) -> datetime:
    new_time = clock.now() + timedelta(seconds=seconds)
    clock.set_override(new_time)
    return new_time


def make_user(
    db,
    employee_id="E001",
    name="Alice Operator",
    role="operator",
    status="active",
    password="operator-password-123",
):
    user = User(
        user_id="USR_" + secrets_module.token_hex(4).upper(),
        employee_id=employee_id,
        name=name,
        role=role,
        status=status,
        password_hash=hash_password(password) if password else None,
        created_at=clock.now(),
    )
    db.add(user)
    db.commit()
    return user


def make_card(db, user, card_uid="A1B2C3D4", status="active"):
    card = Card(
        card_id="CARD_" + secrets_module.token_hex(4).upper(),
        user_id=user.user_id,
        card_uid=card_uid,
        status=status,
        created_at=clock.now(),
    )
    db.add(card)
    db.commit()
    return card


def make_device(
    db,
    device_id=DEVICE_ID,
    secret=TEST_SECRET,
    status="active",
    online=True,
):
    device = Device(
        device_id=device_id,
        name="Test Device",
        secret_encrypted=crypto.encrypt_secret(secret),
        status=status,
        last_seen=clock.now() if online else None,
        last_relay_state=None,
        last_ip=None,
    )
    db.add(device)
    db.commit()
    return device


def touch_online(db, device):
    device.last_seen = clock.now()
    db.commit()


def signed_heartbeat(client, device_id=DEVICE_ID, secret=TEST_SECRET,
                     nonce=None, relay_state="OFF", mac_override=None):
    nonce = nonce or next_nonce()
    payload = {
        "device_id": device_id,
        "nonce": nonce,
        "relay_state": relay_state,
        "mac": mac_override
        or compute_mac(secret, f"HEARTBEAT|{device_id}|{nonce}|{relay_state}"),
    }
    return client.post("/api/device/heartbeat", json=payload), nonce, payload


def signed_rfid(client, card_uid="A1B2C3D4", device_id=DEVICE_ID,
                secret=TEST_SECRET, nonce=None, mac_override=None):
    nonce = nonce or next_nonce()
    payload = {
        "device_id": device_id,
        "card_uid": card_uid,
        "nonce": nonce,
        "mac": mac_override
        or compute_mac(secret, f"RFID|{device_id}|{card_uid}|{nonce}"),
    }
    return client.post("/api/device/rfid", json=payload), nonce, payload


def start_and_verify_session(client, db, user, device):
    """API start + service mark_face_verified (Phase 3's future caller)."""
    touch_online(db, device)
    response = client.post(
        "/api/auth/start",
        json={"employee_id": user.employee_id, "device_id": device.device_id},
    )
    assert response.status_code == 200, response.text
    session_id = response.json()["session_id"]
    attempt = session_manager.mark_face_verified(db, session_id, user.user_id)
    assert attempt is not None
    db.commit()
    return session_id


def verify_response_mac(data, secret=TEST_SECRET):
    message = (
        f"RESP|{data['device_id']}|{data['nonce']}|{data['decision']}"
        f"|{data['reason']}|{data['session_id']}|{data['relay_seconds']}"
    )
    return compute_mac(secret, message) == data["mac"]


def _wipe(db) -> None:
    for model in (AccessLog, SeenNonce, AuthAttempt, FaceTemplate, Card, Device, User):
        db.query(model).delete(synchronize_session=False)
    db.commit()


@pytest.fixture(autouse=True)
def clean_state():
    clock.set_override(BASE_TIME)
    settings.relay_seconds = 5
    settings.max_relay_seconds = 10
    settings.enable_dev_endpoints = False
    authentication.reset_start_rate_limits()
    admin_auth.reset_login_state()
    db = SessionLocal()
    try:
        _wipe(db)
    finally:
        db.close()
    yield
    clock.clear_override()
    db = SessionLocal()
    try:
        _wipe(db)
    finally:
        db.close()


@pytest.fixture()
def client():
    return TestClient(app)


@pytest.fixture()
def db():
    session = SessionLocal()
    try:
        yield session
    finally:
        session.close()


@pytest.fixture()
def admin_user(db):
    return make_user(
        db, employee_id="ADMIN1", name="Admin One", role="admin",
        password="admin-password-12345",
    )


@pytest.fixture()
def operator_user(db):
    return make_user(
        db, employee_id="E001", name="Alice Operator", role="operator",
        password="operator-password-123",
    )


def login_headers(client, employee_id, password):
    response = client.post(
        "/api/admin/login", json={"employee_id": employee_id, "password": password}
    )
    assert response.status_code == 200, response.text
    return {"Authorization": f"Bearer {response.json()['access_token']}"}


@pytest.fixture()
def admin_headers(client, admin_user):
    return login_headers(client, "ADMIN1", "admin-password-12345")


@pytest.fixture()
def operator_headers(client, operator_user):
    return login_headers(client, "E001", "operator-password-123")
