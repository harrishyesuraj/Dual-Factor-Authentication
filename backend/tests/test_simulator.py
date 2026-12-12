"""esp32_simulator pure helpers (MAC building, verification, relay rule)."""

import importlib.util
from pathlib import Path

from conftest import TEST_SECRET
from security.authorization import sign_response, verify_mac

_spec = importlib.util.spec_from_file_location(
    "esp32_simulator",
    Path(__file__).resolve().parent.parent / "tools" / "esp32_simulator.py",
)
simulator = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(simulator)


def test_simulator_heartbeat_mac_vector():
    payload, _nonce = simulator.build_heartbeat_payload(
        "ESP32_001",
        TEST_SECRET,
        "OFF",
        nonce="0123456789abcdef0123456789abcdef",
    )
    assert payload["mac"] == (
        "1ebe724c0bc66ea1ab776565fcac18ab3f5acb5b2748dc2a749bf10db97f6bef"
    )


def test_simulator_rfid_mac_vector():
    payload, _nonce = simulator.build_rfid_payload(
        "ESP32_001",
        TEST_SECRET,
        "A1B2C3D4",
        nonce="fedcba9876543210fedcba9876543210",
    )
    assert payload["mac"] == (
        "b8ef71f6f5381c4561046669b91f17f5b085d710bc81d7f9018990f7cfbbbdb1"
    )


def test_simulator_verifies_backend_response():
    nonce = "fedcba9876543210fedcba9876543210"
    signed = sign_response(TEST_SECRET, "ESP32_001", nonce, "GRANTED", "", "AUTH_1025", 10)
    assert signed["mac"] == (
        "406b7ce64bdc58052216f13a42a40474a9266574fe88ede4300ed1d75466c0cb"
    )
    assert verify_mac(TEST_SECRET, "RESP|ESP32_001|" + nonce + "|GRANTED||AUTH_1025|10", signed["mac"])
    assert simulator.verify_response(signed, nonce, "ESP32_001", TEST_SECRET, simulator.RFID_DECISIONS)
    # Tampered MAC / wrong nonce must be rejected like the firmware.
    tampered = dict(signed, mac="0" * 64)
    assert not simulator.verify_response(tampered, nonce, "ESP32_001", TEST_SECRET, simulator.RFID_DECISIONS)
    assert not simulator.verify_response(signed, "0" * 32, "ESP32_001", TEST_SECRET, simulator.RFID_DECISIONS)
    # GRANTED is not a known heartbeat decision.
    assert not simulator.verify_response(signed, nonce, "ESP32_001", TEST_SECRET, simulator.HEARTBEAT_DECISIONS)


def test_simulator_relay_rule():
    base = {"decision": "GRANTED", "session_id": "AUTH_1", "relay_seconds": 5}
    assert simulator.relay_seconds_to_apply(True, base) == 5
    assert simulator.relay_seconds_to_apply(True, dict(base, relay_seconds=99)) == 10
    assert simulator.relay_seconds_to_apply(False, base) == 0
    assert simulator.relay_seconds_to_apply(True, dict(base, session_id="")) == 0
    assert simulator.relay_seconds_to_apply(True, dict(base, relay_seconds=0)) == 0
    assert simulator.relay_seconds_to_apply(True, dict(base, decision="DENIED")) == 0


def test_simulator_reason_lcd_mapping():
    assert simulator.reason_to_lcd_text("NO_SESSION") == "No face session"
    assert simulator.reason_to_lcd_text("SESSION_EXPIRED") == "Session expired"
    assert simulator.reason_to_lcd_text("UNKNOWN_CARD") == "Unknown card"
    assert simulator.reason_to_lcd_text("CARD_USER_MISMATCH") == "Wrong card"
    assert simulator.reason_to_lcd_text("CARD_DISABLED") == "Card disabled"
    assert simulator.reason_to_lcd_text("LOCKED_OUT") == "Locked out"
    assert simulator.reason_to_lcd_text("SERVER_ERROR") == "Server error"
    assert simulator.reason_to_lcd_text("WHATEVER") == "Denied"
    assert simulator.reason_to_lcd_text("") == "Denied"
