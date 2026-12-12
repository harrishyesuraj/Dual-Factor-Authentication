"""JWT issuing/verification (PyJWT, HS256)."""

from datetime import timedelta

import jwt

from config import settings
from services.clock import now

_ALGORITHM = "HS256"


def create_access_token(user_id: str, employee_id: str, role: str) -> str:
    issued_at = now()
    payload = {
        "sub": user_id,
        "employee_id": employee_id,
        "role": role,
        "iat": issued_at,
        "exp": issued_at + timedelta(minutes=settings.jwt_expire_minutes),
    }
    return jwt.encode(payload, settings.jwt_secret, algorithm=_ALGORITHM)


def decode_access_token(token: str) -> dict:
    """Verify signature, then check exp against the injectable clock
    (services.clock.now) instead of wall-clock time, so tests that
    freeze/advance the clock stay consistent. Raises PyJWTError."""
    payload = jwt.decode(
        token,
        settings.jwt_secret,
        algorithms=[_ALGORITHM],
        options={"verify_exp": False},
    )
    exp = payload.get("exp")
    if exp is not None and int(exp) < int(now().timestamp()):
        raise jwt.ExpiredSignatureError("Signature has expired")
    return payload
