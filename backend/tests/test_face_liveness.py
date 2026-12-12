"""Phase 3 liveness: challenge issue/expiry/single-use/failure rules."""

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
    turn_yaw,
    verify,
)
from conftest import advance_clock


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


def _setup(client, db, admin_headers, operator_user):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    return session_id


def test_challenge_issue_shape(client, db, admin_headers, operator_user, fake_engine):
    session_id = _setup(client, db, admin_headers, operator_user)
    resp = issue_challenge(client, session_id)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["direction"] in ("TURN_LEFT", "TURN_RIGHT")
    assert data["mode"] == "challenge"
    assert data["expires_at"] is not None
    assert data["ttl_seconds"] == 30


def test_verify_without_challenge_fails(
    client, db, admin_headers, operator_user, fake_engine
):
    session_id = _setup(client, db, admin_headers, operator_user)
    resp = verify(client, session_id, challenge_frames("TURN_LEFT"))
    assert resp.status_code == 200
    data = resp.json()
    assert data["passed"] is False
    assert data["reason"] == "CHALLENGE_NOT_FOUND"
    assert data["status"] == "PENDING_FACE"


def test_wrong_turn_direction_liveness_failed(
    client, db, admin_headers, operator_user, fake_engine
):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    wrong = "TURN_RIGHT" if direction == "TURN_LEFT" else "TURN_LEFT"
    resp = verify(client, session_id, challenge_frames(wrong))
    assert resp.json()["reason"] == "LIVENESS_FAILED"


def test_correct_turn_passes(client, db, admin_headers, operator_user, fake_engine):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    resp = verify(client, session_id, challenge_frames(direction))
    data = resp.json()
    assert data["passed"] is True, data
    assert data["status"] == "FACE_VERIFIED"


def test_challenge_expires(client, db, admin_headers, operator_user, fake_engine):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    advance_clock(31)
    resp = verify(client, session_id, challenge_frames(direction))
    assert resp.json()["reason"] == "CHALLENGE_EXPIRED"


def test_challenge_single_use(client, db, admin_headers, operator_user, fake_engine):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    first = verify(client, session_id, challenge_frames(direction, IDENTITY_B))
    assert first.json()["reason"] == "FACE_NOT_RECOGNISED"
    second = verify(client, session_id, challenge_frames(direction))
    assert second.json()["reason"] == "CHALLENGE_NOT_FOUND"


def test_no_front_frame_rejected(
    client, db, admin_headers, operator_user, fake_engine
):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    frames = [make_frame(yaw=turn_yaw(direction)) for _ in range(3)]
    resp = verify(client, session_id, frames)
    assert resp.json()["reason"] == "FACE_NOT_FRONT"


def test_inconsistent_frames_rejected(
    client, db, admin_headers, operator_user, fake_engine
):
    session_id = _setup(client, db, admin_headers, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    frames = [
        make_frame(identity=IDENTITY_A),
        make_frame(identity=IDENTITY_A),
        make_frame(identity=IDENTITY_B, yaw=turn_yaw(direction)),
    ]
    resp = verify(client, session_id, frames)
    assert resp.json()["reason"] == "FACE_INCONSISTENT"


def test_liveness_off_allows_front_only(
    client, db, admin_headers, operator_user, fake_engine
):
    from config import settings

    settings.liveness_mode = "off"
    session_id = _setup(client, db, admin_headers, operator_user)
    challenge = issue_challenge(client, session_id).json()
    assert challenge["mode"] == "off"
    assert challenge["direction"] is None
    frames = [make_frame(identity=IDENTITY_A) for _ in range(3)]
    resp = verify(client, session_id, frames)
    assert resp.json()["passed"] is True, resp.json()
