"""Face quality gate: exactly one qualified face per frame.

Checks (first failure wins): a face was detected, exactly one face,
detector score, minimum box width, and sharpness (variance of the
Laplacian over the face crop). Also computes the yaw ratio used by the
liveness challenge and embedding-consistency checks across frames.

Yaw definition (unmirrored image, YuNet landmark order):
left/right eye are landmarks 0/1, nose tip is landmark 2.
``yaw_ratio = (nose_x - eye_mid_x) / inter_eye_distance``.
Positive yaw means the nose moved toward image-right, i.e. the person
turned toward their own LEFT.
"""

from __future__ import annotations

import math

import numpy as np

try:
    import cv2
except Exception:  # pragma: no cover
    cv2 = None

from config import settings
from services.face_engine import (
    DetectedFace,
    FaceImageError,
    cosine_similarity,
    decode_image,
)


def face_crop(image_bgr: np.ndarray, face: DetectedFace) -> np.ndarray | None:
    if image_bgr is None or image_bgr.size == 0:
        return None
    height, width = image_bgr.shape[:2]
    x, y, w, h = face.box
    x0 = max(0, int(x))
    y0 = max(0, int(y))
    x1 = min(width, int(round(x + w)))
    y1 = min(height, int(round(y + h)))
    if x1 <= x0 or y1 <= y0:
        return None
    return image_bgr[y0:y1, x0:x1]


def sharpness(image_bgr: np.ndarray, face: DetectedFace) -> float:
    """Variance of Laplacian over the face crop (higher = sharper)."""
    if cv2 is None:
        return 0.0
    crop = face_crop(image_bgr, face)
    if crop is None or crop.size == 0:
        return 0.0
    gray = crop if crop.ndim == 2 else cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
    return float(cv2.Laplacian(gray, cv2.CV_64F).var())


def qualify_face(
    image_bgr: np.ndarray, faces: list[DetectedFace]
) -> tuple[DetectedFace | None, str | None]:
    """Return (face, None) if exactly one qualified face, else (None, reason)."""
    if len(faces) == 0:
        return None, "NO_FACE_DETECTED"
    if len(faces) > 1:
        return None, "MULTIPLE_FACES"
    face = faces[0]
    if face.score < settings.face_detect_score:
        return None, "FACE_TOO_UNCERTAIN"
    if face.width_px < settings.face_min_face_px:
        return None, "FACE_TOO_SMALL"
    if sharpness(image_bgr, face) < settings.face_min_sharpness:
        return None, "IMAGE_TOO_BLURRY"
    return face, None


def yaw_ratio(face: DetectedFace) -> float | None:
    """Nose offset relative to the eye midpoint, normalised by the
    inter-eye distance. Positive = person's own left (unmirrored)."""
    if len(face.landmarks) < 3:
        return None
    right_eye = face.landmarks[0]
    left_eye = face.landmarks[1]
    nose = face.landmarks[2]
    eye_mid_x = (right_eye[0] + left_eye[0]) / 2.0
    inter_eye = math.hypot(left_eye[0] - right_eye[0], left_eye[1] - right_eye[1])
    if inter_eye <= 0:
        return None
    return (nose[0] - eye_mid_x) / inter_eye


def is_front(face: DetectedFace) -> bool:
    yaw = yaw_ratio(face)
    return yaw is not None and abs(yaw) <= settings.face_front_max_yaw


def satisfies_turn(face: DetectedFace, direction: str) -> bool:
    """TURN_LEFT needs yaw >= +threshold; TURN_RIGHT needs <= -threshold."""
    yaw = yaw_ratio(face)
    if yaw is None:
        return False
    if direction == "TURN_LEFT":
        return yaw >= settings.face_turn_min_yaw
    if direction == "TURN_RIGHT":
        return yaw <= -settings.face_turn_min_yaw
    return False


def embeddings_consistent(embeddings: list[np.ndarray]) -> bool:
    """All pairwise cosine similarities >= consistency threshold."""
    if len(embeddings) < 2:
        return True
    for i in range(len(embeddings)):
        for j in range(i + 1, len(embeddings)):
            if cosine_similarity(embeddings[i], embeddings[j]) < (
                settings.face_consistency_threshold
            ):
                return False
    return True


class ProcessedFrames:
    """Result of decoding/detecting/embedding every submitted frame."""

    def __init__(self, images, faces, embeddings, failure=None, hard_failure=False):
        self.images = images
        self.faces = faces
        self.embeddings = embeddings
        self.failure = failure
        # hard_failure: malformed/oversized image -> HTTP 400/413, not an
        # authentication failure. Quality failures are soft (logged).
        self.hard_failure = hard_failure


def process_frames(engine, frames: list[bytes]) -> ProcessedFrames:
    images, faces, embeddings = [], [], []
    for data in frames:
        try:
            image = decode_image(
                data,
                max_bytes=settings.face_max_frame_bytes,
                max_dimension=settings.face_max_dimension,
            )
        except FaceImageError as exc:
            return ProcessedFrames(images, faces, embeddings, exc.reason, True)
        image_faces = engine.detect(image)
        face, reason = qualify_face(image, image_faces)
        if reason is not None:
            return ProcessedFrames(images, faces, embeddings, reason, False)
        embedding = engine.embed(image, face)
        images.append(image)
        faces.append(face)
        embeddings.append(embedding)
    return ProcessedFrames(images, faces, embeddings, None, False)
