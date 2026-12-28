# Dual-Factor Authentication (RFID + Face)

> Working prototype. Not production-ready. Not safe to connect to
> machinery or mains loads without the steps listed under "Required
> before real use" in
> [`documentation/security_status.md`](documentation/security_status.md)
> (see also [`documentation/known_issues.md`](documentation/known_issues.md)).

A local dual-factor access-control prototype: an operator enters an
employee ID in a Flutter app, passes **face verification with a
head-turn liveness challenge** (backend-side OpenCV YuNet + SFace),
then taps an RFID card at an ESP32 reader. Only after both factors
does the backend authorize the ESP32 to switch a relay for a few
seconds. The app never touches the relay directly, and the ESP32
only acts on HMAC-signed backend decisions.

> **Status: prototype / educational.** Read
> [`documentation/security_status.md`](documentation/security_status.md)
> before trusting it with anything — it is **not** production-ready
> or certified for controlling real machinery.

## Downloads

| Platform | File | Notes |
|---|---|---|
| Windows | `.zip` from [Releases](/releases/latest) | Extract and run the exe |
| Android | `.apk` from [Releases](/releases/latest) | Sideload on device |
| Linux / iOS | build from source | See Quick-start below |

## Architecture

```
┌──────────────────┐   employee ID + face frames    ┌───────────────────────┐
│  Flutter app     │ ─────────────────────────────▶ │  Python backend       │
│  (operator +     │ ◀───────────────────────────── │  FastAPI + SQLite     │
│   admin UI)      │   session status / result      │  OpenCV face engine   │
└──────────────────┘                                │  (YuNet + SFace)      │
        ▲                                           └───────────┬───────────┘
        │ admin JWT (HTTPS recommended in real use)             │ HMAC-signed
        ▼                                                       │ decisions /
┌──────────────────┐                                            │ heartbeat
│  Admin browser/  │                                ┌────────────▼──────────┐
│  app screens     │                                │  ESP32 firmware       │
└──────────────────┘                                │  RC522 RFID + relay   │
                                                  └───────────────────────┘
```

- `backend/` — FastAPI app, SQLite DB, face engine, admin/operator/device APIs.
- `Flutter_application/` — operator flow + admin screens (users, cards, face enrollment, devices, logs); camera capture only, no on-device ML.
- `esp32_firmware/` — PlatformIO firmware: RFID reader, relay control, HMAC device protocol.
- `documentation/` — API protocol, face verification, app overview, security status.

## Prerequisites

- Python 3.11+ (backend), with `pip`.
- Flutter SDK (stable) for the app; Windows desktop additionally needs
  Visual Studio with “Desktop development with C++” + Developer Mode.
- PlatformIO (VS Code extension or CLI) + ESP32 toolchain for firmware.
- A webcam (operator/enrollment), an ESP32 + RC522 RFID reader + relay
  module for the hardware path.
- Internet access once, to download the two ONNX face models
  (SHA-256 checked against `backend/models/models.lock.json`).

## First-time setup

### Backend

```powershell
cd backend
py -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
Copy-Item .env.example .env   # then edit .env: JWT_SECRET (>= 32 chars)
                              # and APP_ENCRYPTION_KEY (Fernet key)
.\.venv\Scripts\python.exe -m scripts.download_models
```

### Flutter app

```powershell
cd Flutter_application
flutter pub get
flutter run            # Windows desktop, or connect a phone/emulator
```

Default backend URL: `http://10.0.2.2:8000` on Android emulator,
`http://127.0.0.1:8000` elsewhere — change it in the app’s Settings
screen when the backend runs on another machine (use the laptop’s LAN
IP, and allow port 8000 through Windows Firewall).

### Firmware

```powershell
cd esp32_firmware
Copy-Item src\secrets.example.h src\secrets.h   # fill Wi-Fi + backend URL + device secret (`secrets.h` is gitignored)
pio run            # build
pio run -t upload  # flash (adjust port/env in platformio.ini)
```

Wiring details: [`documentation/hardware_connections.md`](documentation/hardware_connections.md).
Wire protocol: [`documentation/esp32_protocol.md`](documentation/esp32_protocol.md).

## Running

Backend (checks venv/`.env`/models, prints LAN IPs + firewall hint):

```powershell
.\scripts\dev_start_backend.ps1        # from the repo root
# equivalent core command, from backend/:
.\.venv\Scripts\python.exe -m uvicorn main:app --host 0.0.0.0 --port 8000
```

Then run the Flutter app (`flutter run`) and power the ESP32. Flow:
Welcome → enter employee ID → face verification (follow the arrow:
look straight, then turn as prompted) → tap card at the reader →
result screen. Admin screens are behind the **Admin** button on the
Welcome screen (admin employee ID + password).

## Tests

```powershell
# Backend (from backend/, venv active)
python -m pytest -q

# Flutter (from Flutter_application/)
flutter analyze
flutter test
flutter build windows --debug
flutter build apk --debug   # needs an Android SDK
```

## Security status and known limits

Implemented: HMAC-signed device protocol with nonce replay
protection, single-use sessions, attempt lockouts, Fernet-encrypted
face templates, relay default-OFF with a hard time cap, and
per-request DB re-checks of admin tokens (disabled/demoted admins
lose access immediately).

Known limits (honest summary): head-turn liveness does **not** stop
a live-following video or deepfake; the face-match threshold is
uncalibrated until measured on real data; traffic is plain HTTP on
the LAN (card UIDs and admin tokens are visible to anyone sniffing
the network); UID-only RFID cards can be cloned; rate-limit/challenge
state is in-memory in a single process; there is no audit
tamper-protection and no backups.

**Required before any real use:** HTTPS via a reverse proxy for apps
(and firmware TLS or a trusted LAN for the ESP32), threshold
calibration with real data, stronger credentials than UID cards, a
certified safety circuit + emergency stop for any machinery, and
mains wiring by a qualified person.

Full details: [`documentation/security_status.md`](documentation/security_status.md).
API reference: [`documentation/api_documentation.md`](documentation/api_documentation.md).
