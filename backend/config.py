"""Application settings loaded from the environment / .env file.

The app refuses to start if JWT_SECRET is missing/short or
APP_ENCRYPTION_KEY is missing/not a valid Fernet key.
"""

from cryptography.fernet import Fernet
from pydantic import field_validator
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

    def relay_seconds_to_send(self) -> int:
        """Relay seconds sent to a device: never above the firmware cap of 10."""
        return max(
            0,
            min(self.relay_seconds, self.max_relay_seconds, 10),
        )


settings = Settings()
