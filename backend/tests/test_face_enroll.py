"""Phase 3 enrollment: admin-only, duplicate guard, at-rest encryption."""

import pytest

from face_fakes import (
    IDENTITY_A,
    IDENTITY_B,
    FakeFaceEngine,
    challenge_frames,
    enroll,
    enroll_ok,
    fake_engine,
    front_frames,
    issue_challenge,
    make_frame,
    reset_face_state,
    start_session,
    verify,
)
from conftest import make_user
from database.models import FaceTemplate
from security import crypto
from services.face_engine import (
    cosine_similarity,
    decode_image,
    embedding_from_bytes,
    embedding_to_bytes,
)
from config import settings


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


def _fake_embedding(identity):
    engine = FakeFaceEngine()
    image = decode_image(
        make_frame(identity=identity),
        max_bytes=settings.face_max_frame_bytes,
        max_dimension=settings.face_max_dimension,
    )
    return engine.embed(image, engine.detect(image)[0])


def test_enroll_success_and_get(
    client, db, admin_headers, operator_user, fake_engine
):
    resp = enroll_ok(client, admin_headers, operator_user.user_id)
    data = resp.json()
    assert data["enrolled"] is True
    assert data["user_id"] == operator_user.user_id
    assert "embedding" not in resp.text
    got = client.get(
        f"/api/admin/users/{operator_user.user_id}/face", headers=admin_headers
    ).json()
    assert got["enrolled"] is True
    assert got["created_at"] is not None


def test_enroll_admin_only(
    client, db, operator_headers, operator_user, fake_engine
):
    resp = enroll(client, operator_headers, operator_user.user_id, front_frames())
    assert resp.status_code == 403
    resp = enroll(client, {}, operator_user.user_id, front_frames())
    assert resp.status_code == 401


def test_enroll_unknown_user_404(client, admin_headers, fake_engine):
    resp = enroll(client, admin_headers, "USR_MISSING", front_frames())
    assert resp.status_code == 404


def test_duplicate_face_guard(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id, IDENTITY_A)
    other = make_user(db, employee_id="E002", name="Bob Operator")
    resp = enroll(client, admin_headers, other.user_id, front_frames(IDENTITY_A))
    assert resp.status_code == 409
    assert resp.json()["detail"] == "DUPLICATE_FACE"
    # Re-enrolling the same user with the same face is fine (replace).
    again = enroll(client, admin_headers, operator_user.user_id, front_frames())
    assert again.status_code == 201


def test_enroll_replace_then_verify_new_face(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id, IDENTITY_A)
    enroll_ok(client, admin_headers, operator_user.user_id, IDENTITY_B)
    rows = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id == operator_user.user_id)
        .all()
    )
    assert len(rows) == 1
    session_id, _ = start_session(client, db, operator_user)
    direction = issue_challenge(client, session_id).json()["direction"]
    resp = verify(client, session_id, challenge_frames(direction, IDENTITY_B))
    assert resp.json()["passed"] is True


def test_delete_enrollment(client, db, admin_headers, operator_user, fake_engine):
    enroll_ok(client, admin_headers, operator_user.user_id)
    resp = client.delete(
        f"/api/admin/users/{operator_user.user_id}/face", headers=admin_headers
    )
    assert resp.json() == {
        "user_id": operator_user.user_id,
        "enrolled": False,
        "deleted": True,
    }
    got = client.get(
        f"/api/admin/users/{operator_user.user_id}/face", headers=admin_headers
    ).json()
    assert got["enrolled"] is False
    again = client.delete(
        f"/api/admin/users/{operator_user.user_id}/face", headers=admin_headers
    )
    assert again.json()["deleted"] is False


def test_template_encrypted_at_rest(
    client, db, admin_headers, operator_user, fake_engine
):
    enroll_ok(client, admin_headers, operator_user.user_id, IDENTITY_A)
    row = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id == operator_user.user_id)
        .one()
    )
    plaintext = embedding_to_bytes(_fake_embedding(IDENTITY_A))
    assert bytes(row.embedding_encrypted) != plaintext
    decrypted = embedding_from_bytes(crypto.decrypt_bytes(bytes(row.embedding_encrypted)))
    assert cosine_similarity(decrypted, _fake_embedding(IDENTITY_A)) == pytest.approx(1.0)


def test_enroll_rejects_non_front_and_inconsistent(
    client, db, admin_headers, operator_user, fake_engine
):
    turned = [make_frame(yaw=0.5)] + front_frames(n=2)
    resp = enroll(client, admin_headers, operator_user.user_id, turned)
    assert resp.status_code == 422
    assert resp.json()["detail"] == "FACE_NOT_FRONT"

    mixed = front_frames(IDENTITY_A, n=2) + front_frames(IDENTITY_B, n=1)
    resp = enroll(client, admin_headers, operator_user.user_id, mixed)
    assert resp.status_code == 422
    assert resp.json()["detail"] == "FACE_INCONSISTENT"

    blurry = front_frames(sharp=False)
    resp = enroll(client, admin_headers, operator_user.user_id, blurry)
    assert resp.status_code == 422
    assert resp.json()["detail"] == "IMAGE_TOO_BLURRY"
