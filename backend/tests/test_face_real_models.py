"""Phase 3 real-model smoke tests (no accuracy claims).

Skipped when the ONNX models are absent/mismatched. Only asserts the
engine loads and detection runs on synthetic images; it does NOT
verify recognition accuracy on real faces.
"""

import shutil

import numpy as np
import pytest

from face_fakes import make_frame, reset_face_state
from services.face_engine import (
    MODELS_DIR,
    decode_image,
    load_face_engine,
    verify_model_files,
)


@pytest.fixture(autouse=True)
def _reset():
    reset_face_state()
    yield
    reset_face_state()


pytestmark = pytest.mark.skipif(
    not verify_model_files(),
    reason="YuNet/SFace models missing or hash mismatch (see models.lock.json)",
)


def test_real_engine_loads_and_detects_on_blank():
    engine = load_face_engine()
    assert engine.available is True
    blank = np.zeros((480, 480, 3), dtype=np.uint8)
    faces = engine.detect(blank)
    assert isinstance(faces, list)


def test_real_engine_detects_synthetic_frame():
    engine = load_face_engine()
    data = make_frame()
    image = decode_image(data, max_bytes=10_000_000, max_dimension=1280)
    faces = engine.detect(image)  # may be empty: no accuracy claim
    assert isinstance(faces, list)
    for face in faces:
        assert 0.0 <= face.score <= 1.0
        assert len(face.landmarks) == 5


def test_verify_model_files_detects_mismatch(tmp_path):
    shutil.copy(MODELS_DIR / "models.lock.json", tmp_path / "models.lock.json")
    (tmp_path / "face_detection_yunet_2023mar.onnx").write_bytes(b"bogus")
    (tmp_path / "face_recognition_sface_2021dec.onnx").write_bytes(b"bogus")
    assert verify_model_files(tmp_path) is False
    assert verify_model_files(tmp_path / "missing-dir") is False
