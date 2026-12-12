"""Phase 3 basics: cosine/normalisation, yaw sign, quality gate."""

import numpy as np
import pytest

from face_fakes import (
    IDENTITY_A,
    IDENTITY_B,
    FakeFaceEngine,
    fake_engine,
    make_frame,
    reset_face_state,
)
from services.face_engine import (
    DetectedFace,
    OpenCVFaceEngine,
    cosine_similarity,
    decode_image,
    embedding_from_bytes,
    embedding_to_bytes,
    normalize_embedding,
)
from services.face_quality import (
    embeddings_consistent,
    is_front,
    process_frames,
    satisfies_turn,
    yaw_ratio,
)


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


def _face(nose_x):
    return DetectedFace(
        box=(120.0, 120.0, 240.0, 240.0),
        score=0.95,
        landmarks=(
            (180.0, 210.0),
            (300.0, 210.0),
            (nose_x, 260.0),
            (200.0, 340.0),
            (280.0, 340.0),
        ),
    )


def test_cosine_and_normalize():
    a = normalize_embedding(np.array([3.0, 4.0], dtype=np.float32))
    assert abs(float(np.linalg.norm(a)) - 1.0) < 1e-5
    assert cosine_similarity(a, a) == pytest.approx(1.0)
    assert cosine_similarity(a, -a) == pytest.approx(-1.0)
    assert cosine_similarity(a, np.array([0.0, 1.0])) == pytest.approx(0.8)


def test_embedding_bytes_roundtrip():
    vec = normalize_embedding(np.arange(8, dtype=np.float32))
    back = embedding_from_bytes(embedding_to_bytes(vec))
    assert cosine_similarity(vec, back) == pytest.approx(1.0)


def test_yaw_positive_is_turn_left():
    # Nose toward image-right of the eye midpoint = person's own LEFT.
    assert yaw_ratio(_face(300.0)) == pytest.approx(0.5)
    assert yaw_ratio(_face(180.0)) == pytest.approx(-0.5)
    assert yaw_ratio(_face(240.0)) == pytest.approx(0.0)
    assert satisfies_turn(_face(300.0), "TURN_LEFT")
    assert not satisfies_turn(_face(300.0), "TURN_RIGHT")
    assert satisfies_turn(_face(180.0), "TURN_RIGHT")
    assert is_front(_face(240.0))
    assert not is_front(_face(300.0))


class _StubDetector:
    """Minimal FaceDetectorYN stand-in returning fixed YuNet rows."""

    def __init__(self, rows):
        self._rows = np.asarray(rows, dtype=np.float32)
        self.input_size = None

    def setInputSize(self, size):
        self.input_size = size

    def detect(self, image):
        return 0, self._rows


def test_yunet_row_landmarks_inside_box_and_centered_yaw_zero():
    # Realistic 15-element YuNet row: [x, y, w, h, 5x landmark (x, y), score].
    # Landmarks: right eye, left eye, nose tip, right mouth, left mouth.
    frontal = [
        100.0, 80.0, 200.0, 240.0,      # bbox
        160.0, 170.0,                    # right eye
        240.0, 170.0,                    # left eye
        200.0, 220.0,                    # nose tip (centred: eye_mid_x=200)
        170.0, 280.0,                    # right mouth corner
        230.0, 280.0,                    # left mouth corner
        0.97,                            # score
    ]
    # Same face turned: nose shifted +40px in image x -> yaw = 40/80 = 0.5.
    turned = list(frontal)
    turned[8] = 240.0
    detector = _StubDetector([frontal, turned])
    engine = OpenCVFaceEngine(detector, recognizer=None, detect_score=0.9)

    image = np.zeros((480, 640, 3), dtype=np.uint8)
    faces = engine.detect(image)

    assert detector.input_size == (640, 480)
    assert len(faces) == 2
    face = faces[0]
    assert face.box == (100.0, 80.0, 200.0, 240.0)
    assert face.score == pytest.approx(0.97)
    assert face.landmarks == (
        (160.0, 170.0),
        (240.0, 170.0),
        (200.0, 220.0),
        (170.0, 280.0),
        (230.0, 280.0),
    )
    x, y, w, h = face.box
    for lx, ly in face.landmarks:
        assert x <= lx <= x + w
        assert y <= ly <= y + h
    assert yaw_ratio(face) == pytest.approx(0.0, abs=1e-6)
    assert is_front(face)
    assert yaw_ratio(faces[1]) == pytest.approx(0.5)
    assert satisfies_turn(faces[1], "TURN_LEFT")


def _process(frames):
    from config import settings

    engine = FakeFaceEngine()
    decoded = []
    for data in frames:
        decoded.append(data)
    result = process_frames(engine, decoded)
    assert settings.face_max_dimension == 1280
    return result


def test_quality_gate_good_frame_passes():
    result = _process([make_frame()])
    assert result.failure is None
    assert len(result.faces) == 1


def test_quality_gate_rejections():
    assert _process([make_frame(count=0)]).failure == "NO_FACE_DETECTED"
    assert _process([make_frame(count=2)]).failure == "MULTIPLE_FACES"
    assert _process([make_frame(score=0.5)]).failure == "FACE_TOO_UNCERTAIN"
    assert _process([make_frame(width=50)]).failure == "FACE_TOO_SMALL"
    assert _process([make_frame(sharp=False)]).failure == "IMAGE_TOO_BLURRY"


def test_embeddings_consistent_same_vs_different_identity():
    engine = FakeFaceEngine()

    def embed_of(frame):
        from config import settings

        image = decode_image(
            frame,
            max_bytes=settings.face_max_frame_bytes,
            max_dimension=settings.face_max_dimension,
        )
        face = engine.detect(image)[0]
        return engine.embed(image, face)

    a1 = embed_of(make_frame(identity=IDENTITY_A))
    a2 = embed_of(make_frame(identity=IDENTITY_A))
    b = embed_of(make_frame(identity=IDENTITY_B))
    assert embeddings_consistent([a1, a2])
    assert not embeddings_consistent([a1, b])
    assert cosine_similarity(a1, a2) == pytest.approx(1.0)
    assert cosine_similarity(a1, b) < 0.3
