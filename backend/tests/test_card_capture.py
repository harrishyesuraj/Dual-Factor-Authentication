"""Tests for the admin scan-to-add card capture flow and its device hook."""

import pytest

from conftest import (
    DEVICE_ID,
    advance_clock,
    login_headers,
    make_card,
    make_device,
    make_user,
    signed_heartbeat,
    signed_rfid,
    start_and_verify_session,
    verify_response_mac,
)
from database.models import AccessLog, AuthAttempt, Device
from routes import card_capture as capture_routes
from services import card_capture as capture_service
from services import clock


@pytest.fixture(autouse=True)
def _reset_capture_state():
    capture_service.reset_capture_store()
    capture_routes.reset_card_capture_rate_limit()
    yield
    capture_service.reset_capture_store()
    capture_routes.reset_card_capture_rate_limit()


def _start(client, headers, device_id=DEVICE_ID):
    return client.post(
        f"/api/admin/devices/{device_id}/card-capture", headers=headers
    )


def _scan(client, card_uid, device_id=DEVICE_ID):
    response, _nonce, _payload = signed_rfid(
        client, card_uid=card_uid, device_id=device_id
    )
    return response


def _device(db, device_id=DEVICE_ID):
    return db.get(Device, device_id)


def _latest_attempt(db):
    return (
        db.query(AuthAttempt)
        .order_by(AuthAttempt.created_at.desc())
        .first()
    )


def test_start_ok_and_auth_errors(client, db, admin_headers, operator_headers):
    make_device(db)
    response = _start(client, admin_headers)
    assert response.status_code == 201, response.text
    body = response.json()
    assert body["status"] == "WAITING"
    assert body["seconds_left"] == 30
    assert "expires_at" in body

    assert _start(client, admin_headers, device_id="NOPE").status_code == 404
    make_device(db, device_id="DISABLED_1", status="disabled")
    assert _start(client, admin_headers, device_id="DISABLED_1").status_code == 409
    make_device(db, device_id="OFFLINE_1", online=False)
    assert _start(client, admin_headers, device_id="OFFLINE_1").status_code == 409

    assert _start(client, operator_headers).status_code == 403
    assert _start(client, {}).status_code == 401


def test_rate_limit(client, db, admin_headers):
    make_device(db)
    for _ in range(10):
        assert _start(client, admin_headers).status_code == 201
    assert _start(client, admin_headers).status_code == 429


def test_happy_path_captured_and_normalized_uid(client, db, admin_headers):
    make_device(db)
    capture_id = _start(client, admin_headers).json()["capture_id"]
    response = _scan(client, "A1B2C3D4")
    assert response.status_code == 200
    data = response.json()
    assert data["decision"] == "DENIED"
    assert data["reason"] == "CARD_CAPTURED"
    assert data["session_id"] == ""
    assert data["relay_seconds"] == 0
    assert verify_response_mac(data)

    got = client.get(
        f"/api/admin/card-capture/{capture_id}", headers=admin_headers
    )
    assert got.status_code == 200
    body = got.json()
    assert body["status"] == "CAPTURED"
    assert body["card_uid"] == "A1B2C3D4"
    assert body["already_registered"] is False
    assert body["seconds_left"] > 0


def test_capture_never_consumes_valid_session(
    client, db, admin_headers, operator_user
):
    make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")
    session_id = start_and_verify_session(client, db, operator_user, _device(db))

    _start(client, admin_headers)
    denied = _scan(client, "A1B2C3D4")
    assert denied.json()["reason"] == "CARD_CAPTURED"
    attempt = _latest_attempt(db)
    assert attempt is not None
    assert attempt.status == "FACE_VERIFIED"
    assert attempt.session_id == session_id

    granted = _scan(client, "A1B2C3D4")
    assert granted.status_code == 200
    assert granted.json()["decision"] == "GRANTED"
    assert granted.json()["session_id"] == session_id


def test_single_use_after_capture(client, db, admin_headers, operator_user):
    make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")
    _start(client, admin_headers)
    assert _scan(client, "A1B2C3D4").json()["reason"] == "CARD_CAPTURED"

    # No session: the next scan is evaluated normally.
    after = _scan(client, "A1B2C3D4")
    assert after.status_code == 200
    assert after.json()["decision"] == "DENIED"
    assert after.json()["reason"] == "NO_SESSION"


def test_expiry_and_cancel(client, db, admin_headers, operator_user):
    make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")
    capture_id = _start(client, admin_headers).json()["capture_id"]
    advance_clock(31)

    got = client.get(
        f"/api/admin/card-capture/{capture_id}", headers=admin_headers
    )
    assert got.status_code == 200
    assert got.json()["status"] == "EXPIRED"

    # Expired window is ignored: normal evaluation with a live session.
    start_and_verify_session(client, db, operator_user, _device(db))
    granted = _scan(client, "A1B2C3D4")
    assert granted.json()["decision"] == "GRANTED"

    # Cancel is idempotent and returns 200 on repeat.
    cid2 = _start(client, admin_headers).json()["capture_id"]
    first = client.post(
        f"/api/admin/card-capture/{cid2}/cancel", headers=admin_headers
    )
    assert first.status_code == 200
    assert first.json()["status"] == "CANCELLED"
    second = client.post(
        f"/api/admin/card-capture/{cid2}/cancel", headers=admin_headers
    )
    assert second.status_code == 200
    assert second.json()["status"] == "CANCELLED"


def test_other_admin_cannot_read_or_cancel(
    client, db, admin_headers
):
    make_device(db)
    make_user(
        db, employee_id="ADMIN2", name="Admin Two", role="admin",
        password="admin-password-67890",
    )
    other_headers = login_headers(client, "ADMIN2", "admin-password-67890")
    capture_id = _start(client, admin_headers).json()["capture_id"]

    assert client.get(
        f"/api/admin/card-capture/{capture_id}", headers=other_headers
    ).status_code == 404
    assert client.post(
        f"/api/admin/card-capture/{capture_id}/cancel",
        headers=other_headers,
    ).status_code == 404


def test_already_registered_flag(client, db, admin_headers, operator_user):
    make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")

    # False for an unknown card.
    cid1 = _start(client, admin_headers).json()["capture_id"]
    _scan(client, "DEADBEEF")
    false_body = client.get(
        f"/api/admin/card-capture/{cid1}", headers=admin_headers
    ).json()
    assert false_body["already_registered"] is False
    assert false_body["card_uid"] == "DEADBEEF"

    # True for an existing card UID.
    cid2 = _start(client, admin_headers).json()["capture_id"]
    _scan(client, "A1B2C3D4")
    true_body = client.get(
        f"/api/admin/card-capture/{cid2}", headers=admin_headers
    ).json()
    assert true_body["already_registered"] is True
    assert true_body["card_uid"] == "A1B2C3D4"


def test_lockout_isolation(client, db, admin_headers, operator_user):
    make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")

    # Ten capture+scan cycles never count toward the lockout.
    for _ in range(10):
        capture_service.capture_store.start(
            DEVICE_ID, "ADMIN", now_dt=clock.now()
        )
        response = _scan(client, "00000001")
        assert response.json()["reason"] == "CARD_CAPTURED"

    session_id = start_and_verify_session(
        client, db, operator_user, _device(db)
    )
    granted = _scan(client, "A1B2C3D4")
    assert granted.json()["decision"] == "GRANTED"
    assert granted.json()["session_id"] == session_id

    # A locked-out device still accepts a capture and never grants.
    for _ in range(5):
        denied = _scan(client, "DEADBEEF")
        assert denied.json()["reason"] == "UNKNOWN_CARD"
    locked = _start(client, admin_headers)
    assert locked.status_code == 201
    captured = _scan(client, "A1B2C3D4")
    assert captured.json()["decision"] == "DENIED"
    assert captured.json()["reason"] == "CARD_CAPTURED"


def test_bounded_store_and_pruning(client, db, admin_headers, operator_user):
    from services.card_capture import CaptureStore

    # 256 cap: the store evicts the oldest entry when full.
    bounded = CaptureStore()
    base = clock.now()
    for i in range(300):
        bounded.start(f"DEV_{i:04d}", "ADMIN", now_dt=base)
    assert len(bounded) <= 256

    # Finished entries older than 10 minutes are pruned lazily.
    store = capture_service.capture_store
    base = clock.now()
    old = store.start("DEV_OLD", "ADMIN", now_dt=base)
    keep = store.start("DEV_KEEP", "ADMIN", now_dt=base)
    assert store.capture(
        old.capture_id, "A1B2C3D4", False, now_dt=base
    ) is not None
    assert store.capture(
        keep.capture_id, "DEADBEEF", False, now_dt=base
    ) is not None
    for i in range(250):
        store.start(f"DEV_FILL_{i:04d}", "ADMIN", now_dt=base)
    assert len(store) <= 256

    advance_clock(11 * 60)
    assert store.get(old.capture_id, now_dt=clock.now()) is None
    assert len(store) <= 256


def test_heartbeat_unchanged_while_capture_open(client, db, admin_headers):
    make_device(db)
    _start(client, admin_headers)
    heartbeat, _nonce, _payload = signed_heartbeat(client)
    assert heartbeat.status_code == 200
    assert heartbeat.json()["decision"] in ("IDLE", "AWAITING_RFID")
    assert heartbeat.json()["reason"] == ""
    assert heartbeat.json()["relay_seconds"] == 0


def test_access_logs_for_start_and_capture(client, db, admin_headers):
    make_device(db)
    _start(client, admin_headers)
    rows = db.query(AccessLog).filter(
        AccessLog.reason == "CARD_CAPTURE_STARTED"
    ).all()
    assert len(rows) >= 1
    assert rows[0].result == "SECURITY_EVENT"

    _scan(client, "A1B2C3D4")
    row = (
        db.query(AccessLog)
        .filter(AccessLog.reason == "CARD_CAPTURE")
        .order_by(AccessLog.id.desc())
        .first()
    )
    assert row is not None
    assert row.result == "SECURITY_EVENT"
    assert row.user_id is None
    assert row.card_uid == "A1B2C3D4"
    assert row.face_result == "NOT_ATTEMPTED"
    assert row.rfid_result == "NOT_ATTEMPTED"