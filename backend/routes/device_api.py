"""ESP32 device protocol endpoints (documentation/esp32_protocol.md).

Processing order: validate -> device lookup -> MAC check -> nonce
replay check -> logic. Unknown/disabled device and bad MAC all return
the identical generic 401. Replay returns 409. Neither returns a
signed response. Every RFID outcome returns a signed response and
writes an access_logs row.
"""

import logging
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from config import settings
from database.database import get_db
from database.models import (
    STATUS_ACTIVE,
    AccessLog,
    AuthAttempt,
    Card,
    Device,
    SeenNonce,
    User,
)
from schemas import DeviceHeartbeatRequest, DeviceRfidRequest
from security.authorization import sign_response, verify_mac
from services import clock, device_manager, lockout, session_manager
from services import card_capture

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/device", tags=["device"])

_GENERIC_401 = HTTPException(
    status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized"
)


def _client_ip(request: Request) -> str | None:
    return request.client.host if request.client else None


def _write_access_log(
    db: Session,
    *,
    user_id: str | None,
    device_id: str | None,
    session_id: str | None,
    card_uid: str | None,
    face_result: str,
    rfid_result: str,
    result: str,
    reason: str | None,
    source_ip: str | None,
) -> None:
    db.add(
        AccessLog(
            timestamp=clock.now(),
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            card_uid=card_uid,
            face_result=face_result,
            rfid_result=rfid_result,
            result=result,
            reason=reason,
            source_ip=source_ip,
        )
    )
    db.commit()


def _log_security_event(db: Session, *, device_id: str | None, card_uid: str | None,
                        reason: str, source_ip: str | None,
                        rfid_result: str = "NOT_ATTEMPTED") -> None:
    try:
        _write_access_log(
            db,
            user_id=None,
            device_id=device_id,
            session_id=None,
            card_uid=card_uid,
            face_result="NOT_ATTEMPTED",
            rfid_result=rfid_result,
            result="SECURITY_EVENT",
            reason=reason,
            source_ip=source_ip,
        )
    except Exception:
        db.rollback()


def _purge_old_nonces(db: Session, device_id: str, now_dt) -> None:
    cutoff = clock.to_naive_utc(
        now_dt - timedelta(seconds=settings.nonce_retention_seconds)
    )
    db.query(SeenNonce).filter(
        SeenNonce.device_id == device_id, SeenNonce.seen_at < cutoff
    ).delete(synchronize_session=False)
    db.flush()


def _authenticate_device(
    db: Session,
    *,
    device_id: str,
    nonce: str,
    mac_message: str,
    received_mac: str,
    card_uid: str | None,
    source_ip: str | None,
) -> tuple[Device, str]:
    """Device lookup -> MAC -> nonce replay. Returns (device, secret).

    Raises the identical generic 401 for unknown device, disabled
    device, undecryptable stored secret and bad MAC; 409 on replay.
    The plaintext secret never leaves this flow / is never logged.
    """
    device = db.get(Device, device_id)
    if device is None:
        _log_security_event(
            db, device_id=device_id, card_uid=card_uid,
            reason="UNKNOWN_DEVICE", source_ip=source_ip,
        )
        raise _GENERIC_401
    if device.status != STATUS_ACTIVE:
        _log_security_event(
            db, device_id=device_id, card_uid=card_uid,
            reason="DISABLED_DEVICE", source_ip=source_ip,
        )
        raise _GENERIC_401

    try:
        secret = device_manager.decrypt_device_secret(device)
    except Exception:
        logger.warning("stored device secret cannot be decrypted")
        _log_security_event(
            db, device_id=device_id, card_uid=card_uid,
            reason="SECRET_DECRYPT_FAILED", source_ip=source_ip,
        )
        raise _GENERIC_401

    if not verify_mac(secret, mac_message, received_mac):
        _log_security_event(
            db, device_id=device_id, card_uid=card_uid,
            reason="INVALID_MAC", source_ip=source_ip,
        )
        raise _GENERIC_401

    now_dt = clock.now()
    _purge_old_nonces(db, device_id, now_dt)
    seen = (
        db.query(SeenNonce)
        .filter(SeenNonce.device_id == device_id, SeenNonce.nonce == nonce)
        .first()
    )
    if seen is not None:
        db.commit()
        _log_security_event(
            db, device_id=device_id, card_uid=card_uid,
            reason="NONCE_REPLAY", source_ip=source_ip,
            rfid_result="FAILED" if card_uid is not None else "NOT_ATTEMPTED",
        )
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="Nonce replay"
        )

    db.add(SeenNonce(device_id=device_id, nonce=nonce, seen_at=now_dt))
    db.commit()
    return device, secret


@router.post("/heartbeat")
def heartbeat(
    payload: DeviceHeartbeatRequest,
    request: Request,
    db: Session = Depends(get_db),
) -> dict:
    source_ip = _client_ip(request)
    message = (
        f"HEARTBEAT|{payload.device_id}|{payload.nonce}|{payload.relay_state}"
    )
    device, secret = _authenticate_device(
        db,
        device_id=payload.device_id,
        nonce=payload.nonce,
        mac_message=message,
        received_mac=payload.mac,
        card_uid=None,
        source_ip=source_ip,
    )

    now_dt = clock.now()
    try:
        device_manager.touch_device(db, device, payload.relay_state, source_ip, now_dt)
        session_manager.expire_stale_attempts(db, payload.device_id, now_dt)
        attempt = session_manager.current_face_verified_attempt(
            db, payload.device_id, now_dt
        )
        db.commit()
        decision = "AWAITING_RFID" if attempt is not None else "IDLE"
    except Exception:
        db.rollback()
        logger.warning("heartbeat internal error after device authentication")
        _log_security_event(
            db, device_id=payload.device_id, card_uid=None,
            reason="SERVER_ERROR", source_ip=source_ip,
        )
        return sign_response(
            secret, payload.device_id, payload.nonce,
            "DENIED", "SERVER_ERROR", "", 0,
        )

    return sign_response(
        secret, payload.device_id, payload.nonce, decision, "", "", 0
    )


@router.post("/rfid")
def rfid_scan(
    payload: DeviceRfidRequest,
    request: Request,
    db: Session = Depends(get_db),
) -> dict:
    source_ip = _client_ip(request)
    message = f"RFID|{payload.device_id}|{payload.card_uid}|{payload.nonce}"
    device, secret = _authenticate_device(
        db,
        device_id=payload.device_id,
        nonce=payload.nonce,
        mac_message=message,
        received_mac=payload.mac,
        card_uid=payload.card_uid,
        source_ip=source_ip,
    )

    now_dt = clock.now()
    decision = "DENIED"
    reason = "SERVER_ERROR"
    session_id = ""
    relay_seconds = 0
    log_user_id: str | None = None
    log_session_id: str | None = None
    face_result = "NOT_ATTEMPTED"
    rfid_result = "FAILED"

    try:
        # Lookups used for logging; the decision order below is authoritative.
        card = (
            db.query(Card).filter(Card.card_uid == payload.card_uid).first()
        )
        card_user = db.get(User, card.user_id) if card is not None else None
        if card is not None:
            log_user_id = card.user_id

        verified_attempt = session_manager.current_face_verified_attempt(
            db, payload.device_id, now_dt
        )
        recent_attempt = session_manager.most_recent_attempt(db, payload.device_id)
        just_expired = (
            recent_attempt is not None
            and recent_attempt.status == "EXPIRED"
            and recent_attempt.face_verified_at is not None
        )
        if verified_attempt is not None or just_expired:
            face_result = "PASSED"

        # Card-capture hook
        _cap = card_capture.capture_store.find_waiting_for_device(
            payload.device_id, now_dt
        )
        if _cap is not None:
            _already = (
                db.query(Card)
                .filter(Card.card_uid == payload.card_uid.upper())
                .first()
                is not None
            )
            _captured = card_capture.capture_store.capture(
                _cap.capture_id, payload.card_uid.upper(), _already, now_dt
            )
            if _captured is not None:
                _write_access_log(
                    db,
                    user_id=None,
                    device_id=payload.device_id,
                    session_id=None,
                    card_uid=payload.card_uid.upper(),
                    face_result="NOT_ATTEMPTED",
                    rfid_result="NOT_ATTEMPTED",
                    result="SECURITY_EVENT",
                    reason="CARD_CAPTURE",
                    source_ip=source_ip,
                )
                return sign_response(
                    secret, payload.device_id, payload.nonce,
                    "DENIED", "CARD_CAPTURED", "", 0,
                )

        # Card-capture hook: if an admin capture window is open for this
        # device, swallow the scan for enrollment (never grants access).
        _capture = card_capture.capture_store.find_waiting_for_device(
            payload.device_id, now_dt
        )
        if _capture is not None:
            _already_registered = (
                db.query(Card)
                .filter(Card.card_uid == payload.card_uid.upper())
                .first()
                is not None
            )
            _captured = card_capture.capture_store.capture(
                _capture.capture_id,
                payload.card_uid.upper(),
                _already_registered,
                now_dt,
            )
            if _captured is not None:
                try:
                    _write_access_log(
                        db,
                        user_id=None,
                        device_id=payload.device_id,
                        session_id=None,
                        card_uid=payload.card_uid.upper(),
                        face_result="NOT_ATTEMPTED",
                        rfid_result="NOT_ATTEMPTED",
                        result="SECURITY_EVENT",
                        reason="CARD_CAPTURE",
                        source_ip=source_ip,
                    )
                except Exception:
                    db.rollback()
                return sign_response(
                    secret,
                    payload.device_id,
                    payload.nonce,
                    "DENIED",
                    "CARD_CAPTURED",
                    "",
                    0,
                )

        if lockout.is_locked_out(db, payload.device_id, now_dt):
            # 1. Lockout active for this device.
            reason = "LOCKED_OUT"
        elif card is None:
            # 2. Unknown card (logged with its UID for the admin).
            reason = "UNKNOWN_CARD"
        elif card.status != STATUS_ACTIVE or card_user is None or card_user.status != STATUS_ACTIVE:
            # 3. Disabled card or disabled/missing user.
            reason = "CARD_DISABLED"
        elif verified_attempt is None:
            # 4. No live FACE_VERIFIED session for this device.
            if just_expired:
                reason = "SESSION_EXPIRED"
                log_session_id = recent_attempt.session_id
            else:
                reason = "NO_SESSION"
        elif verified_attempt.user_id != card.user_id:
            # 5. Wrong card for the session user: kill the session.
            reason = "CARD_USER_MISMATCH"
            log_session_id = verified_attempt.session_id
            session_manager.mark_attempt_denied(
                db, verified_attempt.session_id, reason, now_dt
            )
        else:
            # 6. Atomic grant (only consume_for_grant can produce GRANTED).
            if session_manager.consume_for_grant(
                db, verified_attempt.session_id, now_dt
            ):
                decision = "GRANTED"
                reason = ""
                session_id = verified_attempt.session_id
                log_session_id = verified_attempt.session_id
                relay_seconds = settings.relay_seconds_to_send()
                rfid_result = "PASSED"
            else:
                re_read = db.get(AuthAttempt, verified_attempt.session_id)
                log_session_id = verified_attempt.session_id
                if re_read is not None and re_read.status == "EXPIRED":
                    reason = "SESSION_EXPIRED"
                else:
                    reason = "NO_SESSION"
    except Exception:
        db.rollback()
        logger.warning("rfid internal error after device authentication")
        decision = "DENIED"
        reason = "SERVER_ERROR"
        session_id = ""
        relay_seconds = 0
        face_result = "NOT_ATTEMPTED"
        rfid_result = "FAILED"

    try:
        _write_access_log(
            db,
            user_id=log_user_id,
            device_id=payload.device_id,
            session_id=log_session_id,
            card_uid=payload.card_uid,
            face_result=face_result,
            rfid_result=rfid_result,
            result=decision,
            reason=reason if reason else None,
            source_ip=source_ip,
        )
    except Exception:
        db.rollback()
        logger.warning("failed to write access log for rfid outcome")

    return sign_response(
        secret, payload.device_id, payload.nonce,
        decision, reason, session_id, relay_seconds,
    )
