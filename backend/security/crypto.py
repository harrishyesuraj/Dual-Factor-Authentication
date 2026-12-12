"""Fernet encryption for device secrets (APP_ENCRYPTION_KEY).

Plaintext device secrets are only decrypted inside the device
signing/verifying flow and are never logged.
"""

from cryptography.fernet import Fernet

from config import settings

_fernet: Fernet | None = None


def _get_fernet() -> Fernet:
    global _fernet
    if _fernet is None:
        _fernet = Fernet(settings.app_encryption_key.encode("utf-8"))
    return _fernet


def encrypt_secret(plaintext: str) -> str:
    return _get_fernet().encrypt(plaintext.encode("utf-8")).decode("utf-8")


def decrypt_secret(token: str) -> str:
    return _get_fernet().decrypt(token.encode("utf-8")).decode("utf-8")


def encrypt_bytes(plaintext: bytes) -> bytes:
    """Fernet-encrypt raw bytes (used for face embedding vectors)."""
    return _get_fernet().encrypt(plaintext)


def decrypt_bytes(token: bytes) -> bytes:
    return _get_fernet().decrypt(bytes(token))
