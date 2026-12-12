"""Development-only endpoints.

REMOVE OR KEEP DISABLED IN PRODUCTION
This router is registered only when ENABLE_DEV_ENDPOINTS=true
(see main.py); otherwise these paths return 404.
"""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from services import clock, session_manager

router = APIRouter(tags=["dev"])


@router.post("/api/dev/simulate-face-pass/{session_id}")
def simulate_face_pass(session_id: str, db: Session = Depends(get_db)) -> dict:
    attempt = session_manager.get_attempt(db, session_id)
    if attempt is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        )
    user_id = attempt.user_id
    verified = session_manager.mark_face_verified(db, session_id, user_id, clock.now())
    db.commit()
    if verified is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Session cannot be face-verified",
        )
    expires = clock.normalize(verified.expires_at)
    return {
        "session_id": verified.session_id,
        "status": verified.status,
        "expires_at": expires.isoformat() if expires else None,
    }
