"""Face detection/recognition engine (OpenCV built-ins only).

Uses YuNet (cv2.FaceDetectorYN) for detection and SFace
(cv2.FaceRecognizerSF) for embeddings. Models live in backend/models/
(git-ignored ONNX files); their SHA-256 hashes are committed in
models/models.lock.json and verified at startup. If a model is missing
or mismatched, load_face_engine() returns an UnavailableFaceEngine so
the rest of the backend keeps running and face endpoints can answer
503 FACE_ENGINE_UNAVAILABLE.

Images and embeddings are never written to disk or logged here.
"""

from __future__ import annotations

import hashlib
import json
import logging
import threading
from dataclasses import dataclass, field
from pathlib import Path
from typing import Protocol

import numpy as np

try:
    import cv2
except Exception:  # pragma: no cover - opencv is a pinned dependency
    cv2 = None  # type: ignore[assignment]

logger = logging.getLogger(__name__)

BACKEND_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = BACKEND_DIR / "models"
LOCK_PATH = MODELS_DIR / "models.lock.json"
DETECTOR_MODEL = "face_detection_yunet_2023mar.onnx"
RECOGNIZER_MODEL = "face_recognition_sface_2021dec.onnx"

_JPEG_MAGIC = b"\xff\xd8\xff"
_PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


class FaceEngineUnavailable(RuntimeError):
    """Raised when no usable face engine (models missing/mismatched)."""


class FaceImageError(ValueError):
    """Image rejected before decoding; ``reason`` is a stable code."""

    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True)
class DetectedFace:
    """One detected face.

    ``box`` is (x, y, width, height); ``landmarks`` holds the five YuNet
    points in image coordinates: right eye, left eye, nose tip, right
    mouth corner, left mouth corner. ``raw`` is the detector row passed
    through to SFace (real engine only; fake engines may leave it None).
    """

    box: tuple[float, float, float, float]
    score: float
    landmarks: tuple[tuple[float, float], ...] = ()
    raw: tuple | None = field(default=None, repr=False)

    @property
    def width_px(self) -> float:
        return float(self.box[2])

    @property
    def height_px(self) -> float:
        return float(self.box[3])


class FaceEngine(Protocol):
    """Injectable engine interface (tests supply a fake implementation)."""

    available: bool

    def detect(self, image_bgr: np.ndarray) -> list[DetectedFace]:
        ...

    def embed(self, image_bgr: np.ndarray, face: DetectedFace) -> np.ndarray:
        """Return an L2-normalised float32 embedding for ``face``."""
        ...


def normalize_embedding(vector) -> np.ndarray:
    arr = np.asarray(vector, dtype=np.float32).reshape(-1)
    norm = float(np.linalg.norm(arr))
    if norm == 0.0 or not np.isfinite(norm):
        raise FaceEngineUnavailable("embedding has zero/non-finite norm")
    return (arr / norm).astype(np.float32)


def cosine_similarity(a, b) -> float:
    va = np.asarray(a, dtype=np.float32).reshape(-1)
    vb = np.asarray(b, dtype=np.float32).reshape(-1)
    if va.shape != vb.shape or va.size == 0:
        return -1.0
    denom = float(np.linalg.norm(va) * np.linalg.norm(vb))
    if denom == 0.0:
        return -1.0
    value = float(np.dot(va, vb) / denom)
    return max(-1.0, min(1.0, value))


def average_embedding(embeddings: list[np.ndarray]) -> np.ndarray:
    if not embeddings:
        raise ValueError("at least one embedding is required")
    mean = np.mean(
        [np.asarray(e, dtype=np.float32).reshape(-1) for e in embeddings], axis=0
    )
    return normalize_embedding(mean)


def embedding_to_bytes(embedding) -> bytes:
    return normalize_embedding(embedding).astype("<f4").tobytes()


def embedding_from_bytes(data: bytes) -> np.ndarray:
    arr = np.frombuffer(bytes(data), dtype="<f4")
    if arr.size == 0:
        raise FaceEngineUnavailable("stored embedding is empty")
    return normalize_embedding(arr)


def decode_image(
    data: bytes, *, max_bytes: int, max_dimension: int
) -> np.ndarray:
    """Decode one uploaded frame to BGR. JPEG/PNG magic only.

    Raises FaceImageError with a stable reason code. Never logs image
    content; oversized frames are rejected before decoding and the
    longest side is downscaled to ``max_dimension`` after decoding.
    """
    if cv2 is None:
        raise FaceEngineUnavailable("OpenCV is not available")
    if len(data) == 0:
        raise FaceImageError("EMPTY_IMAGE")
    if len(data) > max_bytes:
        raise FaceImageError("FRAME_TOO_LARGE")
    if not (data.startswith(_JPEG_MAGIC) or data.startswith(_PNG_MAGIC)):
        raise FaceImageError("INVALID_IMAGE")
    buffer = np.frombuffer(data, dtype=np.uint8)
    image = cv2.imdecode(buffer, cv2.IMREAD_COLOR)
    if image is None:
        raise FaceImageError("INVALID_IMAGE")
    height, width = image.shape[:2]
    longest = max(height, width)
    if longest > max_dimension and longest > 0:
        scale = max_dimension / float(longest)
        new_size = (max(1, round(width * scale)), max(1, round(height * scale)))
        image = cv2.resize(image, new_size, interpolation=cv2.INTER_AREA)
    return image


def _sha256_of_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_model_files(models_dir: Path = MODELS_DIR) -> bool:
    """Check both ONNX files exist and match models.lock.json hashes."""
    try:
        lock = json.loads((models_dir / "models.lock.json").read_text("utf-8"))
    except Exception:
        logger.error("face model lockfile missing/unreadable")
        return False
    for filename in (DETECTOR_MODEL, RECOGNIZER_MODEL):
        path = models_dir / filename
        expected = (lock.get(filename) or {}).get("sha256")
        if not expected or not path.is_file():
            logger.error("face model missing: %s", filename)
            return False
        if _sha256_of_file(path) != expected:
            logger.error("face model SHA-256 mismatch: %s", filename)
            return False
    return True


class UnavailableFaceEngine:
    available = False

    def detect(self, image_bgr: np.ndarray) -> list[DetectedFace]:
        raise FaceEngineUnavailable("face engine unavailable")

    def embed(self, image_bgr: np.ndarray, face: DetectedFace) -> np.ndarray:
        raise FaceEngineUnavailable("face engine unavailable")


class OpenCVFaceEngine:
    """YuNet + SFace. DNN detector/recognizer calls are serialised with
    a lock because the OpenCV objects are shared across requests."""

    available = True

    def __init__(self, detector, recognizer, detect_score: float):
        self._detector = detector
        self._recognizer = recognizer
        self._detect_score = detect_score
        self._lock = threading.Lock()

    def detect(self, image_bgr: np.ndarray) -> list[DetectedFace]:
        if cv2 is None:
            raise FaceEngineUnavailable("OpenCV is not available")
        height, width = image_bgr.shape[:2]
        with self._lock:
            self._detector.setInputSize((int(width), int(height)))
            detected = self._detector.detect(image_bgr)
        # OpenCV bindings return (retval, faces); tolerate a bare array too.
        if isinstance(detected, tuple) and len(detected) == 2:
            rows = detected[1]
        else:
            rows = detected
        if rows is None:
            return []
        results: list[DetectedFace] = []
        for row in np.asarray(rows):
            values = [float(v) for v in row.reshape(-1)]
            if len(values) < 15:
                continue
            # YuNet row layout (15 values): indices 0-3 bbox (x, y, w, h),
            # 4-13 the five landmark (x, y) pairs (right eye, left eye,
            # nose tip, right mouth corner, left mouth corner), 14 score.
            # Coordinates are in the input image's pixel space (the input
            # size is set to the frame size above), so no rescaling.
            landmarks = tuple(
                (values[4 + 2 * i], values[5 + 2 * i]) for i in range(5)
            )
            results.append(
                DetectedFace(
                    box=(values[0], values[1], values[2], values[3]),
                    landmarks=landmarks,
                    score=float(values[14]),
                    raw=tuple(values),
                )
            )
        return results

    def embed(self, image_bgr: np.ndarray, face: DetectedFace) -> np.ndarray:
        if cv2 is None:
            raise FaceEngineUnavailable("OpenCV is not available")
        if face.raw is None:
            raise FaceEngineUnavailable("face has no detector row for SFace")
        face_row = np.asarray(face.raw, dtype=np.float32).reshape(1, -1)
        with self._lock:
            aligned = self._recognizer.alignCrop(image_bgr, face_row)
            feature = self._recognizer.feature(aligned)
        return normalize_embedding(np.asarray(feature, dtype=np.float32))


def load_face_engine(detect_score: float = 0.9) -> FaceEngine:
    """Build the real engine once, or an unavailable engine on any
    model/OpenCV problem (the backend must keep running)."""
    if cv2 is None:
        logger.error("OpenCV unavailable; face engine disabled")
        return UnavailableFaceEngine()
    if not verify_model_files():
        logger.error("face models missing/mismatched; face engine disabled")
        return UnavailableFaceEngine()
    try:
        detector = cv2.FaceDetectorYN_create(
            str(MODELS_DIR / DETECTOR_MODEL), "", (320, 320), detect_score, 0.3
        )
        recognizer = cv2.FaceRecognizerSF_create(
            str(MODELS_DIR / RECOGNIZER_MODEL), ""
        )
    except Exception:
        logger.exception("failed to load OpenCV face models; engine disabled")
        return UnavailableFaceEngine()
    logger.info("face engine loaded (YuNet + SFace)")
    return OpenCVFaceEngine(detector, recognizer, detect_score)
