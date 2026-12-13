"""Hardening pass tests: admin anti-lockout guards, per-request token
DB re-check, FACE_VERIFIED logging/filter, removed /api/face aliases,
and bounded in-memory structures."""

from datetime import timedelta

import pytest

from conftest import BASE_TIME, advance_clock, login_headers, make_user
from database.models import AccessLog
from face_fakes import (
    challenge_frames,
    enroll_ok,
    fake_engine,
    issue_challenge,
    reset_face_state,
    start_session,
    verify,
)
from routes import admin_auth, authentication
from services import clock
from services.liveness import ChallengeStore


@pytest.fixture(autouse=True)
def _reset_face():
    reset_face_state()
    yield
    reset_face_state()


def _second_admin(db):
    return make_user(
        db,
        employee_id="ADMIN2",
        name="Admin Two",
        role="admin",
        password="admin2-password-123",
    )


# ---------------------------------------------------------------------------
# 1a. Anti-lockout guards
# ---------------------------------------------------------------------------


def test_admin_cannot_disable_or_demote_self(client, db, admin_user, admin_headers):
    second = _second_admin(db)
    assert second is not None
    resp = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"status": "disabled"},
        headers=admin_headers,
    )
    assert resp.status_code == 409
    assert resp.json()["detail"] == "CANNOT_DISABLE_SELF"

    resp = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"role": "operator"},
        headers=admin_headers,
    )
    assert resp.status_code == 409
    assert resp.json()["detail"] == "CANNOT_DISABLE_SELF"

    # Renaming self is still allowed.
    ok = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"name": "Admin Renamed"},
        headers=admin_headers,
    )
    assert ok.status_code == 200


def test_last_active_admin_cannot_be_disabled_or_demoted(
    client, db, admin_user, admin_headers
):
    # admin_user is the ONLY active admin in this test.
    resp = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"status": "disabled"},
        headers=admin_headers,
    )
    assert resp.status_code == 409
    assert resp.json()["detail"] == "LAST_ADMIN"

    resp = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"role": "operator"},
        headers=admin_headers,
    )
    assert resp.status_code == 409
    assert resp.json()["detail"] == "LAST_ADMIN"


def test_other_admin_can_disable_admin_until_last_one_remains(
    client, db, admin_user, admin_headers
):
    second = _second_admin(db)
    second_headers = login_headers(client, "ADMIN2", "admin2-password-123")

    # With two active admins, disabling the other admin is allowed.
    resp = client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"status": "disabled"},
        headers=second_headers,
    )
    assert resp.status_code == 200

    # Now `second` is the last active admin and cannot disable self.
    resp = client.patch(
        f"/api/admin/users/{second.user_id}",
        json={"status": "disabled"},
        headers=second_headers,
    )
    assert resp.status_code == 409
    assert resp.json()["detail"] == "LAST_ADMIN"


def test_patch_operator_unaffected(client, db, admin_headers, operator_user):
    resp = client.patch(
        f"/api/admin/users/{operator_user.user_id}",
        json={"status": "disabled"},
        headers=admin_headers,
    )
    assert resp.status_code == 200
    assert resp.json()["status"] == "disabled"
    resp = client.patch(
        f"/api/admin/users/{operator_user.user_id}",
        json={"role": "admin"},
        headers=admin_headers,
    )
    assert resp.status_code == 200
    assert resp.json()["role"] == "admin"


# ---------------------------------------------------------------------------
# 1b. Per-request DB re-check of admin tokens
# ---------------------------------------------------------------------------


def test_disabled_admin_token_loses_access_immediately(
    client, db, admin_user, admin_headers
):
    _second_admin(db)
    second_headers = login_headers(client, "ADMIN2", "admin2-password-123")
    assert client.get("/api/admin/users", headers=admin_headers).status_code == 200

    client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"status": "disabled"},
        headers=second_headers,
    )
    assert client.get("/api/admin/users", headers=admin_headers).status_code == 401


def test_demoted_admin_token_401_but_operator_token_403(
    client, db, admin_user, admin_headers, operator_headers
):
    _second_admin(db)
    second_headers = login_headers(client, "ADMIN2", "admin2-password-123")

    client.patch(
        f"/api/admin/users/{admin_user.user_id}",
        json={"role": "operator"},
        headers=second_headers,
    )
    # Stale admin-claim token -> 401; genuine operator token -> 403.
    assert client.get("/api/admin/users", headers=admin_headers).status_code == 401
    assert (
        client.get("/api/admin/users", headers=operator_headers).status_code == 403
    )


def test_deleted_admin_token_401(client, db, admin_user, admin_headers):
    row = db.query(type(admin_user)).filter_by(user_id=admin_user.user_id).one()
    db.delete(row)
    db.commit()
    assert client.get("/api/admin/users", headers=admin_headers).status_code == 401


# ---------------------------------------------------------------------------
# 1c/1f. FACE_VERIFIED logging/filter and removed aliases
# ---------------------------------------------------------------------------


def test_successful_face_verify_writes_face_verified_log(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    resp = verify(client, session_id, challenge_frames(direction))
    assert resp.json()["passed"] is True

    rows = db.query(AccessLog).filter(AccessLog.result == "FACE_VERIFIED").all()
    assert len(rows) == 1
    assert rows[0].face_result == "PASSED"
    assert rows[0].rfid_result == "NOT_ATTEMPTED"
    assert rows[0].session_id == session_id
    assert rows[0].user_id == operator_user.user_id
    assert rows[0].reason is None

    filtered = client.get(
        "/api/admin/logs?result=FACE_VERIFIED", headers=admin_headers
    )
    assert filtered.status_code == 200
    body = filtered.json()
    assert body["total"] == 1
    assert body["items"][0]["result"] == "FACE_VERIFIED"
    assert body["items"][0]["face_result"] == "PASSED"
    assert body["items"][0]["rfid_result"] == "NOT_ATTEMPTED"

    invalid = client.get("/api/admin/logs?result=BOGUS", headers=admin_headers)
    assert invalid.status_code == 422


def test_face_alias_routes_removed(client, db, operator_user, fake_engine):
    session_id, _ = start_session(client, db, operator_user)
    assert (
        client.post(f"/api/face/challenge/{session_id}").status_code == 404
    )
    assert client.post(f"/api/face/verify/{session_id}").status_code == 404
    # Primary route still exists (fake engine is available).
    primary = client.post(f"/api/auth/{session_id}/face/challenge")
    assert primary.status_code == 200


# ---------------------------------------------------------------------------
# 1g. Bounded in-memory structures
# ---------------------------------------------------------------------------


def test_challenge_store_prunes_expired_and_caps_size():
    store = ChallengeStore(max_size=3)
    t0 = BASE_TIME
    for i in range(5):
        store.issue(f"SESS_{i}", now_dt=t0)
    assert len(store) <= 3

    # Expired entries are pruned on the next issue (injectable clock).
    store.issue("SESS_NEW", now_dt=t0 + timedelta(seconds=31))
    assert store.peek("SESS_0", now_dt=t0 + timedelta(seconds=31)) is None
    assert len(store) == 1

    # peek() on an expired entry removes it.
    store.issue("SESS_X", now_dt=t0)
    assert len(store) == 2
    assert store.peek("SESS_X", now_dt=t0 + timedelta(seconds=31)) is None
    assert len(store) == 1


def test_start_rate_limiter_prunes_and_caps_keys():
    now_dt = BASE_TIME
    for i in range(authentication._MAX_RATE_LIMIT_KEYS + 10):
        assert authentication._rate_limit_allows(f"10.0.0.{i % 250}.{i}", now_dt)
    assert len(authentication._start_timestamps) <= (
        authentication._MAX_RATE_LIMIT_KEYS
    )

    # After the window passes, stale keys are pruned on the next call.
    later = now_dt + timedelta(seconds=61)
    assert authentication._rate_limit_allows("203.0.113.1", later)
    assert list(authentication._start_timestamps) == ["203.0.113.1"]


def test_login_failure_tracker_caps_and_expires(client):
    for i in range(admin_auth._MAX_TRACKED_LOGINS + 5):
        resp = client.post(
            "/api/admin/login",
            json={"employee_id": f"GHOST{i}", "password": "wrong-password"},
        )
        assert resp.status_code == 401
    tracked = (
        set(admin_auth._failed_counts)
        | set(admin_auth._locked_until)
        | set(admin_auth._last_failure_at)
    )
    assert len(tracked) <= admin_auth._MAX_TRACKED_LOGINS

    # Entries older than the TTL are pruned on the next login attempt.
    advance_clock(admin_auth._FAILED_ENTRY_TTL_SECONDS + 1)
    resp = client.post(
        "/api/admin/login",
        json={"employee_id": "GHOST_NEW", "password": "wrong-password"},
    )
    assert resp.status_code == 401
    assert "GHOST0" not in admin_auth._failed_counts
    assert set(admin_auth._failed_counts) <= {"GHOST_NEW"}
    assert clock.now() > BASE_TIME
