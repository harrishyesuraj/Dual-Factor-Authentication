# ESP32 Protocol

Protocol between the ESP32 firmware (`esp32_firmware/`) and the
backend. The backend must implement exactly this.

All MACs are HMAC-SHA256 with `DEVICE_SECRET`, output lowercase hex,
computed over the UTF-8 string shown. The HMAC key is the UTF-8 bytes
of the `DEVICE_SECRET` string itself (for a 64-hex-char secret, the
64 ASCII bytes — the secret is **not** hex-decoded first). Fields are
joined with `|`. Empty values are empty strings. Integers are decimal
with no padding.

Transport is plain HTTP on the LAN
(`http://<BACKEND_HOST>:<BACKEND_PORT>`, Content-Type
`application/json`); HMAC provides authenticity. HTTPS can be added
later without changing the MAC strings.

## Endpoints

| # | Endpoint | Method | Purpose |
|---|---|---|---|
| 1 | `/api/device/heartbeat` | POST | Periodic liveness / state check |
| 2 | `/api/device/rfid` | POST | RFID card scan |

### 1) Heartbeat

Request JSON:

```json
{ "device_id": "...", "nonce": "<32hex>", "relay_state": "ON"|"OFF", "mac": "<hex>" }
```

Request MAC string:

```
"HEARTBEAT|" + device_id + "|" + nonce + "|" + relay_state
```

Response JSON:

```json
{ "device_id": "...", "nonce": "<echo>", "decision": "IDLE" | "AWAITING_RFID", "reason": "", "session_id": "<or empty>", "relay_seconds": 0, "mac": "<hex>" }
```

A heartbeat decision can never turn the relay on, even if it says
`GRANTED` (the firmware only accepts `IDLE` / `AWAITING_RFID` from
this endpoint and treats anything else as an invalid response).

### 2) RFID scan

Request JSON:

```json
{ "device_id": "...", "card_uid": "A1B2C3D4", "nonce": "<32hex>", "mac": "<hex>" }
```

Request MAC string:

```
"RFID|" + device_id + "|" + card_uid + "|" + nonce
```

Response JSON:

```json
{ "device_id": "...", "nonce": "<echo>", "decision": "GRANTED" | "DENIED", "reason": "<code or empty>", "session_id": "<or empty>", "relay_seconds": <int>, "mac": "<hex>" }
```

The firmware turns the relay on only when **all** of these hold:
a response was received; its HMAC is valid; its nonce equals the
pending request nonce; the request has not timed out;
`decision == "GRANTED"`; `session_id` is non-empty;
`relay_seconds > 0`. Duration is
`min(relay_seconds * 1000, MAX_RELAY_ON_MS)` with
`MAX_RELAY_ON_MS = 10000` in firmware `config.h`.

### 3) Response MAC (both endpoints)

```
"RESP|" + device_id + "|" + nonce + "|" + decision + "|" + reason + "|" + session_id + "|" + relay_seconds
```

## Fields

| Field | Type | Direction | Notes |
|---|---|---|---|
| `device_id` | string | both | e.g. `ESP32_001`; response must equal the device's own id |
| `nonce` | string, 32 lowercase hex | both | Device-generated per request (16 bytes from `esp_random()`); response echoes it |
| `relay_state` | `"ON"` / `"OFF"` | heartbeat request | Logical relay state at send time |
| `card_uid` | string, uppercase hex | RFID request | No separators, zero-padded per byte (8 chars for 4-byte UID, 14 for 7-byte) |
| `decision` | string | response | `IDLE`/`AWAITING_RFID` (heartbeat) or `GRANTED`/`DENIED` (RFID) |
| `reason` | string | response | Reason code below, or empty |
| `session_id` | string | response | Non-empty only meaningful on `GRANTED`; may be empty otherwise |
| `relay_seconds` | int | response | Requested on-duration in seconds; firmware clamps to 10 s max |
| `mac` | string, 64 lowercase hex | both | HMAC-SHA256 as defined above |

## Response validation (firmware)

All must pass, otherwise the response is invalid (logged, never
trusted, relay stays/goes OFF):

- HTTP status is 200.
- JSON parses and every field above is present with the right type.
- `device_id` equals the device's own id.
- `nonce` equals the nonce just sent (constant-time compare).
- `mac` is valid (constant-time compare).
- `decision` is a known value for that endpoint.

## Reason codes and LCD line-2 text

LCD line 2 is max 16 chars; the firmware maps reason codes as follows:

| Reason code | LCD line 2 |
|---|---|
| `NO_SESSION` | `No face session` |
| `SESSION_EXPIRED` | `Session expired` |
| `UNKNOWN_CARD` | `Unknown card` |
| `CARD_USER_MISMATCH` | `Wrong card` |
| `CARD_DISABLED` | `Card disabled` |
| `CARD_CAPTURED` | `Capturing` |
| `LOCKED_OUT` | `Locked out` |
| `SERVER_ERROR` | `Server error` |
| anything else (incl. empty) | `Denied` |

## Test vectors

Computed with Python `hmac`/`hashlib` using secret
`test-secret-0123456789abcdef` (key = UTF-8 bytes of that string), so
the backend can be verified against the firmware.

```python
import hashlib, hmac
s = b"test-secret-0123456789abcdef"
f = lambda m: hmac.new(s, m.encode(), hashlib.sha256).hexdigest()
```

### Vector 1 — heartbeat request + response

- Request MAC string:
  `HEARTBEAT|ESP32_001|0123456789abcdef0123456789abcdef|OFF`
- Request `mac`:
  `1ebe724c0bc66ea1ab776565fcac18ab3f5acb5b2748dc2a749bf10db97f6bef`
- Response MAC string:
  `RESP|ESP32_001|0123456789abcdef0123456789abcdef|AWAITING_RFID|||0`
- Response `mac`:
  `873885ab33d64d1cfb3d15392654d070ab4a1ea896faf483a84016c52f9be0c4`

### Vector 2 — RFID request + response

- Request MAC string:
  `RFID|ESP32_001|A1B2C3D4|fedcba9876543210fedcba9876543210`
- Request `mac`:
  `b8ef71f6f5381c4561046669b91f17f5b085d710bc81d7f9018990f7cfbbbdb1`
- Response MAC string:
  `RESP|ESP32_001|fedcba9876543210fedcba9876543210|GRANTED||AUTH_1025|10`
- Response `mac`:
  `406b7ce64bdc58052216f13a42a40474a9266574fe88ede4300ed1d75466c0cb`
