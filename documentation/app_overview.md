# App Overview (Phase 4A operator app + Phase 4B admin)

The Flutter app in `Flutter_application/` is the operator-facing half
of the dual-factor system: employee ID → face verification (with a
head-turn liveness challenge) → wait for the RFID scan at the ESP32
reader → result. **The app can never switch the relay.** It only talks
to the backend; the backend authorizes the ESP32, and the app displays
the resulting status. Phase 4B adds admin screens (users/cards/face
enrollment/devices/logs — see the Phase 4B section below). There is no
on-device ML or face detection in either phase.

## Architecture

```
lib/
  main.dart               ProviderScope entry point
  app.dart                Riverpod providers, GoRouter, theme
  core/
    platform_defaults.dart  Default backend URL per platform
    failures.dart           Typed failures (network/timeout/http/parse)
    api_models.dart         JSON models for health/start/status/cancel/
                            face challenge/face verify
    api_client.dart         Dio client (timeouts 5s/15s/30s, no logging
                            interceptors; multipart field "frames")
  features/
    settings/               AppSettings model+validation, repository
                            (shared_preferences), settings screen
    camera/                 CameraService interface + camera-package
                            implementation (camera_desktop on desktop),
                            capture_plan.dart (ALL timing constants +
                            direction arrow), frame_processor.dart
                            (isolate: EXIF bake, optional flip, width
                            <= 960, JPEG q85)
    auth_flow/              models (states + friendly messages),
                            repository, controller (pure-Dart state
                            machine), screens: welcome, face,
                            rfid_wait, result
    dev_tools/              Developer tools screen (see below)
test/ mirrors lib/ (api client, controller, capture plan + arrow,
frame processor, settings validation, widget tests, shared fakes)
```

Flow states: `idle → starting → preparingChallenge → capturing →
uploading → faceVerified → awaitingCard → granted | denied | expired |
cancelled`, with `faceFailed(reason, attemptsLeft)` retryable and
`error` for recoverable problems. Polling every 1s while awaiting a
card stops on terminal status, on leaving the screen, on app
backgrounding, and on controller dispose. **Cancel** is available on
every in-progress screen and also fires (best effort) when the user
navigates back. Face-verification failures that the backend reports as
HTTP 200 decisions are shown with a friendly per-reason message;
`FACE_NOT_ENROLLED` and exhausted attempts go straight to the denied
result.

### Direction arrow and mirroring

The preview is mirrored like a selfie for front cameras (a `Transform`
on Android/iOS; `camera_desktop` handles mirroring itself on desktop).
Uploaded frames are **not** mirrored unless the flip setting is on.
The on-screen arrow comes from one function,
`arrowFor(direction, previewIsMirrored)` in `capture_plan.dart`,
unit-tested for all four combinations: in a mirrored preview
`TURN_LEFT` points to the screen's left (the user's own left is on the
screen's left in a mirror) and `TURN_RIGHT` to the screen's right; an
unmirrored preview reverses both. Prompt text is always explicit:
"Turn your head to YOUR LEFT" / "Turn your head to YOUR RIGHT".

## Settings (shared_preferences)

- **Backend base URL** — defaults: Android emulator
  `http://10.0.2.2:8000`; Windows/Linux/iOS `http://127.0.0.1:8000`
  (a real phone needs the laptop's LAN IP, e.g.
  `http://192.168.1.10:8000`). Validated: http/https with a host. A
  warning banner appears for plain http to non-local hosts.
- **Device ID** — default `ESP32_001`; same pattern as the backend
  (`[A-Za-z0-9_-]{1,32}`).
- **Camera selection** — default front camera if present, else the
  first camera; stored by platform camera name.
- **Flip uploaded frames horizontally** — default OFF. The backend
  expects unmirrored frames but some front cameras/drivers deliver
  mirrored ones; with mirrored uploads the head-turn check fails even
  when the user turned correctly. Help text in-app: "Turn this on only
  if you turn your head correctly but verification keeps failing with
  a liveness error." Verify with Developer tools (below) before
  toggling.
- **Test connection** — calls `GET /health` and shows OK/failed.

## Capture plan (all constants in `lib/features/camera/capture_plan.dart`)

1. "Look straight at the camera" — wait 1500 ms, capture 2 frames
   500 ms apart.
2. Wait 800 ms, then "Turn your head to YOUR LEFT/RIGHT" — capture 3
   frames 600 ms apart.
3. Total 5 frames (backend accepts 3..6). With backend liveness mode
   off (null direction) the plan is front-only, 3 frames.

Each frame is processed in an isolate (`compute`): EXIF orientation
baked, optional horizontal flip (setting), resized to width ≤ 960,
JPEG quality 85, order preserved. Frames are uploaded as multipart
field `frames`. Captured temp files are deleted immediately after
reading their bytes; frames are never saved to the gallery, never
logged, and are dropped from memory after upload.

## Developer tools (Settings → Developer tools)

Lists cameras; pings `/health`; shows app version and the effective
settings. "Capture test frame" runs one frame through the exact
upload processing (including the flip setting), then shows a small
thumbnail **from memory only** — the processed bytes that would be
uploaded — plus byte size, pixel dimensions, JPEG validity and the
processing applied. Nothing is saved or shared. Hint shown on screen:
"Hold printed text up to the camera. If it reads backwards here, the
upload is mirrored; toggle the flip setting until it reads correctly."

## Running it

Prereqs: Flutter 3.50.3 / Dart 3.14.3 (this machine), backend running
(see `documentation/api_documentation.md`), face models installed
(`python -m scripts.download_models` in `backend/`).

### Windows (desktop)

```powershell
Set-Location Flutter_application
flutter run -d windows
```

Desktop cameras come from `camera_desktop` 2.0.0 (just add it next to
`camera` in pubspec — no other setup on Windows). Building Windows
also needs Visual Studio with the "Desktop development with C++"
workload and Windows Developer Mode enabled (symlink support for
plugins). `flutter build windows --debug` succeeded on this machine
in Phase 4B. `flutter build apk --debug` could not run in Phase 4B
because no Android SDK is installed (`No Android SDK found`); install
Android Studio / set `ANDROID_HOME` before building for Android.

### Android phone (real device)

1. Start the backend bound to all interfaces on the laptop:
   `uvicorn main:app --host 0.0.0.0 --port 8000` (from `backend/`,
   with the venv active).
2. Allow inbound TCP 8000 through Windows Firewall (same private
   network for laptop and phone).
3. On the phone, in the app's Settings, set the backend URL to the
   laptop's LAN IP, e.g. `http://192.168.1.10:8000`.
4. `flutter run` with the phone connected (USB debugging) or
   `flutter build apk --debug`.

The Android emulator default `http://10.0.2.2:8000` reaches the host
loopback and needs no firewall change. Cleartext HTTP is allowed only
in the debug manifest (`android/app/src/debug/AndroidManifest.xml`);
the release manifest contains no cleartext opt-in.

### iOS / Linux notes

- iOS: `NSCameraUsageDescription` is set and local-network HTTP uses
  only `NSAllowsLocalNetworking` (never `NSAllowsArbitraryLoads`).
  iOS could not be built or tested on this Windows machine.
- Linux: `camera_desktop` needs GStreamer development libraries
  (`libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
  gstreamer1.0-plugins-good` on Debian/Ubuntu). Not built here.

## Known limits / NOT verified

- Real camera behaviour on **every** platform (permissions, preview
  mirroring, capture) — unverified; only the capture-plan timing,
  frame processing and UI logic are unit/widget tested with fakes.
- Frame orientation/mirroring on real phones; the flip setting exists
  precisely because this is device-dependent. Use Developer tools.
- Live integration against a real backend (tests use a fake HTTP
  adapter and fake repositories).
- iOS and Linux builds (not attempted); Android build on this machine
  (no Android SDK — see above). Windows debug build verified in 4B.
- UX details on real devices (layout, readability, timing feel).
- The backend must be reachable and the ESP32 online for a session to
  start; operators have no login token in this phase (employee ID
  only), matching the backend's current operator API.

## Phase 4B — Admin features

Entry point: **Admin** button on the Welcome screen → `/admin/login`.
Admin UI lives in `lib/features/admin/` (`admin_models.dart`,
`admin_api_client.dart`, `admin_session.dart`, `admin_providers.dart`,
`enrollment_plan.dart`, `enrollment_controller.dart`,
`admin_widgets.dart`, `card_uid.dart`, `screens/`). The app still
never switches the relay and does no on-device face detection; admin
screens only call the existing backend admin API.

### Session and token handling (security-critical)

- Login is `POST /api/admin/login {employee_id, password}`. An
  **operator** login authenticates at the backend but is rejected by
  the app with "Admin access required" and the token is **not stored**.
- The admin token is kept **only in Riverpod memory**
  (`AdminSessionController` state). It is set as an
  `Authorization: Bearer <token>` header per request; it is never
  written to SharedPreferences/files, never logged, and the password
  field is cleared after every submit.
- Any authenticated **401** clears the session (message: "Session
  expired. Please log in again.") and bumps an epoch counter that
  invalidates all admin data providers. Any **403** clears with
  "Admin access required". Data providers return empty results while
  logged out, without calling the API.
- **Auto-logout:** if the app is backgrounded for more than 5 minutes
  and then resumed, the session is cleared (same epoch invalidation).

### Screens

Routes (guarded; unauthenticated → `/admin/login`):
`/admin/users`, `/admin/users/:userId`, `/admin/users/:userId/enroll`,
`/admin/devices`, `/admin/logs`. The shell uses a `NavigationRail` at
≥800 px wide and a bottom navigation bar below that, with a logout
action.

- **Users** — search (name/employee ID, filtered client-side over the
  full list the backend returns), status filter chips, create user
  (employee ID, name, role operator/admin dropdown, optional password
  ≥8 chars), tap through to detail.
- **User detail** — rename (sends only the changed `name`), enable /
  disable user (`status` only), cards list, add card (UID normalized
  by stripping whitespace/colons/dashes and uppercasing; must be
  8/14/20 hex chars), enable/disable card (patched by card UID), face
  enrollment status (enrolled + date — the backend returns **no**
  template count), delete enrolled face (with confirmation).
- **Devices** — create device returns the device secret **once**: it
  is shown in a modal dialog with Copy + a "shown once / never shown
  again" warning, held only in dialog-local state, and cleared on
  dismiss. It is never stored in providers/models or logged, and list
  responses never contain it (the `DeviceInfo` model has no secret
  field). Rotating the secret (`POST .../rotate-secret`) uses the same
  one-time dialog. Enable/disable via `PATCH` status; online state,
  last seen, relay state and IP are displayed.
- **Logs** — filters by user, device and result
  (GRANTED/DENIED/SECURITY_EVENT), 50 entries per page with
  previous/next and total count; tapping an entry opens a detail
  sheet with all fields.

Error mapping matches the backend contract: 409/404 plain-sentence
details are shown verbatim, 422 (validation-array detail) becomes a
generic "check the entered values" message, 401/403 map to the
session messages above.

### Face enrollment (admin)

From User detail → **Enroll face**. Guidance shown before capture:
bright even light (no backlight), whole head and shoulders centered,
look straight at the camera, do not turn your head, no hats/sunglasses
or hair covering the face. Flow (`enrollment_controller.dart`, all
constants in `enrollment_plan.dart`): 3-2-1 countdown (1 s steps),
then 5 front-only frames 700 ms apart, processed like operator frames
(960 px cap, JPEG q85, flip setting honoured), uploaded as multipart
field `frames` to `POST /api/admin/users/{id}/face/enroll`. Enrollment
is **all-or-nothing**: the backend returns `201 {user_id, enrolled,
created_at}` on success or a single HTTP error code (e.g. `422
FACE_NOT_FRONT`, `409 DUPLICATE_FACE` → "This face is already enrolled
for another user." — never naming the other user). There is no
per-image rejected list in the backend contract. Frames live only in
memory, are cleared after processing/upload, and are never saved or
logged. After success the user-detail face status is re-fetched.

### Phase 4B fixes included

- **Settings dropdown overflow:** every dropdown (`isExpanded: true`,
  incl. Settings camera picker, logs filters, role picker) so the
  selected-value row cannot overflow a narrow (320 px) screen;
  widget-tested at 320 px.
- **Desktop camera `no_frame`:** `CameraServiceImpl.initialize()`
  waits ~300 ms and discards one probe frame (best-effort); real
  captures retry via `takePictureWithRetry` (5 attempts, 300 ms
  apart). Exhaustion shows exactly: "The camera is not ready. Close
  other apps that use the camera (for example the Windows Camera
  app) and try again."

### Verification (Phase 4B, this machine)

`flutter analyze` — 0 issues. `flutter test` — 80 passed (incl. the
new admin API/session/enrollment/card-UID/widget tests using fake
HTTP adapters and a fake camera/clock). `flutter build windows
--debug` — succeeded. `flutter build apk --debug` — blocked, no
Android SDK installed.

NOT verified in 4B: real-camera enrollment quality or a live backend
end-to-end run; real faces (accuracy/thresholds, webcam pose demo
against a real camera); liveness/spoof resistance with real cameras;
Android/iOS/Linux builds; UX on real devices.
