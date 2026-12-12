# App Overview (Phase 4A — Flutter operator app)

The Flutter app in `Flutter_application/` is the operator-facing half
of the dual-factor system: employee ID → face verification (with a
head-turn liveness challenge) → wait for the RFID scan at the ESP32
reader → result. **The app can never switch the relay.** It only talks
to the backend; the backend authorizes the ESP32, and the app displays
the resulting status. There are no admin screens in this phase (Phase
4B) and no on-device ML or face detection.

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
plugins). On this machine both were missing at Phase 4A time, so
`flutter build windows --debug` could not complete (see final report).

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
- iOS and Linux builds (not attempted); Windows/Android builds on
  this machine (toolchains missing — see report).
- UX details on real devices (layout, readability, timing feel).
- The backend must be reachable and the ESP32 online for a session to
  start; operators have no login token in this phase (employee ID
  only), matching the backend's current operator API.
