"""Phase 3 limits: frame counts/sizes, config validation, engine 503."""

import pytest
from cryptography.fernet import Fernet
from pydantic import ValidationError

from config import Settings, settings
from face_fakes import (
    enroll,
    enroll_ok,
    fake_engine,
    files_payload,
    front_frames,
    issue_challenge,
    make_frame,
    reset_face_state,
    start_session,
    verify,
)
from services.face_engine import FaceImageError, decode_image


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


def _valid_settings(**overrides):
    kwargs = {
        "jwt_secret": "x" * 40,
        "app_encryption_key": Fernet.generate_key().decode(),
    }
    kwargs.update(overrides)
    return Settings(**kwargs)


def test_config_liveness_off_requires_dev_endpoints():
    with pytest.raises(ValidationError):
        _valid_settings(liveness_mode="off", enable_dev_endpoints=False)
    ok = _valid_settings(liveness_mode="off", enable_dev_endpoints=True)
    assert ok.liveness_mode == "off"


def test_config_turn_threshold_must_exceed_front():
    with pytest.raises(ValidationError):
        _valid_settings(face_turn_min_yaw=0.12, face_front_max_yaw=0.12)
    with pytest.raises(ValidationError):
        _valid_settings(face_match_threshold=2.0)


def test_decode_image_magic_and_size():
    good = make_frame()
    image = decode_image(good, max_bytes=10_000_000, max_dimension=1280)
    assert image.shape[:2] == (480, 480)
    with pytest.raises(FaceImageError) as exc:
        decode_image(b"GIF89a....", max_bytes=10_000_000, max_dimension=1280)
    assert exc.value.reason == "INVALID_IMAGE"
    with pytest.raises(FaceImageError) as exc:
        decode_image(good, max_bytes=10, max_dimension=1280)
    assert exc.value.reason == "FRAME_TOO_LARGE"


def test_verify_too_few_and_too_many_frames(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    few = verify(client, session_id, front_frames(n=1))
    assert few.status_code == 400
    assert few.json()["detail"] == "TOO_FEW_FRAMES"
    many = verify(client, session_id, front_frames(n=7))
    assert many.status_code == 400
    assert many.json()["detail"] == "TOO_MANY_FRAMES"


def test_verify_no_frames(client, db, operator_user, fake_engine):
    session_id, _ = start_session(client, db, operator_user)
    resp = client.post(f"/api/auth/{session_id}/face/verify")
    assert resp.status_code == 400
    assert resp.json()["detail"] == "NO_FRAMES"


def test_verify_invalid_image_400(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    session_id, _ = start_session(client, db, operator_user)
    issue_challenge(client, session_id)
    bad = [b"not-an-image"] * 3
    resp = client.post(
        f"/api/auth/{session_id}/face/verify", files=files_payload(bad)
    )
    assert resp.status_code == 400
    assert resp.json()["detail"] == "INVALID_IMAGE"


def test_verify_oversized_frame_413(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id)
    settings.face_max_frame_bytes = 1000
    session_id, _ = start_session(client, db, operator_user)
    issue_challenge(client, session_id)
    big = [b"\xff\xd8\xff" + b"x" * 2000] * 3
    resp = client.post(
        f"/api/auth/{session_id}/face/verify", files=files_payload(big)
    )
    assert resp.status_code == 413
    assert resp.json()["detail"] == "FRAME_TOO_LARGE"


def test_enroll_too_few_frames_400(
    client, db, admin_headers, operator_user, fake_engine
):
    resp = enroll(client, admin_headers, operator_user.user_id, front_frames(n=2))
    assert resp.status_code == 400
    assert resp.json()["detail"] == "TOO_FEW_FRAMES"


def test_engine_unavailable_503_but_health_ok(
    client, db, admin_headers, operator_user
):
    # No fake_engine fixture: reset_face_state installed the unavailable engine.
    resp = enroll(client, admin_headers, operator_user.user_id, front_frames())
    assert resp.status_code == 503
    assert resp.json()["detail"] == "FACE_ENGINE_UNAVAILABLE"

    session_id, _ = start_session(client, db, operator_user)
    challenge = issue_challenge(client, session_id)
    assert challenge.status_code == 503

    assert client.get("/health").status_code == 200
    assert client.get("/health").json() == {"status": "ok"}
