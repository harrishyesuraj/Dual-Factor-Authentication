"""Phase 3 session flow: verify outcomes, attempt cap, lockout."""

import pytest

from face_fakes import (
    IDENTITY_A,
    IDENTITY_B,
    challenge_frames,
    enroll_ok,
    fake_engine,
    issue_challenge,
    make_frame,
    reset_face_state,
    start_session,
    verify,
)


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


def _wrong_attempt(client, session_id):
    direction = issue_challenge(client, session_id).json()["direction"]
    return verify(client, session_id, challenge_frames(direction, IDENTITY_B))


def test_happy_path_to_face_verified(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    resp = verify(client, session_id, challenge_frames(direction))
    data = resp.json()
    assert data["passed"] is True
    assert data["face_result"] == "PASSED"
    status = client.get(f"/api/auth/{session_id}/status").json()
    assert status["status"] == "FACE_VERIFIED"
    assert status["face_result"] == "PASSED"
    again = issue_challenge(client, session_id)
    assert again.status_code == 409


def test_wrong_identity_counts_attempt(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    data = _wrong_attempt(client, session_id).json()
    assert data["reason"] == "FACE_NOT_RECOGNISED"
    assert data["status"] == "PENDING_FACE"
    assert data["attempts_left"] == 2


def test_attempt_cap_denies_session(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    last = None
    for _ in range(3):
        last = _wrong_attempt(client, session_id).json()
    assert last["status"] == "DENIED"
    assert last["attempts_left"] == 0
    status = client.get(f"/api/auth/{session_id}/status").json()
    assert status["status"] == "DENIED"
    assert status["face_result"] == "FAILED"
    assert status["reason"] == "FACE_NOT_RECOGNISED"


def test_lockout_after_five_counted_failures(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    _, device = start_session(client, db, operator_user)
    for _ in range(5):
        session_id, _ = start_session(client, db, operator_user, device)
        _wrong_attempt(client, session_id)
    locked_session, _ = start_session(client, db, operator_user, device)
    challenge = issue_challenge(client, locked_session)
    assert challenge.status_code == 429
    assert challenge.json()["detail"] == "FACE_LOCKED_OUT"
    resp = verify(client, locked_session, challenge_frames("TURN_LEFT"))
    assert resp.status_code == 429


def test_verify_quality_failures_via_api(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    frames = challenge_frames(direction)
    frames[0] = make_frame(count=2)
    assert verify(client, session_id, frames).json()["reason"] == "MULTIPLE_FACES"

    direction = issue_challenge(client, session_id).json()["direction"]
    frames = challenge_frames(direction)
    frames[0] = make_frame(sharp=False)
    assert verify(client, session_id, frames).json()["reason"] == "IMAGE_TOO_BLURRY"


def test_not_enrolled_user_fails(
    client, db, operator_user, fake_engine
):
    session_id, _ = start_session(client, db, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    resp = verify(client, session_id, challenge_frames(direction))
    assert resp.json()["reason"] == "FACE_NOT_ENROLLED"


def test_missing_session_404(client, db, operator_user, fake_engine):
    assert issue_challenge(client, "AUTH_MISSING").status_code == 404
    resp = verify(client, "AUTH_MISSING", challenge_frames("TURN_LEFT"))
    assert resp.status_code == 404
