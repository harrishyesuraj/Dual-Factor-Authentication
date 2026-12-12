"""Admin/operator login (POST /api/admin/login -> JWT).

5 failed logins per employee_id lock login for 60 seconds. Failures
always return the same generic 401 body.
"""

from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import STATUS_ACTIVE, User
from schemas import LoginRequest
from security.passwords import verify_password
from security.tokens import create_access_token
from services import clock

router = APIRouter(prefix="/api/admin", tags=["admin-auth"])

_MAX_FAILED_LOGINS = 5
_LOCK_SECONDS = 60
_failed_counts: dict[str, int] = {}
_locked_until: dict[str, object] = {}


def reset_login_state() -> None:
    _failed_counts.clear()
    _locked_until.clear()


def _generic_failure() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid credentials"
    )


@router.post("/login")
def login(payload: LoginRequest, db: Session = Depends(get_db)) -> dict:
    now_dt = clock.now()
    locked_until = clock.normalize(_locked_until.get(payload.employee_id))
    if locked_until is not None and now_dt < locked_until:
        raise _generic_failure()

    user = (
        db.query(User).filter(User.employee_id == payload.employee_id).first()
    )
    ok = (
        user is not None
        and user.status == STATUS_ACTIVE
        and verify_password(user.password_hash, payload.password)
    )
    if not ok:
        count = _failed_counts.get(payload.employee_id, 0) + 1
        if count >= _MAX_FAILED_LOGINS:
            _locked_until[payload.employee_id] = now_dt + timedelta(
                seconds=_LOCK_SECONDS
            )
            _failed_counts[payload.employee_id] = 0
        else:
            _failed_counts[payload.employee_id] = count
        raise _generic_failure()

    _failed_counts.pop(payload.employee_id, None)
    _locked_until.pop(payload.employee_id, None)
    token = create_access_token(user.user_id, user.employee_id, user.role)
    return {
        "access_token": token,
        "token_type": "bearer",
        "user_id": user.user_id,
        "role": user.role,
    }
