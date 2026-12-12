"""Admin user management. No hard delete: disable instead."""

import secrets as secrets_module

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import User
from schemas import UserCreateRequest, UserPatchRequest
from security.authorization import require_admin
from security.passwords import hash_password
from services import clock

router = APIRouter(
    prefix="/api/admin", tags=["admin-users"], dependencies=[Depends(require_admin)]
)


def _user_dict(user: User) -> dict:
    created = clock.normalize(user.created_at)
    return {
        "user_id": user.user_id,
        "employee_id": user.employee_id,
        "name": user.name,
        "role": user.role,
        "status": user.status,
        "created_at": created.isoformat() if created else None,
    }


@router.post("/users", status_code=status.HTTP_201_CREATED)
def create_user(
    payload: UserCreateRequest, db: Session = Depends(get_db)
) -> dict:
    existing = (
        db.query(User).filter(User.employee_id == payload.employee_id).first()
    )
    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="Employee already exists"
        )
    user = User(
        user_id="USR_" + secrets_module.token_hex(4).upper(),
        employee_id=payload.employee_id,
        name=payload.name,
        role=payload.role,
        status="active",
        password_hash=hash_password(payload.password) if payload.password else None,
        created_at=clock.now(),
    )
    db.add(user)
    db.commit()
    return _user_dict(user)


@router.get("/users")
def list_users(db: Session = Depends(get_db)) -> dict:
    users = db.query(User).order_by(User.created_at.asc(), User.user_id.asc()).all()
    return {"items": [_user_dict(u) for u in users], "total": len(users)}


@router.get("/users/{user_id}")
def get_user(user_id: str, db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    return _user_dict(user)


@router.patch("/users/{user_id}")
def patch_user(
    user_id: str, payload: UserPatchRequest, db: Session = Depends(get_db)
) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    if payload.name is not None:
        user.name = payload.name
    if payload.status is not None:
        user.status = payload.status
    db.commit()
    return _user_dict(user)
