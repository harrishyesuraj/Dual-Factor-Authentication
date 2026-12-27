"""Admin "reset all data" endpoint (testing only, gated by config)."""

from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from config import settings
from database.database import get_db
from database.models import (
    AccessLog,
    AuthAttempt,
    Card,
    Device,
    FaceTemplate,
    SeenNonce,
    User,
    ROLE_ADMIN,
)
from schemas import ResetRequest
from security.authorization import require_admin
from security.passwords import verify_password
from services import clock, liveness
from services.card_capture import reset_capture_store
from routes import authentication, admin_auth

router = APIRouter(
    prefix="/api/admin", tags=["admin-reset"], dependencies=[Depends(require_admin)]
)


@router.post("/reset")
def reset_all(
    payload: ResetRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(require_admin),
) -> dict:
    if not settings.enable_admin_reset:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="RESET_DISABLED"
        )

    # Reuse the admin login failure limiter keyed by the acting admin's
    # employee_id so the password check cannot be brute-forced.
    now_dt = clock.now()
    admin_auth._prune_login_state(now_dt)
    locked_until = clock.normalize(
        admin_auth._locked_until.get(current_user.employee_id)
    )
    if locked_until is not None and now_dt < locked_until:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="INVALID_PASSWORD"
        )

    if not verify_password(current_user.password_hash, payload.password):
        admin_auth._last_failure_at[current_user.employee_id] = now_dt
        count = admin_auth._failed_counts.get(current_user.employee_id, 0) + 1
        if count >= admin_auth._MAX_FAILED_LOGINS:
            admin_auth._locked_until[current_user.employee_id] = now_dt + timedelta(
                seconds=admin_auth._LOCK_SECONDS
            )
            admin_auth._failed_counts[current_user.employee_id] = 0
        else:
            admin_auth._failed_counts[current_user.employee_id] = count
        admin_auth._prune_login_state(now_dt)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="INVALID_PASSWORD"
        )

    # Success: clear any accumulated failures.
    admin_auth._failed_counts.pop(current_user.employee_id, None)
    admin_auth._locked_until.pop(current_user.employee_id, None)
    admin_auth._last_failure_at.pop(current_user.employee_id, None)

    deleted = {
        "users": 0,
        "cards": 0,
        "face_templates": 0,
        "auth_attempts": 0,
        "access_logs": 0,
        "devices": 0,
    }
    try:
        deleted["face_templates"] = db.query(FaceTemplate).delete()
        deleted["cards"] = db.query(Card).delete()
        deleted["auth_attempts"] = db.query(AuthAttempt).delete()
        db.query(SeenNonce).delete()
        if payload.wipe_logs:
            deleted["access_logs"] = db.query(AccessLog).delete()
        deleted["users"] = (
            db.query(User)
            .filter(User.role != ROLE_ADMIN)
            .delete(synchronize_session=False)
        )
        if payload.wipe_devices:
            deleted["devices"] = db.query(Device).delete()
        db.commit()
    except Exception:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="RESET_FAILED",
        )

    # Clear in-memory state (not the acting admin's session/token).
    liveness.reset_challenges()
    reset_capture_store()
    authentication.reset_start_rate_limits()
    admin_auth.reset_login_state()

    kept_admins = db.query(User).filter(User.role == ROLE_ADMIN).count()

    # Audit record (becomes first log row if logs were wiped).
    db.add(
        AccessLog(
            user_id=current_user.user_id,
            device_id=None,
            session_id=None,
            card_uid=None,
            face_result="NOT_ATTEMPTED",
            rfid_result="NOT_ATTEMPTED",
            result="SECURITY_EVENT",
            reason="ADMIN_RESET",
            source_ip=None,
            timestamp=clock.now(),
        )
    )
    db.commit()

    return {
        "deleted": deleted,
        "kept_admins": kept_admins,
    }
