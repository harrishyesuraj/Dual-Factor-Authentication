"""Application settings loaded from the environment / .env file.

The app refuses to start if JWT_SECRET is missing/short or
APP_ENCRYPTION_KEY is missing/not a valid Fernet key.
"""

from typing import Literal

from cryptography.fernet import Fernet
from pydantic import field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env", env_file_encoding="utf-8", extra="ignore"
    )

    # Required secrets (no defaults: the app must refuse to start without them).
    jwt_secret: str
    app_encryption_key: str

    database_url: str = "sqlite:///./access.db"
    face_pending_ttl_seconds: int = 60
    session_ttl_seconds: int = 45
    relay_seconds: int = 5
    max_relay_seconds: int = 10
    max_failed_attempts: int = 5
    lockout_window_seconds: int = 300
    lockout_seconds: int = 60
    nonce_retention_seconds: int = 600
    jwt_expire_minutes: int = 60
    enable_dev_endpoints: bool = False
    enable_admin_reset: bool = False

    # Face verification (Phase 3). Thresholds are starting values to be
    # calibrated with tools/evaluate_face.py on real data.
    face_match_threshold: float = 0.45
    face_consistency_threshold: float = 0.30
    face_detect_score: float = 0.9
    face_min_face_px: int = 120
    face_min_sharpness: float = 60.0
    face_front_max_yaw: float = 0.12
    face_turn_min_yaw: float = 0.30
    face_challenge_ttl_seconds: int = 30
    face_max_attempts_per_session: int = 3
    face_max_fails: int = 5
    face_lockout_window_seconds: int = 300
    face_lockout_seconds: int = 60
    face_max_frame_bytes: int = 1500000
    face_max_frames: int = 6
    face_max_dimension: int = 1280
    liveness_mode: Literal["challenge", "off"] = "challenge"
    card_capture_ttl_seconds: int = 30
    @field_validator("jwt_secret")
    @classmethod
    def _jwt_secret_long_enough(cls, value: str) -> str:
        if len(value) < 32:
            raise ValueError("JWT_SECRET must be at least 32 characters")
        return value

    @field_validator("app_encryption_key")
    @classmethod
    def _encryption_key_is_fernet(cls, value: str) -> str:
        try:
            Fernet(value.encode("utf-8"))
        except Exception as exc:  # invalid token / bad base64 / wrong length
            raise ValueError(
                "APP_ENCRYPTION_KEY must be a valid Fernet key"
            ) from exc
        return value

    @model_validator(mode="after")
    def _validate_face_config(self) -> "Settings":
        if not (-1.0 <= self.face_match_threshold <= 1.0):
            raise ValueError("FACE_MATCH_THRESHOLD must be in [-1, 1]")
        if not (-1.0 <= self.face_consistency_threshold <= 1.0):
            raise ValueError("FACE_CONSISTENCY_THRESHOLD must be in [-1, 1]")
        if not (0.0 <= self.face_detect_score <= 1.0):
            raise ValueError("FACE_DETECT_SCORE must be in [0, 1]")
        if self.face_min_face_px < 1:
            raise ValueError("FACE_MIN_FACE_PX must be >= 1")
        if self.face_min_sharpness < 0:
            raise ValueError("FACE_MIN_SHARPNESS must be >= 0")
        if self.face_front_max_yaw < 0 or self.face_turn_min_yaw < 0:
            raise ValueError("face yaw thresholds must be >= 0")
        if not self.face_turn_min_yaw > self.face_front_max_yaw:
            raise ValueError(
                "FACE_TURN_MIN_YAW must be > FACE_FRONT_MAX_YAW"
            )
        if self.face_challenge_ttl_seconds < 1:
            raise ValueError("FACE_CHALLENGE_TTL_SECONDS must be >= 1")
        if self.face_max_attempts_per_session < 1:
            raise ValueError("FACE_MAX_ATTEMPTS_PER_SESSION must be >= 1")
        if self.face_max_fails < 1:
            raise ValueError("FACE_MAX_FAILS must be >= 1")
        if self.face_lockout_window_seconds < 1:
            raise ValueError("FACE_LOCKOUT_WINDOW_SECONDS must be >= 1")
        if self.face_lockout_seconds < 0:
            raise ValueError("FACE_LOCKOUT_SECONDS must be >= 0")
        if self.face_max_frame_bytes < 1:
            raise ValueError("FACE_MAX_FRAME_BYTES must be >= 1")
        if self.face_max_frames < 3:
            raise ValueError("FACE_MAX_FRAMES must be >= 3")
        if self.face_max_dimension < 1:
            raise ValueError("FACE_MAX_DIMENSION must be >= 1")
        if self.card_capture_ttl_seconds < 10 or self.card_capture_ttl_seconds > 120:
            raise ValueError("CARD_CAPTURE_TTL_SECONDS must be in [10, 120]")
        if self.liveness_mode == "off" and not self.enable_dev_endpoints:
            raise ValueError(
                "LIVENESS_MODE=off requires ENABLE_DEV_ENDPOINTS=true"
            )
        return self

    def relay_seconds_to_send(self) -> int:
        """Relay seconds sent to a device: never above the firmware cap of 10."""
        return max(
            0,
            min(self.relay_seconds, self.max_relay_seconds, 10),
        )


settings = Settings()
