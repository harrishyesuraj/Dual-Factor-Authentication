"""SQLAlchemy models. Timestamps are set explicitly via services.clock
in the service/route layer (and default to clock.now() here)."""

from sqlalchemy import (
    BLOB,
    Column,
    DateTime,
    ForeignKey,
    Integer,
    String,
    UniqueConstraint,
)

from database.database import Base
from services.clock import now as clock_now

# Role / status vocabularies (stored as plain strings).
ROLE_ADMIN = "admin"
ROLE_OPERATOR = "operator"
STATUS_ACTIVE = "active"
STATUS_DISABLED = "disabled"

# auth_attempts.status values.
ATTEMPT_PENDING_FACE = "PENDING_FACE"
ATTEMPT_FACE_VERIFIED = "FACE_VERIFIED"
ATTEMPT_GRANTED = "GRANTED"
ATTEMPT_DENIED = "DENIED"
ATTEMPT_EXPIRED = "EXPIRED"
ATTEMPT_CANCELLED = "CANCELLED"
OPEN_ATTEMPT_STATUSES = (ATTEMPT_PENDING_FACE, ATTEMPT_FACE_VERIFIED)


class User(Base):
    __tablename__ = "users"

    user_id = Column(String, primary_key=True)  # "USR_" + 8 hex
    employee_id = Column(String, unique=True, index=True, nullable=False)
    name = Column(String, nullable=False)
    role = Column(String, nullable=False)  # admin | operator
    status = Column(String, nullable=False, default=STATUS_ACTIVE)
    password_hash = Column(String, nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=clock_now)


class Card(Base):
    __tablename__ = "cards"

    card_id = Column(String, primary_key=True)
    user_id = Column(String, ForeignKey("users.user_id"), nullable=False, index=True)
    card_uid = Column(String, unique=True, index=True, nullable=False)
    status = Column(String, nullable=False, default=STATUS_ACTIVE)
    created_at = Column(DateTime(timezone=True), nullable=False, default=clock_now)


class Device(Base):
    __tablename__ = "devices"

    device_id = Column(String, primary_key=True)
    name = Column(String, nullable=False)
    secret_encrypted = Column(String, nullable=False)  # Fernet token, never returned after creation
    status = Column(String, nullable=False, default=STATUS_ACTIVE)
    last_seen = Column(DateTime(timezone=True), nullable=True)
    last_relay_state = Column(String, nullable=True)
    last_ip = Column(String, nullable=True)


class FaceTemplate(Base):
    __tablename__ = "face_templates"

    # Table only in Phase 2; unused until Phase 3.
    id = Column(Integer, primary_key=True, autoincrement=True)
    user_id = Column(String, ForeignKey("users.user_id"), nullable=False, index=True)
    embedding_encrypted = Column(BLOB, nullable=False)
    created_at = Column(DateTime(timezone=True), nullable=False, default=clock_now)


class AuthAttempt(Base):
    __tablename__ = "auth_attempts"

    session_id = Column(String, primary_key=True)  # "AUTH_" + 16 hex uppercase
    user_id = Column(String, ForeignKey("users.user_id"), nullable=False, index=True)
    device_id = Column(String, ForeignKey("devices.device_id"), nullable=False, index=True)
    status = Column(String, nullable=False, default=ATTEMPT_PENDING_FACE, index=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=clock_now)
    face_verified_at = Column(DateTime(timezone=True), nullable=True)
    expires_at = Column(DateTime(timezone=True), nullable=False)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    failure_reason = Column(String, nullable=True)


class AccessLog(Base):
    __tablename__ = "access_logs"

    id = Column(Integer, primary_key=True, autoincrement=True)
    timestamp = Column(DateTime(timezone=True), nullable=False, default=clock_now, index=True)
    user_id = Column(String, nullable=True, index=True)
    device_id = Column(String, nullable=True, index=True)
    session_id = Column(String, nullable=True)
    card_uid = Column(String, nullable=True)
    face_result = Column(String, nullable=False)  # PASSED | FAILED | NOT_ATTEMPTED
    rfid_result = Column(String, nullable=False)  # PASSED | FAILED | NOT_ATTEMPTED
    result = Column(String, nullable=False, index=True)  # GRANTED | DENIED | SECURITY_EVENT | FACE_VERIFIED
    reason = Column(String, nullable=True)
    source_ip = Column(String, nullable=True)


class SeenNonce(Base):
    __tablename__ = "seen_nonces"
    __table_args__ = (UniqueConstraint("device_id", "nonce"),)

    id = Column(Integer, primary_key=True, autoincrement=True)
    device_id = Column(String, nullable=False, index=True)
    nonce = Column(String, nullable=False)
    seen_at = Column(DateTime(timezone=True), nullable=False, default=clock_now)
