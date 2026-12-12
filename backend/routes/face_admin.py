"""Admin face enrollment endpoints (Phase 3).

  POST   /api/admin/users/{user_id}/face/enroll  (multipart "frames")
  GET    /api/admin/users/{user_id}/face
  DELETE /api/admin/users/{user_id}/face

Enrollment stores the average of the front-facing frame embeddings,
Fernet-encrypted (raw float32 bytes) in face_templates. Embeddings and
images are never returned or logged. Re-enrollment replaces the old
template in a single transaction; enrolling a face that already matches
another user's template is rejected (409 DUPLICATE_FACE).

Plain ``def`` handler: runs in FastAPI's threadpool; uploads are read
synchronously from ``UploadFile.file`` with the same byte cap as verify.
"""

from __future__ import annotations

import logging

from fastapi import (
    APIRouter,
    Depends,
    File,
    HTTPException,
    Request,
    UploadFile,
    status,
)
from sqlalchemy.orm import Session

from config import settings
from database.database import get_db
from database.models import FaceTemplate, User
from routes.face import (
    collect_frame_uploads,
    get_face_engine,
    iso,
    read_frame_uploads,
    validate_frame_count,
)
from security import crypto
from security.authorization import require_admin
from services import clock
from services.face_engine import (
    FaceEngineUnavailable,
    average_embedding,
    cosine_similarity,
    embedding_from_bytes,
    embedding_to_bytes,
)
from services.face_quality import embeddings_consistent, is_front, process_frames

logger = logging.getLogger(__name__)

router = APIRouter(
    prefix="/api/admin",
    tags=["admin-face"],
    dependencies=[Depends(require_admin)],
)


def _template_response(db: Session, user_id: str) -> dict:
    template = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id == user_id)
        .order_by(FaceTemplate.created_at.desc(), FaceTemplate.id.desc())
        .first()
    )
    return {
        "user_id": user_id,
        "enrolled": template is not None,
        "created_at": iso(template.created_at) if template else None,
    }


@router.post("/users/{user_id}/face/enroll", status_code=status.HTTP_201_CREATED)
@router.post("/users/{user_id}/face", status_code=status.HTTP_201_CREATED)
def enroll_face(
    user_id: str,
    request: Request,
    frames: list[UploadFile] | None = File(default=None),
    frame: UploadFile | None = File(default=None),
    image: UploadFile | None = File(default=None),
    db: Session = Depends(get_db),
) -> dict:
    engine = get_face_engine(request)
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    uploads = collect_frame_uploads(frames, frame, image)
    validate_frame_count(uploads)
    frame_bytes = read_frame_uploads(uploads)

    try:
        processed = process_frames(engine, frame_bytes)
    except FaceEngineUnavailable:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="FACE_ENGINE_UNAVAILABLE",
        )
    if processed.failure is not None:
        code = (
            413
            if processed.failure == "FRAME_TOO_LARGE"
            else status.HTTP_400_BAD_REQUEST
            if processed.hard_failure
            else 422
        )
        raise HTTPException(status_code=code, detail=processed.failure)

    if not all(is_front(face) for face in processed.faces):
        raise HTTPException(
            status_code=422,
            detail="FACE_NOT_FRONT",
        )
    if not embeddings_consistent(processed.embeddings):
        raise HTTPException(
            status_code=422,
            detail="FACE_INCONSISTENT",
        )

    candidate = average_embedding(processed.embeddings)

    # Duplicate-face guard: the same face must not enroll to two users.
    others = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id != user_id)
        .all()
    )
    for other in others:
        try:
            other_embedding = embedding_from_bytes(
                crypto.decrypt_bytes(bytes(other.embedding_encrypted))
            )
        except Exception:
            logger.warning("skipping undecryptable face template during enroll")
            continue
        if cosine_similarity(candidate, other_embedding) >= (
            settings.face_match_threshold
        ):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT, detail="DUPLICATE_FACE"
            )

    now_dt = clock.now()
    db.query(FaceTemplate).filter(FaceTemplate.user_id == user_id).delete(
        synchronize_session=False
    )
    db.add(
        FaceTemplate(
            user_id=user_id,
            embedding_encrypted=crypto.encrypt_bytes(embedding_to_bytes(candidate)),
            created_at=now_dt,
        )
    )
    db.commit()
    return {
        "user_id": user_id,
        "enrolled": True,
        "created_at": iso(now_dt),
    }


@router.get("/users/{user_id}/face")
def get_face_enrollment(user_id: str, db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    return _template_response(db, user_id)


@router.delete("/users/{user_id}/face")
def delete_face_enrollment(user_id: str, db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    deleted = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id == user_id)
        .delete(synchronize_session=False)
    )
    db.commit()
    return {
        "user_id": user_id,
        "enrolled": False,
        "deleted": bool(deleted),
    }
