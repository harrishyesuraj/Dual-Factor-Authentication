# Security Status (honest)

> This system is a **prototype for learning/evaluation**. It is not
> certified, not audited, and must not be presented as secure or
> production-ready. Nothing below claims otherwise.

## What is implemented

- **HMAC-signed device protocol.** ESP32 requests (heartbeat, RFID)
  and backend responses carry `HMAC-SHA256` MACs over
  pipe-joined fields (see `documentation/esp32_protocol.md`); the
  backend rejects missing/invalid MACs and logs security events.
- **Nonce replay protection.** Device nonces are single-use and
  remembered server-side (`seen_nonces`); replays are rejected with
  `NONCE_REPLAY`.
- **Single-use sessions.** Each auth attempt is a server-side session
  (`PENDING_FACE` → `FACE_VERIFIED` → granted/denied/expired),
  single-use and short-lived; only
  `session_manager.mark_face_verified()` (via the face verify route)
  can advance it, using a single conditional UPDATE.
- **Lockouts.** Per-device RFID lockout after repeated counted card
  failures; per-user face lockout after repeated counted failures;
  per-IP `/api/auth/start` rate limit; 5-failure admin login lockout;
  per-session face attempt cap. In-memory trackers are size-capped
  and expire old entries.
- **Encrypted face templates.** SFace embeddings are stored
  Fernet-encrypted (`APP_ENCRYPTION_KEY`) in the database; uploaded
  frames are processed in memory and never written to disk or logged.
- **Relay default OFF + hard time cap.** The relay is off unless a
  granted, MAC-signed decision says otherwise, and the backend caps
  `relay_seconds` at `MAX_RELAY_SECONDS`.
- **Admin token re-check.** Every admin request re-loads the token's
  user from the DB: unknown/disabled accounts and demoted admins
  (admin-claim token, operator DB role) get 401 immediately; genuine
  operator tokens get 403. Admins cannot disable/demote themselves,
  and the last active admin cannot be disabled/demoted (409
  `CANNOT_DISABLE_SELF` / `LAST_ADMIN`).
- **Access logging.** Grants, denials, security events and successful
  face verifications (`FACE_VERIFIED`) are recorded in `access_logs`.

## Known limits

- **Liveness is weak.** The head-turn challenge does **not** stop a
  live-following video screen, a puppet/deepfake that turns on
  command, or a second person guiding the pose. It only raises the
  bar above a static photo.
- **Face threshold is uncalibrated.** `FACE_MATCH_THRESHOLD` and the
  quality gates are starting values tuned informally on one webcam;
  false-accept/false-reject rates on real data are unknown until
  measured (offline tool: `backend/tools/evaluate_face.py`).
- **Plain HTTP on the LAN.** Backend↔ESP32 and app↔backend traffic
  is unencrypted HTTP as shipped: **card UIDs and admin bearer tokens
  are visible to anyone who can sniff the LAN**, and the device
  secret protects integrity, not confidentiality.
- **UID-only RFID cards can be cloned.** Commodity 13.56 MHz card
  UIDs are trivially copyable; possession of a UID is weak evidence.
- **Single process, in-memory state.** Rate limiters, login-failure
  tracking and liveness challenges live in RAM: restarting the
  backend clears them, multiple workers would not share them, and
  they are bounded but not a substitute for real quotas.
- **No audit tamper-protection.** `access_logs` is a normal
  SQLite table: anyone with DB/file access can edit or delete rows.
- **No backups.** The SQLite DB (users, templates, logs) exists in
  one file; lose it and the history/templates are gone. Secrets in
  `.env` are likewise unbacked-up by design of this repo.

## Required before real use

- **HTTPS everywhere it matters:** put a reverse proxy with TLS in
  front of the backend for the Flutter app and admin clients; keep
  plain HTTP only on the isolated LAN segment for the ESP32, or add
  TLS to the firmware. Treat any bearer token/UID on an untrusted
  network as public.
- **Calibrate face thresholds with real data** (many subjects,
  lighting conditions, cameras) and measure FAR/FRR before relying
  on the match decision; re-check quality gates per camera.
- **Stronger credentials than UID cards** (e.g. cryptographic smart
  cards / phone-as-key) if card cloning is in the threat model.
- **Safety engineering for any machinery:** a certified safety
  circuit independent of this software, a physical emergency stop,
  and risk assessment. This software must never be the only thing
  between a person and a hazard.
- **Qualified-person mains wiring.** Relay-switched mains loads must
  be wired/installed by a qualified electrician per local code.
- Backups/retention for the DB and secrets, audit-log integrity
  (append-only store or external forwarding), and monitoring/alerts
  on lockouts and security events.

## Threat-model one-liner

As shipped, this defends against casual misuse (wrong person with a
photo, replayed device messages, lockout brute force) on a trusted
LAN. It does not defend against a determined attacker with LAN
access, a cloned card, or a live video feed — design accordingly.
