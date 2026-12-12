"""Device API: auth failures, heartbeat, RFID truth table, lockout,
race, relay cap, and access logging."""

import threading

from fastapi.testclient import TestClient

from config import settings
from conftest import (
    DEVICE_ID,
    TEST_SECRET,
    advance_clock,
    make_card,
    make_device,
    make_user,
    signed_heartbeat,
    signed_rfid,
    start_and_verify_session,
    touch_online,
    verify_response_mac,
)
from database.models import AccessLog
from main import app
from services import clock


def assert_denied(response, reason):
    assert response.status_code == 200, response.text
    data = response.json()
    assert data["decision"] == "DENIED"
    assert data["reason"] == reason
    assert data["session_id"] == ""
    assert data["relay_seconds"] == 0
    assert verify_response_mac(data)
    return data


def test_bad_mac_and_unknown_device_same_generic_401(client, db):
    make_device(db)
    bad_mac, _n, _p = signed_heartbeat(client, mac_override="0" * 64)
    unknown_resp, _n2, _p2 = signed_heartbeat(client, device_id="NOPE_001")

    assert bad_mac.status_code == 401
    assert unknown_resp.status_code == 401
    assert bad_mac.json() == unknown_resp.json()
    assert "mac" not in bad_mac.json()
    assert "mac" not in unknown_resp.json()
    reasons = {row.reason for row in db.query(AccessLog).all()}
    assert reasons == {"INVALID_MAC", "UNKNOWN_DEVICE"}


def test_disabled_device_same_generic_401(client, db):
    make_device(db, status="disabled")
    disabled_resp, _n, _p = signed_heartbeat(client)
    assert disabled_resp.status_code == 401
    # Identical in shape to the unknown/bad-MAC body.
    assert disabled_resp.json() == {"detail": "Unauthorized"}
    assert "mac" not in disabled_resp.json()


def test_bad_nonce_format_422(client, db):
    make_device(db)
    response, _n, _p = signed_heartbeat(client, nonce="XYZ")
    assert response.status_code == 422
    assert "mac" not in response.json()


def test_bad_card_uid_format_422(client, db):
    make_device(db)
    response = client.post(
        "/api/device/rfid",
        json={
            "device_id": DEVICE_ID,
            "card_uid": "a1b2c3d4",  # lowercase: malformed
            "nonce": "f" * 32,
            "mac": "0" * 64,
        },
    )
    assert response.status_code == 422


def test_replayed_nonce_409_no_signed_response(client, db):
    make_device(db)
    first, _n, payload = signed_heartbeat(client)
    assert first.status_code == 200
    replay = client.post("/api/device/heartbeat", json=payload)
    assert replay.status_code == 409
    assert "mac" not in replay.json()
    row = (
        db.query(AccessLog)
        .filter(AccessLog.reason == "NONCE_REPLAY")
        .first()
    )
    assert row is not None
    assert row.result == "SECURITY_EVENT"


def test_heartbeat_idle_then_awaiting_rfid(client, db, operator_user):
    device = make_device(db)
    resp, nonce, _p = signed_heartbeat(client)
    assert resp.status_code == 200
    data = resp.json()
    assert data["decision"] == "IDLE"
    assert data["nonce"] == nonce
    assert data["session_id"] == ""
    assert data["relay_seconds"] == 0
    assert verify_response_mac(data)

    start_and_verify_session(client, db, operator_user, device)
    resp2, _n, _p = signed_heartbeat(client)
    data2 = resp2.json()
    assert data2["decision"] == "AWAITING_RFID"
    assert data2["session_id"] == ""
    assert data2["relay_seconds"] == 0
    assert verify_response_mac(data2)


def test_no_session_denied(client, db, operator_user):
    make_device(db)
    make_card(db, operator_user)
    response, _n, _p = signed_rfid(client)
    assert_denied(response, "NO_SESSION")


def test_granted_once_then_single_use(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    session_id = start_and_verify_session(client, db, operator_user, device)

    response, _n, _p = signed_rfid(client)
    assert response.status_code == 200
    data = response.json()
    assert data["decision"] == "GRANTED"
    assert data["reason"] == ""
    assert data["session_id"] == session_id
    assert data["relay_seconds"] == settings.relay_seconds_to_send() == 5
    assert verify_response_mac(data)

    second, _n, _p = signed_rfid(client)
    assert_denied(second, "NO_SESSION")


def test_card_user_mismatch_kills_session(client, db, operator_user):
    other = make_user(db, employee_id="E002", name="Bob Operator")
    device = make_device(db)
    make_card(db, operator_user, card_uid="A1B2C3D4")
    make_card(db, other, card_uid="B2C3D4E5")
    session_id = start_and_verify_session(client, db, operator_user, device)

    response, _n, _p = signed_rfid(client, card_uid="B2C3D4E5")
    data = assert_denied(response, "CARD_USER_MISMATCH")
    assert data["session_id"] == ""

    status = client.get(f"/api/auth/{session_id}/status").json()
    assert status["status"] == "DENIED"

    # Session is dead: even the right card now gets NO_SESSION.
    response2, _n, _p = signed_rfid(client, card_uid="A1B2C3D4")
    assert_denied(response2, "NO_SESSION")


def test_unknown_card_denied_and_logged(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    start_and_verify_session(client, db, operator_user, device)
    response, _n, _p = signed_rfid(client, card_uid="DEADBEEF")
    assert_denied(response, "UNKNOWN_CARD")
    row = db.query(AccessLog).filter(AccessLog.reason == "UNKNOWN_CARD").first()
    assert row is not None
    assert row.card_uid == "DEADBEEF"


def test_disabled_card(client, db, operator_user):
    device = make_device(db)
    card = make_card(db, operator_user)
    card.status = "disabled"
    db.commit()
    start_and_verify_session(client, db, operator_user, device)
    response, _n, _p = signed_rfid(client)
    assert_denied(response, "CARD_DISABLED")


def test_disabled_user(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    start_and_verify_session(client, db, operator_user, device)
    operator_user.status = "disabled"
    db.commit()
    response, _n, _p = signed_rfid(client)
    assert_denied(response, "CARD_DISABLED")


def test_expired_session(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    start_and_verify_session(client, db, operator_user, device)
    advance_clock(settings.session_ttl_seconds + 1)
    response, _n, _p = signed_rfid(client)
    assert_denied(response, "SESSION_EXPIRED")


def test_lockout_after_counted_failures_then_clears(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    # 5 counted failures (UNKNOWN_CARD) -> locked.
    for _ in range(settings.max_failed_attempts):
        response, _n, _p = signed_rfid(client, card_uid="DEADBEEF")
        assert_denied(response, "UNKNOWN_CARD")

    start_and_verify_session(client, db, operator_user, device)
    locked, _n, _p = signed_rfid(client)
    assert_denied(locked, "LOCKED_OUT")

    # After LOCKOUT_SECONDS the lock clears; a fresh face session grants.
    advance_clock(settings.lockout_seconds + 1)
    start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    assert granted.json()["decision"] == "GRANTED"


def test_grant_resets_lockout_count(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    for _ in range(settings.max_failed_attempts - 1):
        response, _n, _p = signed_rfid(client, card_uid="DEADBEEF")
        assert_denied(response, "UNKNOWN_CARD")

    start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    assert granted.json()["decision"] == "GRANTED"

    for _ in range(settings.max_failed_attempts - 1):
        response, _n, _p = signed_rfid(client, card_uid="DEADBEEF")
        assert_denied(response, "UNKNOWN_CARD")

    # Only 4 failures since the grant: not locked, next grant succeeds.
    start_and_verify_session(client, db, operator_user, device)
    granted2, _n, _p = signed_rfid(client)
    assert granted2.json()["decision"] == "GRANTED"


def test_no_session_does_not_count_toward_lockout(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    for _ in range(settings.max_failed_attempts + 2):
        response, _n, _p = signed_rfid(client)
        assert_denied(response, "NO_SESSION")

    start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    assert granted.json()["decision"] == "GRANTED"


def test_race_two_threads_exactly_one_grant(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    start_and_verify_session(client, db, operator_user, device)

    barrier = threading.Barrier(2)
    results: list[dict] = []
    errors: list[Exception] = []

    def worker():
        try:
            thread_client = TestClient(app)
            barrier.wait(timeout=10)
            response, _nonce, _payload = signed_rfid(thread_client)
            results.append(response.json())
        except Exception as exc:  # pragma: no cover - failure breadcrumb
            errors.append(exc)

    threads = [threading.Thread(target=worker) for _ in range(2)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=30)

    assert errors == []
    assert len(results) == 2
    decisions = sorted(r["decision"] for r in results)
    assert decisions == ["DENIED", "GRANTED"]


def test_relay_seconds_capped(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    settings.relay_seconds = 999  # misconfigured higher than the cap
    assert settings.relay_seconds_to_send() == 10
    settings.max_relay_seconds = 3
    assert settings.relay_seconds_to_send() == 3
    settings.max_relay_seconds = 10

    start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    data = granted.json()
    assert data["decision"] == "GRANTED"
    assert data["relay_seconds"] == 10
    assert verify_response_mac(data)


def test_access_log_for_every_outcome(client, db, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    touch_online(db, device)

    signed_heartbeat(client, mac_override="0" * 64)  # SECURITY_EVENT
    denied, _n, _p = signed_rfid(client)  # DENIED NO_SESSION
    assert_denied(denied, "NO_SESSION")
    start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    assert granted.json()["decision"] == "GRANTED"

    rows = db.query(AccessLog).order_by(AccessLog.id.asc()).all()
    triples = {(r.result, r.reason) for r in rows}
    assert ("SECURITY_EVENT", "INVALID_MAC") in triples
    assert ("DENIED", "NO_SESSION") in triples
    assert ("GRANTED", None) in triples
    grant_row = [r for r in rows if r.result == "GRANTED"][0]
    assert grant_row.rfid_result == "PASSED"
    assert grant_row.face_result == "PASSED"
    assert grant_row.card_uid == "A1B2C3D4"
    assert grant_row.session_id == granted.json()["session_id"]


def test_heartbeat_updates_device_seen_fields(client, db):
    device = make_device(db, online=False)
    assert device.last_seen is None
    response, _n, _p = signed_heartbeat(client, relay_state="ON")
    assert response.status_code == 200
    db.refresh(device)
    assert device.last_seen is not None
    assert device.last_relay_state == "ON"
    assert device.last_ip is not None
