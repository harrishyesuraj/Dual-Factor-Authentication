"""ESP32 simulator CLI: behaves like the real firmware so the backend
can be tested without hardware.

Usage:
  python tools/esp32_simulator.py --device-id ESP32_001 --secret <64-hex>
Commands on stdin:  "scan <UID>"   "quit"
Sends a heartbeat every 2 s in a background thread, builds protocol
MACs, verifies responses exactly like the firmware, and applies the
firmware relay rule (relay ON only for a valid, nonce-matching
GRANTED with non-empty session_id and relay_seconds > 0, capped 10 s).
"""

import argparse
import hashlib
import hmac
import secrets
import sys
import threading
import time

import httpx

REASON_TO_LCD = {
    "NO_SESSION": "No face session",
    "SESSION_EXPIRED": "Session expired",
    "UNKNOWN_CARD": "Unknown card",
    "CARD_USER_MISMATCH": "Wrong card",
    "CARD_DISABLED": "Card disabled",
    "LOCKED_OUT": "Locked out",
    "SERVER_ERROR": "Server error",
}

HEARTBEAT_DECISIONS = {"IDLE", "AWAITING_RFID"}
RFID_DECISIONS = {"GRANTED", "DENIED"}


def compute_mac(secret: str, message: str) -> str:
    return hmac.new(
        secret.encode("utf-8"), message.encode("utf-8"), hashlib.sha256
    ).hexdigest()


def new_nonce() -> str:
    return secrets.token_hex(16)


def reason_to_lcd_text(reason: str) -> str:
    return REASON_TO_LCD.get(reason, "Denied")


def build_heartbeat_payload(device_id, secret, relay_state, nonce=None):
    nonce = nonce or new_nonce()
    message = f"HEARTBEAT|{device_id}|{nonce}|{relay_state}"
    payload = {
        "device_id": device_id,
        "nonce": nonce,
        "relay_state": relay_state,
        "mac": compute_mac(secret, message),
    }
    return payload, nonce


def build_rfid_payload(device_id, secret, card_uid, nonce=None):
    nonce = nonce or new_nonce()
    message = f"RFID|{device_id}|{card_uid}|{nonce}"
    payload = {
        "device_id": device_id,
        "card_uid": card_uid,
        "nonce": nonce,
        "mac": compute_mac(secret, message),
    }
    return payload, nonce


def verify_response(data, expected_nonce, device_id, secret, allowed_decisions):
    """Firmware-style validation: fields, device_id, nonce echo, MAC, decision."""
    if not isinstance(data, dict):
        return False
    try:
        if data["device_id"] != device_id:
            return False
        if not hmac.compare_digest(str(data["nonce"]), expected_nonce):
            return False
        if data["decision"] not in allowed_decisions:
            return False
        message = (
            f"RESP|{data['device_id']}|{data['nonce']}|{data['decision']}"
            f"|{data['reason']}|{data['session_id']}|{data['relay_seconds']}"
        )
        return hmac.compare_digest(compute_mac(secret, message), str(data["mac"]))
    except (KeyError, TypeError):
        return False


def relay_seconds_to_apply(valid: bool, data) -> int:
    """Firmware relay rule: valid GRANTED + session + seconds>0, capped 10."""
    if not valid or not isinstance(data, dict):
        return 0
    if data.get("decision") != "GRANTED":
        return 0
    if not data.get("session_id"):
        return 0
    seconds = data.get("relay_seconds")
    if not isinstance(seconds, int) or seconds <= 0:
        return 0
    return min(seconds, 10)


class Esp32Simulator:
    def __init__(self, host: str, device_id: str, secret: str):
        self.host = host.rstrip("/")
        self.device_id = device_id
        self.secret = secret
        self._stop = threading.Event()
        self._print_lock = threading.Lock()
        self._relay_lock = threading.Lock()
        self._relay_on = False
        self._relay_timer: threading.Timer | None = None

    def print(self, line: str) -> None:
        with self._print_lock:
            print(line, flush=True)

    def print_lcd(self, line1: str, line2: str) -> None:
        self.print(f"LCD: {line1} / {line2}")

    def relay_state(self) -> str:
        with self._relay_lock:
            return "ON" if self._relay_on else "OFF"

    def _post(self, path: str, payload: dict):
        with httpx.Client(timeout=3.0) as client:
            response = client.post(f"{self.host}{path}", json=payload)
        if response.status_code != 200:
            self.print(f"[NET] HTTP {response.status_code} (response ignored)")
            return None
        return response.json()

    # -- relay -----------------------------------------------------------
    def turn_relay_on(self, seconds: int) -> None:
        with self._relay_lock:
            if self._relay_timer is not None:
                self._relay_timer.cancel()
            self._relay_on = True
            self._relay_timer = threading.Timer(seconds, self._relay_timer_expired)
            self._relay_timer.daemon = True
            self._relay_timer.start()
        self.print(f"RELAY ON for {seconds} s")

    def _relay_timer_expired(self) -> None:
        with self._relay_lock:
            was_on = self._relay_on
            self._relay_on = False
            self._relay_timer = None
        if was_on:
            self.print("RELAY OFF")

    def turn_relay_off(self) -> None:
        with self._relay_lock:
            was_on = self._relay_on
            self._relay_on = False
            if self._relay_timer is not None:
                self._relay_timer.cancel()
                self._relay_timer = None
        if was_on:
            self.print("RELAY OFF")

    # -- heartbeat thread --------------------------------------------------
    def heartbeat_loop(self) -> None:
        while not self._stop.is_set():
            try:
                payload, nonce = build_heartbeat_payload(
                    self.device_id, self.secret, self.relay_state()
                )
                data = self._post("/api/device/heartbeat", payload)
                if data is not None:
                    if verify_response(
                        data, nonce, self.device_id, self.secret, HEARTBEAT_DECISIONS
                    ):
                        self.print(f"[HB] {data['decision']}")
                        if data["decision"] == "AWAITING_RFID":
                            self.print_lcd("Face Verified", "Scan RFID Card")
                        else:
                            self.print_lcd("System Ready", "Start in app")
                    else:
                        self.print("[SEC] Invalid response (ignored)")
            except httpx.HTTPError as exc:
                self.print(f"[NET] heartbeat failed: {exc.__class__.__name__}")
            self._stop.wait(2.0)

    # -- RFID scan (main thread) -------------------------------------------
    def scan_card(self, card_uid: str) -> None:
        card_uid = card_uid.upper()
        self.print(f"[RFID] UID={card_uid}")
        self.print_lcd("Checking Card", "Please wait")
        payload, nonce = build_rfid_payload(
            self.device_id, self.secret, card_uid
        )
        try:
            data = self._post("/api/device/rfid", payload)
        except httpx.HTTPError as exc:
            self.print(f"[NET] rfid request failed: {exc.__class__.__name__}")
            data = None

        valid = data is not None and verify_response(
            data, nonce, self.device_id, self.secret, RFID_DECISIONS
        )
        if not valid:
            self.print("[SEC] Invalid response (ignored)")
            self.turn_relay_off()
            self.print_lcd("Access Denied", reason_to_lcd_text("SERVER_ERROR"))
            return

        if data["decision"] == "DENIED":
            self.print(f"[AUTH] DENIED reason={data.get('reason', '')}")
            self.turn_relay_off()
            self.print_lcd(
                "Access Denied", reason_to_lcd_text(str(data.get("reason", "")))
            )
            return

        seconds = relay_seconds_to_apply(valid, data)
        if seconds <= 0:
            self.print("[SEC] GRANTED rejected: missing session_id or "
                       "relay_seconds (response ignored)")
            self.turn_relay_off()
            self.print_lcd("Access Denied", reason_to_lcd_text("SERVER_ERROR"))
            return

        self.print(f"[AUTH] GRANTED session={data.get('session_id', '')}")
        self.print_lcd("Access Granted", "Relay: ON")
        self.turn_relay_on(seconds)

    def run(self) -> int:
        thread = threading.Thread(
            target=self.heartbeat_loop, daemon=True, name="heartbeat"
        )
        thread.start()
        self.print("[BOOT] ESP32 simulator started (relay OFF)")
        try:
            for line in sys.stdin:
                parts = line.strip().split()
                if not parts:
                    continue
                command = parts[0].lower()
                if command in ("quit", "exit"):
                    break
                if command == "scan" and len(parts) == 2:
                    self.scan_card(parts[1])
                else:
                    self.print("Commands: scan <UID> | quit")
        except KeyboardInterrupt:
            pass
        self._stop.set()
        self.turn_relay_off()
        thread.join(timeout=3.0)
        return 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="ESP32 firmware simulator")
    parser.add_argument("--host", default="http://127.0.0.1:8000")
    parser.add_argument("--device-id", default="ESP32_001")
    parser.add_argument("--secret", required=True,
                        help="device secret (64 hex chars)")
    args = parser.parse_args(argv)
    simulator = Esp32Simulator(args.host, args.device_id, args.secret)
    return simulator.run()


if __name__ == "__main__":
    sys.exit(main())
