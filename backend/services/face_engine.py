"""Face verification interface.

Phase 3 implements verify(); Phase 2 only defines the interface so the
session flow can call it later. Calling it now raises NotImplementedError.
"""

from dataclasses import dataclass


@dataclass
class FaceResult:
    passed: bool
    reason: str | None = None


def verify(user_id: str, image_bytes: bytes) -> FaceResult:
    # Phase 3 implements face verification here.
    raise NotImplementedError("face verification is implemented in Phase 3")
