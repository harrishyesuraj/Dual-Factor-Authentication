"""Pydantic request schemas (validation per documentation/esp32_protocol.md)."""

from typing import Literal

from pydantic import BaseModel, Field, field_validator

DEVICE_ID_PATTERN = r"^[A-Za-z0-9_-]{1,32}$"
NONCE_PATTERN = r"^[0-9a-f]{32}$"
CARD_UID_PATTERN = r"^([0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$"
MAC_PATTERN = r"^[0-9a-f]{64}$"


class DeviceHeartbeatRequest(BaseModel):
    device_id: str = Field(pattern=DEVICE_ID_PATTERN)
    nonce: str = Field(pattern=NONCE_PATTERN)
    relay_state: Literal["ON", "OFF"]
    mac: str = Field(pattern=MAC_PATTERN)


class DeviceRfidRequest(BaseModel):
    device_id: str = Field(pattern=DEVICE_ID_PATTERN)
    card_uid: str = Field(pattern=CARD_UID_PATTERN)
    nonce: str = Field(pattern=NONCE_PATTERN)
    mac: str = Field(pattern=MAC_PATTERN)


class StartAuthRequest(BaseModel):
    employee_id: str = Field(min_length=1, max_length=64)
    device_id: str = Field(pattern=DEVICE_ID_PATTERN)


class LoginRequest(BaseModel):
    employee_id: str = Field(min_length=1, max_length=64)
    password: str = Field(min_length=1)


class UserCreateRequest(BaseModel):
    employee_id: str = Field(min_length=1, max_length=64)
    name: str = Field(min_length=1, max_length=128)
    role: Literal["admin", "operator"]
    # Optional: a user without a password cannot log in (Phase 3 account
    # flows are out of scope). Minimum 8 chars when provided.
    password: str | None = Field(default=None, min_length=8)


class UserPatchRequest(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=128)
    status: Literal["active", "disabled"] | None = None
    # Role changes are guarded in routes/users.py (self-lockout and
    # last-active-admin protections return 409).
    role: Literal["admin", "operator"] | None = None


class CardCreateRequest(BaseModel):
    card_uid: str = Field(pattern=CARD_UID_PATTERN)


class CardPatchRequest(BaseModel):
    status: Literal["active", "disabled"]

class ResetRequest(BaseModel):
    confirm_phrase: str
    password: str
    wipe_logs: bool = True
    wipe_devices: bool = False

    model_config = {"extra": "forbid"}

    @field_validator("confirm_phrase")
    @classmethod
    def _phrase_exact(cls, value: str) -> str:
        if value != "DELETE EVERYTHING":
            raise ValueError("confirm_phrase must equal 'DELETE EVERYTHING'")
        return value


class DeviceCreateRequest(BaseModel):
    device_id: str = Field(pattern=DEVICE_ID_PATTERN)
    name: str = Field(min_length=1, max_length=128)


class DevicePatchRequest(BaseModel):
    status: Literal["active", "disabled"]
