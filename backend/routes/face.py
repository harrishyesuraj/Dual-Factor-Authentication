"""Operator face-verification endpoints (Phase 3).

  POST /api/auth/{session_id}/face/challenge
  POST /api/auth/{session_id}/face/verify   (multipart, field "frames")

A verification *decision* (pass or authentication failure) returns HTTP
200 with a JSON body; protocol/session problems return 404/409/429 and
a missing/mismatched face engine returns 503 FACE_ENGINE_UNAVAILABLE.
Success moves the session only via session_manager.mark_face_verified.
Uploaded images/embeddings are never logged or written to disk.
Endpoints are plain ``def`` handlers, so FastAPI runs them (and the
heavy face work) in its threadpool, never on the event loop. Uploads
are read synchronously from ``UploadFile.file`` capped at
``FACE_MAX_FRAME_BYTES + 1`` bytes.
"""

from __future__ import annotations

import logging
from datetime import timedelta

from fastapi import APIRouter, Depends, File, HTTPException, Request, UploadFile, status
from sqlalchemy.orm import Session

from config import settings
from database.database import get_db
from database.models import STATUS_ACTIVE, AccessLog, AuthAttempt, FaceTemplate, User
from security import crypto
from services import clock, session_manager
from services.face_engine import (
    FaceEngineUnavailable,
    average_embedding,
    cosine_similarity,
    embedding_from_bytes,
)
from services.face_quality import (
    embeddings_consistent,
    is_front,
    process_frames,
    satisfies_turn,
)
from services.liveness import challenge_store

logger = logging.getLogger(__name__)

router = APIRouter(tags=["face"])

# Failures counted toward the per-session attempt cap.
SESSION_COUNTED_REASONS = {
    "NO_FACE_DETECTED",
    "MULTIPLE_FACES",
    "FACE_TOO_UNCERTAIN",
    "FACE_TOO_SMALL",
    "IMAGE_TOO_BLURRY",
    "FACE_INCONSISTENT",
    "FACE_NOT_FRONT",
    "FACE_NOT_ENROLLED",
    "FACE_NOT_RECOGNISED",
    "LIVENESS_FAILED",
    "CHALLENGE_NOT_FOUND",
    "CHALLENGE_EXPIRED",
}

# Failures counted toward the per-user lockout (derived from access_logs).
LOCKOUT_COUNTED_REASONS = {
    "FACE_NOT_RECOGNISED",
    "FACE_INCONSISTENT",
    "FACE_NOT_ENROLLED",
    "LIVENESS_FAILED",
}

def iso(value) -> str | None:
    normalized = clock.normalize(value)
    return normalized.isoformat() if normalized is not None else None


def get_face_engine(request: Request):
    engine = getattr(request.app.state, "face_engine", None)
    if engine is None or not getattr(engine, "available", False):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="FACE_ENGINE_UNAVAILABLE",
        )
    return engine


def collect_frame_uploads(frames, frame, image) -> list[UploadFile]:
    """Combine the accepted upload field names into one ordered list."""
    uploads: list[UploadFile] = []
    if frames:
        uploads.extend(frames)
    if frame is not None:
        uploads.append(frame)
    if image is not None:
        uploads.append(image)
    return uploads


def read_frame_uploads(uploads: list[UploadFile]) -> list[bytes]:
    """Read each upload synchronously, capped at FACE_MAX_FRAME_BYTES+1.

    Raises 413 FRAME_TOO_LARGE as soon as any frame exceeds the cap,
    without reading the rest of that upload into memory.
    """
    cap = settings.face_max_frame_bytes
    frames: list[bytes] = []
    for upload in uploads:
        data = upload.file.read(cap + 1)
        if len(data) > cap:
            raise HTTPException(
                status_code=413,
                detail="FRAME_TOO_LARGE",
            )
        if data:
            frames.append(bytes(data))
    return frames


def validate_frame_count(items) -> None:
    if not items:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="NO_FRAMES"
        )
    if len(items) < 3:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="TOO_FEW_FRAMES"
        )
    if len(items) > settings.face_max_frames:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="TOO_MANY_FRAMES"
        )


def _client_ip(request: Request) -> str | None:
    return request.client.host if request.client else None


def _count_session_failures(db: Session, session_id: str) -> int:
    return (
        db.query(AccessLog)
        .filter(
            AccessLog.session_id == session_id,
            AccessLog.result == "DENIED",
            AccessLog.reason.in_(SESSION_COUNTED_REASONS),
        )
        .count()
    )


def is_face_locked_out(db: Session, user_id: str, now_dt) -> bool:
    """Lockout derived from counted face failures in access_logs.

    >= FACE_MAX_FAILS counted failures within FACE_LOCKOUT_WINDOW_SECONDS
    (ignoring failures at/before the user's last successful face
    verification) lock the user until FACE_LOCKOUT_SECONDS after the
    most recent counted failure.
    """
    last_success = (
        db.query(AuthAttempt.face_verified_at)
        .filter(
            AuthAttempt.user_id == user_id,
            AuthAttempt.face_verified_at.is_not(None),
        )
        .order_by(AuthAttempt.face_verified_at.desc())
        .first()
    )
    since = clock.normalize(last_success[0]) if last_success else None

    window_start = now_dt - timedelta(seconds=settings.face_lockout_window_seconds)
    rows = (
        db.query(AccessLog)
        .filter(
            AccessLog.user_id == user_id,
            AccessLog.result == "DENIED",
            AccessLog.reason.in_(LOCKOUT_COUNTED_REASONS),
        )
        .all()
    )
    recent = []
    for row in rows:
        ts = clock.normalize(row.timestamp)
        if ts is None or ts < window_start:
            continue
        if since is not None and ts <= since:
            continue
        recent.append(ts)
    if len(recent) < settings.face_max_fails:
        return False
    locked_until = max(recent) + timedelta(seconds=settings.face_lockout_seconds)
    return now_dt < locked_until


def _write_failure_log(db, attempt, reason, source_ip, now_dt) -> None:
    db.add(
        AccessLog(
            timestamp=now_dt,
            user_id=attempt.user_id,
            device_id=attempt.device_id,
            session_id=attempt.session_id,
            card_uid=None,
            face_result="FAILED",
            rfid_result="NOT_ATTEMPTED",
            result="DENIED",
            reason=reason,
            source_ip=source_ip,
        )
    )


def _fail_verify(db, attempt, reason, source_ip, now_dt) -> dict:
    """Log a failed verification, enforce the per-session attempt cap,
    and return the (HTTP 200) decision body."""
    prior = _count_session_failures(db, attempt.session_id)
    _write_failure_log(db, attempt, reason, source_ip, now_dt)
    used = prior + 1
    if used >= settings.face_max_attempts_per_session:
        session_manager.mark_face_failed(db, attempt.session_id, reason, now_dt)
    db.commit()
    db.refresh(attempt)
    return {
        "session_id": attempt.session_id,
        "status": attempt.status,
        "passed": False,
        "face_result": "FAILED",
        "reason": reason,
        "attempts_left": max(
            0, settings.face_max_attempts_per_session - used
        ),
        "expires_at": iso(attempt.expires_at),
    }


def _pending_attempt_or_409(db, session_id, now_dt) -> AuthAttempt:
    attempt = session_manager.get_attempt(db, session_id)
    if attempt is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        )
    if session_manager.expire_attempt_if_stale(db, attempt, now_dt):
        db.commit()
        challenge_store.pop_any(session_id)
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="SESSION_EXPIRED"
        )
    if attempt.status != "PENDING_FACE":
        challenge_store.pop_any(session_id)
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="SESSION_NOT_PENDING"
        )
    return attempt


@router.post("/api/auth/{session_id}/face/challenge")
def issue_challenge(
    session_id: str, request: Request, db: Session = Depends(get_db)
) -> dict:
    get_face_engine(request)
    now_dt = clock.now()
    attempt = _pending_attempt_or_409(db, session_id, now_dt)
    user = db.get(User, attempt.user_id)
    if user is None or user.status != STATUS_ACTIVE:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="SESSION_NOT_PENDING"
        )
    if is_face_locked_out(db, attempt.user_id, now_dt):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="FACE_LOCKED_OUT",
        )
    if settings.liveness_mode == "off":
        logger.warning(
            "liveness challenge skipped (LIVENESS_MODE=off) for session %s",
            session_id,
        )
        return {
            "session_id": session_id,
            "mode": "off",
            "direction": None,
            "expires_at": None,
            "ttl_seconds": 0,
        }
    challenge = challenge_store.issue(session_id, now_dt)
    return {
        "session_id": session_id,
        "mode": "challenge",
        "direction": challenge.direction,
        "expires_at": iso(challenge.expires_at),
        "ttl_seconds": settings.face_challenge_ttl_seconds,
    }


@router.post("/api/auth/{session_id}/face/verify")
def verify_face(
    session_id: str,
    request: Request,
    frames: list[UploadFile] | None = File(default=None),
    frame: UploadFile | None = File(default=None),
    image: UploadFile | None = File(default=None),
    db: Session = Depends(get_db),
) -> dict:
    engine = get_face_engine(request)
    now_dt = clock.now()
    attempt = _pending_attempt_or_409(db, session_id, now_dt)
    source_ip = _client_ip(request)

    uploads = collect_frame_uploads(frames, frame, image)
    validate_frame_count(uploads)
    frame_bytes = read_frame_uploads(uploads)

    if is_face_locked_out(db, attempt.user_id, now_dt):
        challenge_store.pop_any(session_id)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="FACE_LOCKED_OUT",
        )

    template = (
        db.query(FaceTemplate)
        .filter(FaceTemplate.user_id == attempt.user_id)
        .order_by(FaceTemplate.created_at.desc(), FaceTemplate.id.desc())
        .first()
    )
    if template is None:
        return _fail_verify(db, attempt, "FACE_NOT_ENROLLED", source_ip, now_dt)

    direction = None
    if settings.liveness_mode == "challenge":
        existing = challenge_store.pop_any(session_id)
        if existing is None:
            return _fail_verify(
                db, attempt, "CHALLENGE_NOT_FOUND", source_ip, now_dt
            )
        if clock.normalize(existing.expires_at) <= now_dt:
            return _fail_verify(
                db, attempt, "CHALLENGE_EXPIRED", source_ip, now_dt
            )
        direction = existing.direction
    else:
        logger.warning(
            "face verify without liveness challenge (LIVENESS_MODE=off) "
            "for session %s",
            session_id,
        )

    try:
        processed = process_frames(engine, frame_bytes)
    except FaceEngineUnavailable:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="FACE_ENGINE_UNAVAILABLE",
        )
    if processed.failure is not None:
        if processed.hard_failure:
            code = (
                413
                if processed.failure == "FRAME_TOO_LARGE"
                else status.HTTP_400_BAD_REQUEST
            )
            raise HTTPException(status_code=code, detail=processed.failure)
        return _fail_verify(db, attempt, processed.failure, source_ip, now_dt)

    if not embeddings_consistent(processed.embeddings):
        return _fail_verify(db, attempt, "FACE_INCONSISTENT", source_ip, now_dt)

    front_embeddings = [
        emb
        for face, emb in zip(processed.faces, processed.embeddings)
        if is_front(face)
    ]
    if not front_embeddings:
        return _fail_verify(db, attempt, "FACE_NOT_FRONT", source_ip, now_dt)

    if direction is not None and not any(
        satisfies_turn(face, direction) for face in processed.faces
    ):
        return _fail_verify(db, attempt, "LIVENESS_FAILED", source_ip, now_dt)

    try:
        stored_embedding = embedding_from_bytes(
            crypto.decrypt_bytes(bytes(template.embedding_encrypted))
        )
    except Exception:
        logger.error("stored face template cannot be decrypted")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="FACE_TEMPLATE_ERROR",
        )

    candidate = average_embedding(front_embeddings)
    score = cosine_similarity(candidate, stored_embedding)
    if score < settings.face_match_threshold:
        return _fail_verify(db, attempt, "FACE_NOT_RECOGNISED", source_ip, now_dt)

    verified = session_manager.mark_face_verified(
        db, session_id, attempt.user_id, now_dt
    )
    if verified is None:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="SESSION_NOT_PENDING"
        )
    db.add(
        AccessLog(
            timestamp=now_dt,
            user_id=attempt.user_id,
            device_id=attempt.device_id,
            session_id=attempt.session_id,
            card_uid=None,
            face_result="PASSED",
            rfid_result="NOT_ATTEMPTED",
            result="FACE_VERIFIED",
            reason=None,
            source_ip=source_ip,
        )
    )
    db.commit()
    return {
        "session_id": verified.session_id,
        "status": verified.status,
        "passed": True,
        "face_result": "PASSED",
        "reason": "",
        "attempts_left": settings.face_max_attempts_per_session,
        "expires_at": iso(verified.expires_at),
    }
