"""Shared fake face engine and frame builders for Phase 3 tests.

Marker pixels (lossless PNG, BGR): (0,0)=(face_count, score*255,
box_width), (0,1)=(yaw*100+128,0,0), (0,2)=identity bytes. Sharp
frames are a checkerboard (high Laplacian variance); blurry frames are
solid grey. Embeddings are seeded random vectors per identity, so the
same identity matches and different identities (almost) never do.
"""

import cv2
import numpy as np
import pytest

from config import settings
from conftest import make_device, touch_online
from main import app
from services.face_engine import (
    DetectedFace,
    UnavailableFaceEngine,
    normalize_embedding,
)
from services.liveness import challenge_store

IDENTITY_A = (10, 20, 30)
IDENTITY_B = (200, 150, 90)


class FakeFaceEngine:
    available = True

    def detect(self, image):
        if image is None or image.size == 0:
            return []
        count = int(image[0, 0, 0])
        if count == 0:
            return []
        score = int(image[0, 0, 1]) / 255.0
        width = float(int(image[0, 0, 2]))
        yaw = (int(image[0, 1, 0]) - 128) / 100.0
        landmarks = (
            (180.0, 210.0),
            (300.0, 210.0),
            (240.0 + yaw * 120.0, 260.0),
            (200.0, 340.0),
            (280.0, 340.0),
        )
        return [
            DetectedFace(
                box=(120.0, 120.0, width, width),
                score=score,
                landmarks=landmarks,
            )
            for _ in range(count)
        ]

    def embed(self, image, face):
        b, g, r = (int(v) for v in image[0, 2])
        rng = np.random.default_rng(b * 65536 + g * 256 + r + 7)
        return normalize_embedding(rng.normal(size=128).astype(np.float32))


def make_frame(
    identity=IDENTITY_A, yaw=0.0, score=0.95, width=240, count=1, sharp=True
) -> bytes:
    if sharp:
        yy, xx = np.indices((480, 480))
        pattern = ((((xx // 16) + (yy // 16)) % 2) * 255).astype(np.uint8)
        image = np.stack([pattern] * 3, axis=-1)
    else:
        image = np.full((480, 480, 3), 128, dtype=np.uint8)
    image[0, 0] = [count, int(round(score * 255)), width]
    image[0, 1] = [int(round(yaw * 100)) + 128, 0, 0]
    image[0, 2] = list(identity)
    ok, buf = cv2.imencode(".png", image)
    assert ok
    return buf.tobytes()


def front_frames(identity=IDENTITY_A, n=3, **kwargs):
    return [make_frame(identity=identity, **kwargs) for _ in range(n)]


def turn_yaw(direction, magnitude=0.5):
    return magnitude if direction == "TURN_LEFT" else -magnitude


def challenge_frames(direction, identity=IDENTITY_A):
    return [
        make_frame(identity=identity),
        make_frame(identity=identity),
        make_frame(identity=identity, yaw=turn_yaw(direction)),
    ]


def files_payload(frames):
    return [
        ("frames", (f"f{i}.png", data, "image/png"))
        for i, data in enumerate(frames)
    ]


def enroll(client, headers, user_id, frames):
    return client.post(
        f"/api/admin/users/{user_id}/face/enroll",
        headers=headers,
        files=files_payload(frames),
    )


def enroll_ok(client, headers, user_id, identity=IDENTITY_A):
    resp = enroll(client, headers, user_id, front_frames(identity))
    assert resp.status_code == 201, resp.text
    return resp


def start_session(client, db, user, device=None):
    if device is None:
        device = make_device(db)
    touch_online(db, device)
    resp = client.post(
        "/api/auth/start",
        json={"employee_id": user.employee_id, "device_id": device.device_id},
    )
    assert resp.status_code == 200, resp.text
    return resp.json()["session_id"], device


def issue_challenge(client, session_id):
    return client.post(f"/api/auth/{session_id}/face/challenge")


def verify(client, session_id, frames):
    return client.post(
        f"/api/auth/{session_id}/face/verify", files=files_payload(frames)
    )


def reset_face_state():
    settings.face_match_threshold = 0.45
    settings.face_consistency_threshold = 0.30
    settings.face_detect_score = 0.9
    settings.face_min_face_px = 120
    settings.face_min_sharpness = 60.0
    settings.face_front_max_yaw = 0.12
    settings.face_turn_min_yaw = 0.30
    settings.face_challenge_ttl_seconds = 30
    settings.face_max_attempts_per_session = 3
    settings.face_max_fails = 5
    settings.face_lockout_window_seconds = 300
    settings.face_lockout_seconds = 60
    settings.face_max_frame_bytes = 1500000
    settings.face_max_frames = 6
    settings.face_max_dimension = 1280
    settings.liveness_mode = "challenge"
    app.state.face_engine = UnavailableFaceEngine()
    challenge_store.clear()


@pytest.fixture()
def fake_engine():
    reset_face_state()
    engine = FakeFaceEngine()
    app.state.face_engine = engine
    yield engine
    reset_face_state()
