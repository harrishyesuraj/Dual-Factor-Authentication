# Face Verification (Phase 3)

Backend-only 1:1 face verification for the dual-factor system, using
only OpenCV built-ins: YuNet detection (`cv2.FaceDetectorYN`) and SFace
recognition (`cv2.FaceRecognizerSF`). No dlib, torch, onnxruntime or
insightface. The ESP32 device protocol (`/api/device/*`) is unchanged;
a successful face check still only moves a session through
`session_manager.mark_face_verified()`, and `consume_for_grant()` remains
the only path that can produce `GRANTED`.

## Models

| File | SHA-256 | Source |
|---|---|---|
| `face_detection_yunet_2023mar.onnx` (232589 bytes) | `8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4` | `opencv/opencv_zoo` Git-LFS media endpoint |
| `face_recognition_sface_2021dec.onnx` (38696353 bytes) | `0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79` | same |

The `.onnx` files are git-ignored; `backend/models/models.lock.json`
(committed) records the hashes. Fetch them with:

```powershell
Set-Location backend
python -m scripts.download_models
```

At startup the backend verifies both SHA-256 hashes and loads the
models once (in the FastAPI lifespan). If a model is missing or
mismatched, the backend still starts and runs normally, but all face
endpoints return `503 {"detail":"FACE_ENGINE_UNAVAILABLE"}`.

## Endpoints

| Method & path | Auth | Purpose |
|---|---|---|
| `POST /api/auth/{session_id}/face/challenge` | operator app | Issue a liveness challenge (`TURN_LEFT`/`TURN_RIGHT`) |
| `POST /api/auth/{session_id}/face/verify` | operator app | Multipart `frames` (3..`FACE_MAX_FRAMES` images): verify |
| `POST /api/admin/users/{user_id}/face/enroll` | admin JWT | Multipart `frames`: enroll/replace a face template |
| `GET /api/admin/users/{user_id}/face` | admin JWT | Enrollment status (never any embedding) |
| `DELETE /api/admin/users/{user_id}/face` | admin JWT | Delete enrollment |

(`/api/face/challenge/{session_id}` and `/api/face/verify/{session_id}`
are aliases for the operator endpoints.)

Verify decision body (HTTP 200): `{session_id, status, passed,
face_result, reason, attempts_left, expires_at}`. Protocol problems
return 404 (unknown session), 409 (`SESSION_NOT_PENDING` /
`SESSION_EXPIRED`), 429 (`FACE_LOCKED_OUT`), 400 (frame count / invalid
image) or 413 (`FRAME_TOO_LARGE`).

## Image handling and storage

- JPEG/PNG magic bytes only; per-frame byte cap checked while reading
  the upload synchronously (`UploadFile.file.read(cap + 1)`, 413 over
  cap); decoded with `cv2.imdecode`; longest side downscaled to
  `FACE_MAX_DIMENSION`.
- Endpoints are plain `def` handlers, so face work runs in FastAPI's
  threadpool, not on the event loop. OpenCV DNN calls are serialised
  with a lock (shared detector/recognizer objects).
- Images and embeddings are never written to disk or logged.
- Enrollment stores one template per user: the L2-normalised average
  of the front-facing frame embeddings, encrypted with Fernet over raw
  float32 bytes (`security/crypto.py: encrypt_bytes/decrypt_bytes`) in
  `face_templates.embedding_encrypted`. Re-enrollment replaces in one
  transaction. Enrolling a face matching another user's template is
  rejected (`409 DUPLICATE_FACE`).

## Quality gate and matching

Each frame must contain exactly one qualified face, else the verify
attempt fails with: `NO_FACE_DETECTED`, `MULTIPLE_FACES`,
`FACE_TOO_UNCERTAIN` (detector score < `FACE_DETECT_SCORE`),
`FACE_TOO_SMALL` (box width < `FACE_MIN_FACE_PX`), `IMAGE_TOO_BLURRY`
(Laplacian variance of the face crop < `FACE_MIN_SHARPNESS`).

All frame embeddings must be pairwise consistent
(`FACE_INCONSISTENT` below `FACE_CONSISTENCY_THRESHOLD`). The match
embedding is the normalised average of the front-facing frames;
cosine similarity against the stored template below
`FACE_MATCH_THRESHOLD` fails with `FACE_NOT_RECOGNISED`.

## Liveness challenge (weak antispoofing)

With `LIVENESS_MODE=challenge` (default), `challenge` issues one
active, single-use, expiring (`FACE_CHALLENGE_TTL_SECONDS`) random
direction per session (`secrets.choice`). Verify must contain a front
frame (`FACE_NOT_FRONT` otherwise) and at least one frame turned the
requested way (`LIVENESS_FAILED` otherwise).

Yaw uses YuNet landmarks on the unmirrored image:
`yaw_ratio = (nose_x - eye_mid_x) / inter_eye_distance`. Positive yaw
means the nose moved toward image-right — the person's own **LEFT**.
So `TURN_LEFT` needs `yaw >= FACE_TURN_MIN_YAW` and `TURN_RIGHT` needs
`yaw <= -FACE_TURN_MIN_YAW`; front is `|yaw| <= FACE_FRONT_MAX_YAW`.
If your client mirrors selfie frames, mirror them back before upload
or the directions will be swapped.

**Mirroring convention (webcam/demo).** `tools/webcam_pose_demo.py`
does not flip frames: detection runs on the raw `cv2.VideoCapture`
frame and `cv2.imshow` shows it as-is, so the subject's own LEFT
appears on the right side of the window (as when facing another
person). Labels are always from the subject's perspective:
`TURN_LEFT` = nose toward the right side of the (unmirrored) image,
`TURN_RIGHT` = nose toward the left side. A horizontal flip applied
*before* detection (`x -> width - x`) inverts the yaw sign and swaps
the LEFT/RIGHT labels; flipping only a preview copy after detection
does not affect labels. Some cameras/drivers/virtual-cams deliver
already-flipped frames — flip those back before detection/upload.
The backend itself assumes unmirrored uploaded frames.

`LIVENESS_MODE=off` disables challenges entirely and is accepted only
with `ENABLE_DEV_ENDPOINTS=true` (startup refuses otherwise and logs a
loud warning). Dev only.

This challenge is a weak presentation-attack deterrent, **not**
antispoofing: a photo/video that moves, or any capable presentation
attack, is not reliably stopped. Do not represent it as spoof-proof.

## Attempts and lockout

Failed verifies are written to `access_logs`
(`result=DENIED`, `face_result=FAILED`). Per session, counted failures
(cap `FACE_MAX_ATTEMPTS_PER_SESSION`) deny the session via
`mark_face_failed()`. Per user, counted failures
(`FACE_NOT_RECOGNISED`, `FACE_INCONSISTENT`, `FACE_NOT_ENROLLED`,
`LIVENESS_FAILED`) of `FACE_MAX_FAILS` within
`FACE_LOCKOUT_WINDOW_SECONDS` (since the last successful verification)
lock face verification for `FACE_LOCKOUT_SECONDS` (`429
FACE_LOCKED_OUT`).

## Configuration

All values are in `backend/.env` / `.env.example`; see
`documentation/api_documentation.md` for the full table. Defaults:
`FACE_MATCH_THRESHOLD=0.45`, `FACE_CONSISTENCY_THRESHOLD=0.30`,
`FACE_DETECT_SCORE=0.9`, `FACE_MIN_FACE_PX=120`,
`FACE_MIN_SHARPNESS=60`, `FACE_FRONT_MAX_YAW=0.12`,
`FACE_TURN_MIN_YAW=0.30`, `FACE_CHALLENGE_TTL_SECONDS=30`,
`FACE_MAX_ATTEMPTS_PER_SESSION=3`, `FACE_MAX_FAILS=5`,
`FACE_LOCKOUT_WINDOW_SECONDS=300`, `FACE_LOCKOUT_SECONDS=60`,
`FACE_MAX_FRAME_BYTES=1500000`, `FACE_MAX_FRAMES=6`,
`FACE_MAX_DIMENSION=1280`, `LIVENESS_MODE=challenge`.
`FACE_TURN_MIN_YAW` must exceed `FACE_FRONT_MAX_YAW` (validated).

## Tools

- `backend/tools/evaluate_face.py --enroll IMG --probe IMG...` prints
  cosine/PASS/FAIL per probe at `FACE_MATCH_THRESHOLD`. Build your own
  genuine/impostor sets to calibrate thresholds.
- `backend/tools/webcam_pose_demo.py [--camera N]` draws detection
  box/landmarks and FRONT/TURN_LEFT/TURN_RIGHT labels (`q` quits).

## Verified vs not verified

Automated tests (`backend/tests/test_face_*.py`) use a fake engine with
PNG marker pixels, plus a real-model smoke test (models load, hash
check, detection runs on synthetic images). The following were **NOT**
verified and must not be claimed:

- Recognition accuracy (false accept/reject) on real faces.
- That the default thresholds are correct for any deployment.
- Webcam pose demo behavior on real hardware (never run here).
- Real-camera liveness effectiveness or spoof resistance.
- Performance/latency under load.
