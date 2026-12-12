"""Protocol test vectors (documentation/esp32_protocol.md)."""

from conftest import (
    DEVICE_ID,
    TEST_SECRET,
    make_device,
    signed_rfid,
    verify_response_mac,
)
from security.authorization import compute_mac, sign_response

VECTORS = [
    (
        "HEARTBEAT|ESP32_001|0123456789abcdef0123456789abcdef|OFF",
        "1ebe724c0bc66ea1ab776565fcac18ab3f5acb5b2748dc2a749bf10db97f6bef",
    ),
    (
        "RESP|ESP32_001|0123456789abcdef0123456789abcdef|AWAITING_RFID|||0",
        "873885ab33d64d1cfb3d15392654d070ab4a1ea896faf483a84016c52f9be0c4",
    ),
    (
        "RFID|ESP32_001|A1B2C3D4|fedcba9876543210fedcba9876543210",
        "b8ef71f6f5381c4561046669b91f17f5b085d710bc81d7f9018990f7cfbbbdb1",
    ),
    (
        "RESP|ESP32_001|fedcba9876543210fedcba9876543210|GRANTED||AUTH_1025|10",
        "406b7ce64bdc58052216f13a42a40474a9266574fe88ede4300ed1d75466c0cb",
    ),
]


def test_compute_mac_vectors():
    for message, expected in VECTORS:
        assert compute_mac(TEST_SECRET, message) == expected


def test_sign_response_granted_vector():
    signed = sign_response(
        TEST_SECRET,
        "ESP32_001",
        "fedcba9876543210fedcba9876543210",
        "GRANTED",
        "",
        "AUTH_1025",
        10,
    )
    assert signed["mac"] == (
        "406b7ce64bdc58052216f13a42a40474a9266574fe88ede4300ed1d75466c0cb"
    )
    assert verify_response_mac(signed)


def test_heartbeat_vector_wire(client, db):
    make_device(db, secret=TEST_SECRET)
    response = client.post(
        "/api/device/heartbeat",
        json={
            "device_id": "ESP32_001",
            "nonce": "0123456789abcdef0123456789abcdef",
            "relay_state": "OFF",
            "mac": "1ebe724c0bc66ea1ab776565fcac18ab3f5acb5b2748dc2a749bf10db97f6bef",
        },
    )
    assert response.status_code == 200
    data = response.json()
    assert data["device_id"] == DEVICE_ID
    assert data["nonce"] == "0123456789abcdef0123456789abcdef"
    assert data["decision"] == "IDLE"
    assert data["session_id"] == ""
    assert data["relay_seconds"] == 0
    assert verify_response_mac(data)


def test_rfid_vector_wire(client, db):
    make_device(db, secret=TEST_SECRET)
    response = client.post(
        "/api/device/rfid",
        json={
            "device_id": "ESP32_001",
            "card_uid": "A1B2C3D4",
            "nonce": "fedcba9876543210fedcba9876543210",
            "mac": "b8ef71f6f5381c4561046669b91f17f5b085d710bc81d7f9018990f7cfbbbdb1",
        },
    )
    assert response.status_code == 200
    data = response.json()
    assert data["decision"] == "DENIED"
    # Decision order: unknown card (step 2) precedes NO_SESSION (step 4);
    # the vector card A1B2C3D4 is not registered in this test.
    assert data["reason"] == "UNKNOWN_CARD"
    assert data["nonce"] == "fedcba9876543210fedcba9876543210"
    assert verify_response_mac(data)


def test_signed_rfid_helper_matches_protocol(client, db):
    make_device(db, secret=TEST_SECRET)
    response, nonce, _payload = signed_rfid(client, nonce="f" * 32)
    assert response.status_code == 200
    assert response.json()["nonce"] == nonce
    assert verify_response_mac(response.json())
