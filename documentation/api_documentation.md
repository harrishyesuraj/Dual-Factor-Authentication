# API Documentation

FastAPI backend for the dual-factor door system. The backend is the
authentication authority: the ESP32 relay may turn ON only on a
correctly HMAC-signed `GRANTED` response to an RFID request. The app
frontend can never switch the relay directly.

Device protocol details (MAC strings, field formats, reason codes)
are defined in `documentation/esp32_protocol.md` and implemented
exactly as written there.

## Running (Windows PowerShell)

From the repository root:

```powershell
Set-Location backend

# 1. Virtual environment (never install globally)
python -m venv .venv
.\.venv\Scripts\Activate.ps1

# 2. Dependencies (exact pins in requirements.txt)
python -m pip install -r requirements.txt

# 3. Configuration: copy the example and fill in both secrets
Copy-Item .env.example .env
# Generate JWT_SECRET (>= 32 chars):
#   python -c "import secrets; print(secrets.token_urlsafe(48))"
# Generate APP_ENCRYPTION_KEY (a Fernet key):
#   python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
# Paste the generated values into .env (never commit .env).

# 4. Create the first admin (interactive; password minimum 12 chars)
python -m scripts.create_admin

# 5. Run (single uvicorn worker)
uvicorn main:app --host 0.0.0.0 --port 8000
```

> **Windows Firewall:** inbound TCP port 8000 must be allowed
> (at least on private/LAN networks) for the ESP32 to reach the
> backend. Allow the rule only for the intended LAN profile.

Tests:

```powershell
python -m pytest -q
```

## Configuration

Settings come from `.env` via `pydantic-settings` (`backend/config.py`).
The app refuses to start if `JWT_SECRET` is missing/shorter than 32
chars or `APP_ENCRYPTION_KEY` is missing/not a valid Fernet key.

| Variable | Required | Default | Notes |
|---|---|---|---|
| `JWT_SECRET` | yes | — | ≥ 32 chars |
| `APP_ENCRYPTION_KEY` | yes | — | Fernet key |
| `DATABASE_URL` | no | `sqlite:///./access.db` | SQLite WAL mode |
| `FACE_PENDING_TTL_SECONDS` | no | `60` | Lifetime of a `PENDING_FACE` attempt |
| `SESSION_TTL_SECONDS` | no | `45` | Lifetime after face verification |
| `RELAY_SECONDS` | no | `5` | Requested relay-on seconds |
| `MAX_RELAY_SECONDS` | no | `10` | Sent value is `min(RELAY_SECONDS, MAX_RELAY_SECONDS, 10)` — never above 10 |
| `MAX_FAILED_ATTEMPTS` | no | `5` | Counted RFID failures before lockout |
| `LOCKOUT_WINDOW_SECONDS` | no | `300` | Counting window since last grant |
| `LOCKOUT_SECONDS` | no | `60` | Lockout duration after the most recent counted failure |
| `NONCE_RETENTION_SECONDS` | no | `600` | Seen nonces purged after this |
| `JWT_EXPIRE_MINUTES` | no | `60` | JWT lifetime |
| `ENABLE_DEV_ENDPOINTS` | no | `false` | Enables `/api/dev/*` (dev only; startup logs a loud WARNING) |
| `FACE_MATCH_THRESHOLD` | no | `0.45` | Cosine threshold vs stored template (calibrate; see `face_verification.md`) |
| `FACE_CONSISTENCY_THRESHOLD` | no | `0.30` | Min pairwise cosine across submitted frames |
| `FACE_DETECT_SCORE` | no | `0.9` | Min YuNet detection score |
| `FACE_MIN_FACE_PX` | no | `120` | Min face box width (px) |
| `FACE_MIN_SHARPNESS` | no | `60` | Min Laplacian variance of face crop |
| `FACE_FRONT_MAX_YAW` | no | `0.12` | `|yaw|` at/below this counts as front |
| `FACE_TURN_MIN_YAW` | no | `0.30` | Turned yaw magnitude required; must be `> FACE_FRONT_MAX_YAW` |
| `FACE_CHALLENGE_TTL_SECONDS` | no | `30` | Liveness challenge lifetime |
| `FACE_MAX_ATTEMPTS_PER_SESSION` | no | `3` | Counted verify failures before the session is denied |
| `FACE_MAX_FAILS` | no | `5` | Counted failures (window) before per-user lockout |
| `FACE_LOCKOUT_WINDOW_SECONDS` / `FACE_LOCKOUT_SECONDS` | no | `300` / `60` | Lockout counting window / duration |
| `FACE_MAX_FRAME_BYTES` | no | `1500000` | Per-frame upload cap (413 over) |
| `FACE_MAX_FRAMES` | no | `6` | Max frames per submit (min 3) |
| `FACE_MAX_DIMENSION` | no | `1280` | Longest-side downscale after decode |
| `LIVENESS_MODE` | no | `challenge` | `challenge` \| `off`; `off` requires `ENABLE_DEV_ENDPOINTS=true` |

## Session states

```mermaid
stateDiagram-v2
    [*] --> PENDING_FACE: POST /api/auth/start
    PENDING_FACE --> FACE_VERIFIED: mark_face_verified (Phase 3 face pass)
    PENDING_FACE --> DENIED: mark_face_failed
    PENDING_FACE --> EXPIRED: FACE_PENDING_TTL_SECONDS elapsed
    PENDING_FACE --> CANCELLED: superseded by new start / cancel
    FACE_VERIFIED --> GRANTED: consume_for_grant (atomic, single-use)
    FACE_VERIFIED --> DENIED: CARD_USER_MISMATCH kills the session
    FACE_VERIFIED --> EXPIRED: SESSION_TTL_SECONDS elapsed
    FACE_VERIFIED --> CANCELLED: superseded by new start / cancel
    GRANTED --> [*]
    DENIED --> [*]
    EXPIRED --> [*]
    CANCELLED --> [*]
```

`session_manager.mark_face_verified()` is the only function that moves
`PENDING_FACE -> FACE_VERIFIED` (and sets
`expires_at = now + SESSION_TTL_SECONDS`). `consume_for_grant()` is the
only code path that can produce `GRANTED` (single conditional UPDATE;
exactly one caller wins a race).

## Endpoint table

| Method & path | Auth | Purpose |
|---|---|---|
| `GET /health` | none | `{"status":"ok"}` |
| `POST /api/device/heartbeat` | device HMAC | Liveness; returns `IDLE` / `AWAITING_RFID` |
| `POST /api/device/rfid` | device HMAC | Card scan; signed `GRANTED`/`DENIED` |
| `POST /api/auth/start` | operator app | Create a `PENDING_FACE` attempt |
| `GET /api/auth/{session_id}/status` | operator app | Poll session state |
| `POST /api/auth/{session_id}/cancel` | operator app | Cancel an open session |
| `POST /api/auth/{session_id}/face/challenge` | operator app | Issue liveness challenge |
| `POST /api/auth/{session_id}/face/verify` | operator app | Multipart face verify |
| `POST /api/admin/users/{user_id}/face/enroll` | admin JWT | Enroll/replace face template (multipart) |
| `GET /api/admin/users/{user_id}/face` | admin JWT | Enrollment status (no embedding returned) |
| `DELETE /api/admin/users/{user_id}/face` | admin JWT | Delete enrollment |
| `POST /api/dev/simulate-face-pass/{session_id}` | dev only | Test stand-in for a Phase 3 face pass (404 unless `ENABLE_DEV_ENDPOINTS=true`) |
| `POST /api/admin/login` | employee + password | JWT (admin or operator) |
| `POST/GET/PATCH /api/admin/users[...]` | admin JWT | Users (disable, never hard-delete) |
| `POST/GET /api/admin/users/{user_id}/cards`, `PATCH /api/admin/cards/{card_uid}` | admin JWT | Cards |
| `POST/GET/PATCH /api/admin/devices[...]`, `POST /api/admin/devices/{id}/rotate-secret` | admin JWT | Devices; secret returned once at creation/rotation |
| `GET /api/admin/logs` | admin JWT | Access logs with filters |

## Device API

All MACs: HMAC-SHA256, key = UTF-8 bytes of the device secret string,
lowercase hex, fields joined with `|`.

### POST /api/device/heartbeat

Request (`HEARTBEAT|device_id|nonce|relay_state`):

```json
{ "device_id": "ESP32_001", "nonce": "0123456789abcdef0123456789abcdef",
  "relay_state": "OFF",
  "mac": "1ebe724c0bc66ea1ab776565fcac18ab3f5acb5b2748dc2a749bf10db97f6bef" }
```

Response (`RESP|device_id|nonce|decision|reason|session_id|relay_seconds`):

```json
{ "device_id": "ESP32_001", "nonce": "0123456789abcdef0123456789abcdef",
  "decision": "IDLE", "reason": "", "session_id": "", "relay_seconds": 0,
  "mac": "<64 lowercase hex>" }
```

`decision` is `AWAITING_RFID` when the device has an unexpired
`FACE_VERIFIED` attempt, else `IDLE`. The endpoint also updates the
device's `last_seen`, `last_relay_state` and `last_ip`. A heartbeat can
never grant (its `session_id` is always empty and `relay_seconds` 0).

### POST /api/device/rfid

Request (`RFID|device_id|card_uid|nonce`):

```json
{ "device_id": "ESP32_001", "card_uid": "A1B2C3D4",
  "nonce": "fedcba9876543210fedcba9876543210",
  "mac": "b8ef71f6f5381c4561046669b91f17f5b085d710bc81d7f9018990f7cfbbbdb1" }
```

`GRANTED` response:

```json
{ "device_id": "ESP32_001", "nonce": "fedcba9876543210fedcba9876543210",
  "decision": "GRANTED", "reason": "", "session_id": "AUTH_1025",
  "relay_seconds": 5, "mac": "<64 lowercase hex>" }
```

Decision order (first match wins): `LOCKED_OUT` → `UNKNOWN_CARD` →
`CARD_DISABLED` → `NO_SESSION` / `SESSION_EXPIRED` →
`CARD_USER_MISMATCH` → atomic grant. Every outcome is signed and
written to `access_logs`.

Processing order: validate (422 on malformed fields) → device lookup →
MAC check → nonce replay check → logic. Unknown/disabled device and
bad MAC return the identical generic `401 {"detail":"Unauthorized"}`
(no signed response, `SECURITY_EVENT` logged). A replayed
`(device_id, nonce)` with a valid MAC returns `409` (no signed
response, `SECURITY_EVENT`/`NONCE_REPLAY` logged). Any internal error
after the device is authenticated returns a signed
`DENIED`/`SERVER_ERROR` — never `GRANTED`.

## Operator / app API (`/api/auth`)

### POST /api/auth/start

Rate limited to 10/minute per client IP (429 beyond that).

```json
// request
{ "employee_id": "E001", "device_id": "ESP32_001" }
// response (200)
{ "session_id": "AUTH_0123456789ABCDEF", "status": "PENDING_FACE",
  "expires_at": "2026-01-01T12:01:00+00:00" }
```

The user and device must be active and the device online
(`last_seen` within 10 s), otherwise `409 {"detail":"DEVICE_OFFLINE"}`.
Any other open attempt for the same device is `CANCELLED`. The new
attempt expires after `FACE_PENDING_TTL_SECONDS`.

### GET /api/auth/{session_id}/status

```json
{ "session_id": "AUTH_0123456789ABCDEF", "user_id": "USR_1A2B3C4D",
  "device_id": "ESP32_001", "status": "FACE_VERIFIED",
  "face_result": "PASSED", "rfid_result": "NOT_ATTEMPTED",
  "seconds_left": 44, "reason": "",
  "expires_at": "2026-01-01T12:00:45+00:00" }
```

### POST /api/auth/{session_id}/cancel

Returns `{ "session_id": "...", "status": "CANCELLED" }` (idempotent
for terminal sessions; 404 for unknown sessions).

### Dev endpoint (Phase 3 stand-in)

With `ENABLE_DEV_ENDPOINTS=true` only:

```
POST /api/dev/simulate-face-pass/{session_id}
→ { "session_id": "...", "status": "FACE_VERIFIED", "expires_at": "..." }
```

Otherwise the path returns 404. **REMOVE OR KEEP DISABLED IN
PRODUCTION.**

## Admin API (`/api/admin`, JWT bearer, `role=admin` required)

No token/invalid token → 401. Valid operator (non-admin or disabled
user) token → 403.

### POST /api/admin/login

```json
// request
{ "employee_id": "ADMIN1", "password": "…" }
// response
{ "access_token": "<jwt>", "token_type": "bearer",
  "user_id": "USR_1A2B3C4D", "role": "admin" }
```

Passwords are argon2-hashed. Failures return a generic
`401 {"detail":"Invalid credentials"}`; 5 failures per `employee_id`
lock login for 60 s.

### Users

- `POST /api/admin/users` `{employee_id, name, role, password?}` → 201
  user. Duplicate `employee_id` → 409.
- `GET /api/admin/users` → `{items, total}`.
- `GET /api/admin/users/{user_id}` → user (404 if missing).
- `PATCH /api/admin/users/{user_id}` `{name?, status?}` — disable
  (`status="disabled"`) instead of deleting.

User shape: `{user_id, employee_id, name, role, status, created_at}` —
never a password/hash.

### Cards

- `POST /api/admin/users/{user_id}/cards` `{card_uid}` → 201. UID is
  unique globally (409 on duplicate, 404 on unknown user).
- `GET /api/admin/users/{user_id}/cards` → `{items, total}`.
- `PATCH /api/admin/cards/{card_uid}` `{status}` (`active|disabled`).

### Devices

- `POST /api/admin/devices` `{device_id, name}` → 201 including
  `"secret"` — **returned once, here only**. The secret (64 hex chars)
  is stored Fernet-encrypted and never returned by any other endpoint.
- `GET /api/admin/devices` → `{items, total}`; each item includes
  `online` (from `last_seen` within 10 s) and never any secret field.
- `PATCH /api/admin/devices/{device_id}` `{status}`.
- `POST /api/admin/devices/{device_id}/rotate-secret` → new `"secret"`
  (once); the old secret stops validating immediately.
- `POST /api/admin/devices/{device_id}/card-capture` → 201
  `{capture_id, status, expires_at, seconds_left}`. Requires the device
  to be active and online (same 10 s window as `/auth/start`); 404
  unknown device, 409 `DEVICE_DISABLED`/`DEVICE_OFFLINE`. Starts a new
  window, cancelling any older waiting window for that device. Rate
  limited to 10 per minute per admin (429).
- `GET /api/admin/card-capture/{capture_id}` →
  `{status, seconds_left, card_uid (only when CAPTURED),
  already_registered}`; 404 for unknown or another admin's capture.
- `POST /api/admin/card-capture/{capture_id}/cancel` → idempotent;
  404 for unknown or another admin's capture.

### Admin reset (testing only, gated by ENABLE_ADMIN_RESET)
- `POST /api/admin/reset` `{confirm_phrase, password, wipe_logs=true,
  wipe_devices=false}` → `{deleted:{users,cards,face_templates,
  auth_attempts,access_logs,devices}, kept_admins}`. 403 RESET_DISABLED
  when disabled; 401 INVALID_PASSWORD on bad password (rate-limited);
  422 on wrong phrase. Admin token required.

### Logs

`GET /api/admin/logs?user_id=&device_id=&result=&reason=&limit=&offset=`
(`limit` max 200, default 50; `result` ∈ `GRANTED|DENIED|SECURITY_EVENT|FACE_VERIFIED`;
`FACE_VERIFIED` rows are written on successful face verification with
`face_result=PASSED`, `rfid_result=NOT_ATTEMPTED`)
returns `{items, total, limit, offset}`, newest first.

## Face API (Phase 3)

Full design, thresholds caveats and unverified-claims list:
`documentation/face_verification.md`. Models must be fetched first
(`python -m scripts.download_models`); if they are missing/mismatched
every face endpoint returns `503 {"detail":"FACE_ENGINE_UNAVAILABLE"}`
while the rest of the backend keeps working.

### POST /api/auth/{session_id}/face/challenge

Returns `{session_id, mode:"challenge", direction:"TURN_LEFT"|"TURN_RIGHT",
expires_at, ttl_seconds}`. One active single-use challenge per session
(re-issuing replaces it). With `LIVENESS_MODE=off` (dev only) returns
`mode:"off"`, `direction:null`. Unknown session → 404; non-pending →
409; locked-out user → 429 `FACE_LOCKED_OUT`.

### POST /api/auth/{session_id}/face/verify

Multipart with 3..`FACE_MAX_FRAMES` files in field `frames`
(`frame`/`image` single-file fields are also accepted). JPEG/PNG only,
each frame capped at `FACE_MAX_FRAME_BYTES` (413 over).

A completed decision returns HTTP 200:

```json
{ "session_id": "AUTH_0123456789ABCDEF", "status": "FACE_VERIFIED",
  "passed": true, "face_result": "PASSED", "reason": "",
  "attempts_left": 3, "expires_at": "2026-01-01T12:00:45+00:00" }
```

Failure reasons: `NO_FACE_DETECTED`, `MULTIPLE_FACES`,
`FACE_TOO_UNCERTAIN`, `FACE_TOO_SMALL`, `IMAGE_TOO_BLURRY`,
`FACE_INCONSISTENT`, `FACE_NOT_FRONT`, `FACE_NOT_ENROLLED`,
`FACE_NOT_RECOGNISED`, `LIVENESS_FAILED`, `CHALLENGE_NOT_FOUND`,
`CHALLENGE_EXPIRED`. Exhausting `FACE_MAX_ATTEMPTS_PER_SESSION`
counted failures denies the session. Success is the only path that
calls `mark_face_verified()`.

Yaw: `yaw_ratio = (nose_x - eye_mid_x) / inter_eye_distance` on the
unmirrored image; positive = person's own LEFT.

### Admin face enrollment

- `POST /api/admin/users/{user_id}/face/enroll` (multipart `frames`,
  all front-facing and consistent) → 201 `{user_id, enrolled,
  created_at}`. Quality failures → 422 with the reason above;
  same face as another user → 409 `DUPLICATE_FACE`. Re-enrolling
  replaces the template (single transaction).
- `GET /api/admin/users/{user_id}/face` → `{user_id, enrolled,
  created_at}` — never an embedding or image.
- `DELETE /api/admin/users/{user_id}/face` → `{user_id, enrolled:false,
  deleted:bool}`.

Templates are stored Fernet-encrypted in `face_templates`. Uploaded
images/embeddings are never logged or written to disk.

## Error and reason codes

HTTP errors (unsigned):

| Code | Meaning |
|---|---|
| 401 | Device: unknown/disabled device **or** bad MAC (identical generic body). Admin: missing/invalid JWT, bad login. |
| 403 | Valid JWT but not an active admin |
| 404 | Unknown session/user/card/device |
| 409 | Nonce replay (device); `DEVICE_OFFLINE` (auth start); duplicate employee/card/device |
| 422 | Malformed fields (patterns/validation), or `limit > 200` on logs |
| 429 | Auth-start rate limit (10/min/IP); `FACE_LOCKED_OUT` |
| 503 | `FACE_ENGINE_UNAVAILABLE` — face models missing/mismatched (face endpoints only) |

Signed device decisions: `GRANTED` (RFID only),
`DENIED` with reason below, `IDLE` / `AWAITING_RFID` (heartbeat only).

| Reason | Meaning | Counts to lockout? |
|---|---|---|
| (empty, `GRANTED`) | Granted; `relay_seconds = min(RELAY_SECONDS, MAX_RELAY_SECONDS, 10)` | resets the count |
| `LOCKED_OUT` | Device locked after too many counted failures | no |
| `UNKNOWN_CARD` | UID not registered (logged so an admin can register it) | yes |
| `CARD_DISABLED` | Card disabled, or its user disabled/missing | yes |
| `NO_SESSION` | No live `FACE_VERIFIED` attempt for this device | no |
| `SESSION_EXPIRED` | Most recent attempt had face-verified then expired | no |
| `CARD_USER_MISMATCH` | Card belongs to another user; session is killed (`DENIED`) | yes |
| `SERVER_ERROR` | Internal error after device authentication (never `GRANTED`) | no |

Firmware LCD line-2 mapping for these codes is defined in
`documentation/esp32_protocol.md`.

## ESP32 simulator (`tools/esp32_simulator.py`)

Behaves like the real firmware against a running backend — no hardware
needed. Create a device first (admin API), then:

```powershell
python tools\esp32_simulator.py --host http://127.0.0.1:8000 `
    --device-id ESP32_001 --secret <the 64-hex secret shown once at creation>
```

It sends a heartbeat every 2 s and prints the decision/`LCD:` lines.
On stdin, type `scan <UID>` (e.g. `scan A1B2C3D4`) to simulate
presenting a card, and `quit` to exit. Responses are verified exactly
like the firmware (device id, nonce echo, constant-time MAC, known
decision); invalid ones are ignored. The relay rule matches the
firmware: `RELAY ON for N s` only for a valid, nonce-matching
`GRANTED` with non-empty `session_id` and `relay_seconds > 0`, capped
at 10 s, followed by `RELAY OFF`.

A full grant needs a face-verified session first: start one via
`POST /api/auth/start`, then either complete the Phase 3 face check or
(in development only) `POST /api/dev/simulate-face-pass/{session_id}`
with `ENABLE_DEV_ENDPOINTS=true`.
