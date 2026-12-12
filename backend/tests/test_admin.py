"""Admin API: login/lockout, authorization, users/cards/devices/logs."""

from conftest import (
    advance_clock,
    login_headers,
    make_card,
    make_device,
    make_user,
    signed_heartbeat,
    signed_rfid,
    start_and_verify_session,
)
from database.models import Device
from security.authorization import compute_mac


def test_login_success_and_generic_failure(client, admin_user):
    ok = client.post(
        "/api/admin/login",
        json={"employee_id": "ADMIN1", "password": "admin-password-12345"},
    )
    assert ok.status_code == 200
    data = ok.json()
    assert data["access_token"]
    assert data["token_type"] == "bearer"
    assert data["role"] == "admin"

    wrong_pw = client.post(
        "/api/admin/login",
        json={"employee_id": "ADMIN1", "password": "wrong-password"},
    )
    unknown = client.post(
        "/api/admin/login",
        json={"employee_id": "NOPE", "password": "wrong-password"},
    )
    assert wrong_pw.status_code == 401
    assert unknown.status_code == 401
    assert wrong_pw.json() == unknown.json()


def test_login_lockout_after_5_failures(client, admin_user):
    for _ in range(5):
        resp = client.post(
            "/api/admin/login",
            json={"employee_id": "ADMIN1", "password": "wrong"},
        )
        assert resp.status_code == 401
    locked = client.post(
        "/api/admin/login",
        json={"employee_id": "ADMIN1", "password": "admin-password-12345"},
    )
    assert locked.status_code == 401

    advance_clock(61)
    ok = client.post(
        "/api/admin/login",
        json={"employee_id": "ADMIN1", "password": "admin-password-12345"},
    )
    assert ok.status_code == 200


def test_admin_endpoints_401_without_token_403_for_operator(
    client, admin_headers, operator_headers
):
    assert client.get("/api/admin/users").status_code == 401
    assert client.get(
        "/api/admin/users", headers={"Authorization": "Bearer garbage"}
    ).status_code == 401
    assert client.get("/api/admin/users", headers=operator_headers).status_code == 403
    assert client.get("/api/admin/users", headers=admin_headers).status_code == 200
    assert client.get("/api/admin/logs", headers=operator_headers).status_code == 403
    assert client.get("/api/admin/devices", headers=operator_headers).status_code == 403


def test_users_crud(client, db, admin_headers):
    created = client.post(
        "/api/admin/users",
        json={
            "employee_id": "E100",
            "name": "New User",
            "role": "operator",
            "password": "new-user-password",
        },
        headers=admin_headers,
    )
    assert created.status_code == 201
    user = created.json()
    assert user["user_id"].startswith("USR_")
    assert user["status"] == "active"

    duplicate = client.post(
        "/api/admin/users",
        json={"employee_id": "E100", "name": "Dup", "role": "operator"},
        headers=admin_headers,
    )
    assert duplicate.status_code == 409

    listing = client.get("/api/admin/users", headers=admin_headers).json()
    assert any(u["employee_id"] == "E100" for u in listing["items"])

    fetched = client.get(
        f"/api/admin/users/{user['user_id']}", headers=admin_headers
    ).json()
    assert fetched["employee_id"] == "E100"

    patched = client.patch(
        f"/api/admin/users/{user['user_id']}",
        json={"name": "Renamed", "status": "disabled"},
        headers=admin_headers,
    )
    assert patched.status_code == 200
    assert patched.json()["name"] == "Renamed"
    assert patched.json()["status"] == "disabled"

    assert client.get("/api/admin/users/USR_MISSING", headers=admin_headers).status_code == 404
    assert client.patch(
        "/api/admin/users/USR_MISSING",
        json={"name": "x"},
        headers=admin_headers,
    ).status_code == 404


def test_cards_admin_flow(client, db, admin_headers, operator_user):
    created = client.post(
        f"/api/admin/users/{operator_user.user_id}/cards",
        json={"card_uid": "A1B2C3D4"},
        headers=admin_headers,
    )
    assert created.status_code == 201
    assert created.json()["card_uid"] == "A1B2C3D4"

    duplicate = client.post(
        f"/api/admin/users/{operator_user.user_id}/cards",
        json={"card_uid": "A1B2C3D4"},
        headers=admin_headers,
    )
    assert duplicate.status_code == 409

    listing = client.get(
        f"/api/admin/users/{operator_user.user_id}/cards", headers=admin_headers
    ).json()
    assert [c["card_uid"] for c in listing["items"]] == ["A1B2C3D4"]

    patched = client.patch(
        "/api/admin/cards/A1B2C3D4",
        json={"status": "disabled"},
        headers=admin_headers,
    )
    assert patched.status_code == 200
    assert patched.json()["status"] == "disabled"

    missing_user = client.post(
        "/api/admin/users/USR_MISSING/cards",
        json={"card_uid": "B2C3D4E5"},
        headers=admin_headers,
    )
    assert missing_user.status_code == 404


def test_device_secret_returned_once_and_stored_encrypted(
    client, db, admin_headers
):
    created = client.post(
        "/api/admin/devices",
        json={"device_id": "ESP32_001", "name": "Door 1"},
        headers=admin_headers,
    )
    assert created.status_code == 201
    data = created.json()
    secret = data["secret"]
    assert len(secret) == 64
    assert all(c in "0123456789abcdef" for c in secret)

    # Stored column is not the plaintext.
    row = db.get(Device, "ESP32_001")
    assert row.secret_encrypted != secret
    assert secret not in row.secret_encrypted

    # List never includes the secret (plaintext or encrypted).
    listing = client.get("/api/admin/devices", headers=admin_headers)
    assert listing.status_code == 200
    assert secret not in listing.text
    assert row.secret_encrypted not in listing.text
    assert "secret" not in listing.json()["items"][0]
    assert listing.json()["items"][0]["online"] is False

    # The created secret actually signs requests the backend accepts.
    message = "HEARTBEAT|ESP32_001|" + "a" * 32 + "|OFF"
    resp = client.post(
        "/api/device/heartbeat",
        json={
            "device_id": "ESP32_001",
            "nonce": "a" * 32,
            "relay_state": "OFF",
            "mac": compute_mac(secret, message),
        },
    )
    assert resp.status_code == 200

    # Rotation returns a new secret once; the old one stops working.
    rotated = client.post(
        "/api/admin/devices/ESP32_001/rotate-secret", headers=admin_headers
    )
    assert rotated.status_code == 200
    new_secret = rotated.json()["secret"]
    assert new_secret != secret

    old_resp, _n, _p = signed_heartbeat(client, secret=secret)
    assert old_resp.status_code == 401
    new_resp, _n, _p = signed_heartbeat(client, secret=new_secret)
    assert new_resp.status_code == 200

    patched = client.patch(
        "/api/admin/devices/ESP32_001",
        json={"status": "disabled"},
        headers=admin_headers,
    )
    assert patched.json()["status"] == "disabled"
    disabled_resp, _n, _p = signed_heartbeat(client, secret=new_secret)
    assert disabled_resp.status_code == 401


def test_logs_endpoint_filters(client, db, admin_headers, operator_user):
    device = make_device(db)
    make_card(db, operator_user)
    denied, _n, _p = signed_rfid(client)
    assert denied.json()["reason"] == "NO_SESSION"
    session_id = start_and_verify_session(client, db, operator_user, device)
    granted, _n, _p = signed_rfid(client)
    assert granted.json()["decision"] == "GRANTED"
    assert session_id == granted.json()["session_id"]

    all_logs = client.get("/api/admin/logs", headers=admin_headers).json()
    assert all_logs["total"] >= 2

    denied_only = client.get(
        "/api/admin/logs?result=DENIED&reason=NO_SESSION", headers=admin_headers
    ).json()
    assert denied_only["total"] == 1
    assert denied_only["items"][0]["card_uid"] == "A1B2C3D4"

    granted_only = client.get(
        "/api/admin/logs?result=GRANTED", headers=admin_headers
    ).json()
    assert granted_only["total"] == 1
    assert granted_only["items"][0]["session_id"] == session_id

    by_user = client.get(
        f"/api/admin/logs?user_id={operator_user.user_id}", headers=admin_headers
    ).json()
    assert by_user["total"] >= 2

    limited = client.get("/api/admin/logs?limit=1&offset=1", headers=admin_headers).json()
    assert len(limited["items"]) == 1
    assert limited["limit"] == 1
    assert limited["offset"] == 1

    too_big = client.get("/api/admin/logs?limit=201", headers=admin_headers)
    assert too_big.status_code == 422


def test_admin_headers_helper_and_operator_login(client, operator_user, admin_user):
    headers = login_headers(client, "E001", "operator-password-123")
    resp = client.get("/api/admin/devices", headers=headers)
    assert resp.status_code == 403


def test_user_without_password_cannot_login(client, db):
    make_user(db, employee_id="ENOPW", password=None)
    resp = client.post(
        "/api/admin/login",
        json={"employee_id": "ENOPW", "password": "anything-123"},
    )
    assert resp.status_code == 401
