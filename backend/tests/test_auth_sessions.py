"""Operator session API + dev endpoint gating."""

import pytest

from conftest import (
    advance_clock,
    make_device,
    make_user,
    start_and_verify_session,
    touch_online,
)
from database.database import SessionLocal
from services import session_manager


def test_start_creates_pending_face(client, db, operator_user):
    device = make_device(db)
    response = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "PENDING_FACE"
    assert data["session_id"].startswith("AUTH_")
    assert len(data["session_id"]) == len("AUTH_") + 16
    assert data["expires_at"] is not None


def test_start_offline_device_409(client, db, operator_user):
    device = make_device(db, online=False)
    response = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    )
    assert response.status_code == 409
    assert response.json()["detail"] == "DEVICE_OFFLINE"


def test_start_unknown_or_disabled_user_409(client, db, operator_user):
    device = make_device(db)
    unknown = client.post(
        "/api/auth/start",
        json={"employee_id": "NOPE", "device_id": device.device_id},
    )
    assert unknown.status_code == 409

    operator_user.status = "disabled"
    db.commit()
    disabled = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    )
    assert disabled.status_code == 409


def test_start_cancels_previous_open_attempt(client, db, operator_user):
    device = make_device(db)
    first = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    second = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    assert first["session_id"] != second["session_id"]
    status_first = client.get(f"/api/auth/{first['session_id']}/status").json()
    assert status_first["status"] == "CANCELLED"


def test_status_after_face_pass(client, db, operator_user):
    device = make_device(db)
    session_id = start_and_verify_session(client, db, operator_user, device)
    data = client.get(f"/api/auth/{session_id}/status").json()
    assert data["status"] == "FACE_VERIFIED"
    assert data["face_result"] == "PASSED"
    assert data["rfid_result"] == "NOT_ATTEMPTED"
    assert data["reason"] == ""
    assert 0 < data["seconds_left"] <= 45


def test_status_pending_expiry(client, db, operator_user):
    device = make_device(db)
    started = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    advance_clock(61)
    data = client.get(f"/api/auth/{started['session_id']}/status").json()
    assert data["status"] == "EXPIRED"
    assert data["seconds_left"] == 0


def test_mark_face_failed_status(client, db, operator_user):
    device = make_device(db)
    started = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    db2 = SessionLocal()
    try:
        attempt = session_manager.mark_face_failed(
            db2, started["session_id"], "FACE_NOT_RECOGNISED"
        )
        assert attempt is not None
        db2.commit()
    finally:
        db2.close()
    data = client.get(f"/api/auth/{started['session_id']}/status").json()
    assert data["status"] == "DENIED"
    assert data["face_result"] == "FAILED"
    assert data["reason"] == "FACE_NOT_RECOGNISED"


def test_cancel_endpoint(client, db, operator_user):
    device = make_device(db)
    started = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    response = client.post(f"/api/auth/{started['session_id']}/cancel")
    assert response.status_code == 200
    assert response.json()["status"] == "CANCELLED"
    status = client.get(f"/api/auth/{started['session_id']}/status").json()
    assert status["status"] == "CANCELLED"


def test_status_and_cancel_missing_404(client):
    assert client.get("/api/auth/AUTH_MISSING/status").status_code == 404
    assert client.post("/api/auth/AUTH_MISSING/cancel").status_code == 404


def test_start_rate_limit(client, db, operator_user):
    device = make_device(db, online=False)
    statuses = []
    for _ in range(11):
        response = client.post(
            "/api/auth/start",
            json={"employee_id": "E001", "device_id": device.device_id},
        )
        statuses.append(response.status_code)
    assert statuses[:10] == [409] * 10
    assert statuses[10] == 429


def test_dev_endpoint_404_when_disabled(client, db, operator_user):
    device = make_device(db)
    touch_online(db, device)
    started = client.post(
        "/api/auth/start",
        json={"employee_id": "E001", "device_id": device.device_id},
    ).json()
    response = client.post(
        f"/api/dev/simulate-face-pass/{started['session_id']}"
    )
    assert response.status_code == 404


def test_face_engine_unavailable_by_default():
    from services.face_engine import FaceEngineUnavailable, UnavailableFaceEngine

    engine = UnavailableFaceEngine()
    assert engine.available is False
    with pytest.raises(FaceEngineUnavailable):
        engine.detect(None)


def test_mark_face_verified_only_from_pending(client, db, operator_user):
    device = make_device(db)
    session_id = start_and_verify_session(client, db, operator_user, device)
    # Second call must not re-verify / extend anything.
    again = session_manager.mark_face_verified(db, session_id, operator_user.user_id)
    assert again is None
    # Wrong user cannot verify.
    other = make_user(db, employee_id="E777", name="Other")
    touch_online(db, device)
    started = client.post(
        "/api/auth/start",
        json={"employee_id": "E777", "device_id": device.device_id},
    ).json()
    wrong = session_manager.mark_face_verified(db, started["session_id"], operator_user.user_id)
    assert wrong is None
    assert other.employee_id == "E777"
