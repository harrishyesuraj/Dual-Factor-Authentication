"""ESP32 protocol MAC helpers and the admin authorization dependency.

Protocol: HMAC-SHA256, key = UTF-8 bytes of the device secret string,
lowercase hex, fields joined with "|". See documentation/esp32_protocol.md.
"""

import hashlib
import hmac as hmac_module

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import User
from security.tokens import decode_access_token


def compute_mac(secret: str, message: str) -> str:
    return hmac_module.new(
        secret.encode("utf-8"), message.encode("utf-8"), hashlib.sha256
    ).hexdigest()


def verify_mac(secret: str, message: str, mac: str | None) -> bool:
    if not mac:
        return False
    return hmac_module.compare_digest(compute_mac(secret, message), mac)


def response_mac_message(
    device_id: str,
    nonce: str,
    decision: str,
    reason: str,
    session_id: str,
    relay_seconds: int,
) -> str:
    return "|".join(
        [
            "RESP",
            device_id,
            nonce,
            decision,
            reason,
            session_id,
            str(relay_seconds),
        ]
    )


def sign_response(
    secret: str,
    device_id: str,
    nonce: str,
    decision: str,
    reason: str,
    session_id: str,
    relay_seconds: int,
) -> dict:
    """Return the full signed response JSON (including "mac")."""
    message = response_mac_message(
        device_id, nonce, decision, reason, session_id, relay_seconds
    )
    return {
        "device_id": device_id,
        "nonce": nonce,
        "decision": decision,
        "reason": reason,
        "session_id": session_id,
        "relay_seconds": relay_seconds,
        "mac": compute_mac(secret, message),
    }


# ---------------------------------------------------------------------------
# Admin authorization. The user row is re-loaded from the DB on every
# request (get_current_user), so disabling/demoting/deleting an account
# takes effect immediately, not at token expiry:
#   no/invalid token or unknown user -> 401
#   disabled account                 -> 401 (token no longer valid)
#   admin-claim token whose DB role is no longer admin -> 401 (stale)
#   genuine operator token           -> 403 (authenticated, not admin)
# ---------------------------------------------------------------------------

_bearer_scheme = HTTPBearer(auto_error=False)


def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer_scheme),
    db: Session = Depends(get_db),
) -> User:
    if credentials is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
        )
    try:
        payload = decode_access_token(credentials.credentials)
    except Exception:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
        )
    user_id = payload.get("sub")
    user = db.get(User, user_id) if user_id else None
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
        )
    return user


def require_admin(
    current_user: User = Depends(get_current_user),
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer_scheme),
) -> User:
    if current_user.status != "active":
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
        )
    if current_user.role != "admin":
        token_role = None
        if credentials is not None:
            try:
                token_role = decode_access_token(credentials.credentials).get("role")
            except Exception:
                token_role = None
        if token_role == "admin":
            # Token was issued to an admin who has since been demoted:
            # the stale admin token is invalid, not merely forbidden.
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
            )
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden"
        )
    return current_user
