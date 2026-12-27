# Security Status

> Working prototype. Not production-ready. Not safe to connect to
> machinery or mains loads without the steps listed under
> "Required before real use" below.

Every item below is marked **TESTED**, **NOT TESTED**, or
**DESIGN LIMIT** (known by design, not tested). Anything not listed
as tested is not tested.

## Calibration status

- The face match threshold `FACE_MATCH_THRESHOLD=0.45` is
  **UNCALIBRATED**: it is a starting value (OpenCV's SFace default is
  0.363 cosine). No false accept rate or false reject rate has been
  measured on real data.
- The webcam tuning values (`FACE_MIN_SHARPNESS=20`,
  `FACE_DETECT_SCORE=0.80`, `FACE_TURN_MIN_YAW=0.22`, documented in
  `backend/.env.example`) were tuned by hand on ONE laptop webcam by
  ONE person and have not been checked on other cameras or people.
  They are not the built-in defaults in `config.py`.
- The "flip uploaded frames" setting must be re-checked on each
  device: use the Developer tools hint (hold printed text up to the
  camera; if it reads backwards in the processed thumbnail, toggle
  the setting until it reads correctly).

## Liveness test results

Hand-run spoof tests: one operator, one laptop webcam, one phone
screen, a few attempts.

- Single static frontal photo: **BLOCKED (TESTED)**.
- Wrong-direction head turn: **BLOCKED (TESTED)**.
- Photos shown in the order the app asked (straight, then turned):
  **BYPASSED after a few retries (TESTED)**.
- Pre-recorded video turning in the prompted direction:
  **BYPASSED (TESTED)**. An attacker who prepares one clip per
  direction passes reliably, because the direction is only one of
  two options.
- Printed photo: **NOT TESTED**.
- Deepfake or live-following video: **NOT TESTED**.

Statement: the head-turn challenge deters casual single-photo
attempts. It does not defend against an attacker with several
photos or a video of the enrolled person.

## Ways the system can be defeated or disrupted

1. **Photo sequence matching the prompt.** Attacker shows photos in
   the prompted order (straight, then turned). **TESTED, bypassed.**
   Reduce: stronger liveness (depth/IR camera or passive anti-spoof
   model); treat face as one weak factor only.
2. **Video replay of both directions.** Pre-recorded clips, one per
   direction; the challenge direction is only one of two options.
   **TESTED, bypassed.** Reduce: as item 1.
3. **Printed photo.** **NOT TESTED.** Reduce: test it; items 1–2
   suggest a prepared print sequence would likely behave like
   item 1, but that is not tested.
4. **Deepfake / live-following video.** **NOT TESTED.** Reduce:
   test it; assume a convincing real-time puppet defeats a
   direction-only challenge.
5. **Look-alikes, relatives, twins.** **NOT TESTED**; false accept
   rate is unknown because the threshold is uncalibrated. Reduce:
   calibrate the threshold on a large, varied real dataset and
   measure false accept/reject rates.
6. **RFID UID cloning — DESIGN LIMIT.** The RC522 reads only the
   card UID; UID-only cards can be copied with a phone and a
   rewritable card. A prepared attacker who has both a face
   recording and the card UID defeats both factors. Reduce:
   cryptographic-authentication cards or a phone-as-key factor.
7. **Stolen card plus spoofed face.** Follows from 1, 2 and 6. Reduce:
   items 1, 2 and 6.
8. **Network sniffing on the LAN — DESIGN LIMIT.** HTTP is plain.
   The HMAC stops forged or replayed device commands but does not
   hide data: card UIDs are visible, and the admin password and
   token are visible if the admin app is used over the network.
   Reduce: HTTPS via a reverse proxy for apps; plain HTTP only on
   the ESP32 LAN segment, or firmware TLS.
9. **ESP32 secret extraction — DESIGN LIMIT.** `DEVICE_SECRET` is
   stored in the firmware image in plain form and flash encryption
   and secure boot are not enabled. Anyone with physical access to
   the board can read it and then impersonate the device. Each
   device should have its own secret. Reduce: enable flash
   encryption + secure boot; unique secret per device.
10. **Tap during an open admin capture window is swallowed — DESIGN
    LIMIT.** A scan during a 30 s admin-initiated capture window is
    consumed by the enrollment flow instead of being evaluated
    normally (DENIED / `CARD_CAPTURED`). Availability only: the
    window is single-use and admin-initiated, and the next scan is
    evaluated normally. A legitimately granted session in that
    window is not granted; the admin should avoid opening a window
    while a live face session is expected.
10. **Relay bypass — DESIGN LIMIT.** The relay is not a safety
    device; someone with physical access can bypass it by rewiring.
    Reduce: certified safety circuit and emergency stop independent
    of this software for any machinery.
11. **Session hijack by denial — DESIGN LIMIT.** Any person who
    knows an employee ID can start a session for it, which cancels
    the other open session on the same device (rate limited to
    10 per minute per IP). Operators have no password; the attacker
    still needs a face and a card to get access, but can disrupt
    legitimate users. Reduce: authenticate operators before session
    start; alert on unexpected session starts/cancels.
12. **Lockout abuse — DESIGN LIMIT.** Repeated bad card scans lock a
    device for 60 s; repeated failed face attempts lock a user for
    60 s. Someone can cause denial of service for a user whose
    employee ID they know. Reduce: alerting on lockouts; review
    lockout policy (trade-off against brute-force protection).
13. **Server compromise — DESIGN LIMIT.** Face templates are
    encrypted, but the key is in `backend/.env` on the same machine;
    the database has no tamper protection or backup. Reduce: protect
    `.env` (OS permissions, separate secret store), backups,
    tamper-evident audit log forwarding.
14. **Process restart clears in-memory state — DESIGN LIMIT.**
    Rate limits, challenges and lockout counters that are not stored
    in the database are lost on restart; single process only.
    Reduce: persist counters where they matter; single-instance
    deployment discipline.
15. **Wi-Fi jamming or backend outage — DESIGN LIMIT.** The relay
    stays OFF (fail-safe) but access is denied; this is availability
    loss, not a bypass. Reduce: monitoring/alerts; treat as an
    availability risk, not a security boundary.
16. **Secrets exposure during development — DESIGN LIMIT.** A device
    secret and test identifiers were shared in an AI chat and tool
    logs during development. Rotate every device secret and admin
    password before real use. Reduce: rotation (above) plus treating
    all development credentials as compromised.
17. **Biometric data — DESIGN LIMIT.** Enrolled face templates are
    biometric data; consent, retention and deletion procedures are
    the operator's responsibility. Reduce: documented consent,
    retention period, and deletion procedure (the admin API supports
    deleting a template); handle per applicable biometric-privacy law.
18. **Admin reset — DESIGN LIMIT.** Wipes data when
    `ENABLE_ADMIN_RESET=true`; protected by admin password and typed
    phrase; keep disabled outside testing. Reduce: leave disabled in
    production; audit the single `ADMIN_RESET` log row it leaves behind.

## Implemented controls

- HMAC-signed device protocol (ESP32↔backend requests and signed
  responses; see `documentation/esp32_protocol.md`).
- Nonce replay protection (single-use device nonces, `NONCE_REPLAY`
  logged/rejected).
- Single-use sessions (only the face verify route, via
  `session_manager.mark_face_verified()`, can advance a session).
- Per-device and per-user lockouts (plus login lockout, per-IP start
  rate limit, per-session face attempt cap).
- Encrypted templates and secrets at rest (Fernet-encrypted face
  templates; device secrets encrypted in the DB; uploaded frames
  processed in memory only, never logged or saved).
- Relay default OFF with 10 s hard cap (`MAX_RELAY_SECONDS`).
- Admin token re-check on every request (DB-loaded user; disabled or
  demoted admins lose access immediately with 401, genuine operators
  get 403).
- Self-lockout guard (admins cannot disable/demote themselves or the
  last active admin: 409 `CANNOT_DISABLE_SELF` / `LAST_ADMIN`).
- Bounded in-memory state (rate-limit, login-failure and challenge
  stores expire old entries and are size-capped).
- Access logging (`GRANTED` / `DENIED` / `SECURITY_EVENT` /
  `FACE_VERIFIED` rows in `access_logs`).

## Required before real use

- HTTPS via a reverse proxy (HTTPS for apps; plain HTTP kept only on
  the LAN for the ESP32, or add TLS to the firmware).
- Calibrate the face threshold with a large and varied real dataset
  (measure false accept/reject rates; re-check per camera).
- Stronger credentials than UID cards (for example cards with
  cryptographic authentication).
- Consider a depth/IR camera or a passive anti-spoof model.
- Enable ESP32 flash encryption and secure boot and use a unique
  secret per device.
- Rotate all development secrets (device secrets and admin
  passwords — see item 16).
- A certified safety circuit and emergency stop for any machinery.
- Mains wiring by a qualified person.
- Backups and audit-log protection.
- Penetration test.
