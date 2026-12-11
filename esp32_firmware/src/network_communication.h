#ifndef NETWORK_COMMUNICATION_H
#define NETWORK_COMMUNICATION_H

#include <Arduino.h>

struct DeviceResponse {
  String deviceId;
  String nonce;
  String decision;
  String reason;
  String sessionId;
  int relaySeconds;

  DeviceResponse() : relaySeconds(0) {}
};

// Starts Wi-Fi association in the background (non-blocking).
void networkInit();

// Call every loop(): maintains the connection, retrying every
// WIFI_RECONNECT_INTERVAL_MS. Never blocks waiting for Wi-Fi.
void networkUpdate();

bool networkIsConnected();

// POST /api/device/heartbeat. Returns true only for a fully valid
// response: HTTP 200, parseable JSON, all fields present, device_id
// and nonce match, decision known for this endpoint, MAC valid.
// relayState must be "ON" or "OFF".
bool sendHeartbeat(const String &nonce, const String &relayState,
                   DeviceResponse &responseOut);

// POST /api/device/rfid. Same validity rules as sendHeartbeat().
bool sendRfidScan(const String &cardUid, const String &nonce,
                  DeviceResponse &responseOut);

#endif
