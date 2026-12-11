#include "network_communication.h"
#include "config.h"
#include "secrets.h"
#include "security.h"

#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <WiFi.h>

namespace {

bool wasConnected = false;
bool wifiAttemptStarted = false;
uint32_t lastWifiAttemptMs = 0;

String backendUrl(const char *path) {
  return String("http://") + BACKEND_HOST + ":" + String(BACKEND_PORT) + path;
}

bool isIntegerField(const JsonVariantConst &value) {
  return value.is<int>() || value.is<long>() || value.is<unsigned int>() ||
         value.is<unsigned long>();
}

bool isKnownHeartbeatDecision(const String &decision) {
  return decision == "IDLE" || decision == "AWAITING_RFID";
}

bool isKnownRfidDecision(const String &decision) {
  return decision == "GRANTED" || decision == "DENIED";
}

bool parseAndValidateResponse(const String &payload,
                              const String &expectedNonce, bool heartbeat,
                              DeviceResponse &out) {
  out = DeviceResponse();

  JsonDocument doc;
  const DeserializationError err = deserializeJson(doc, payload);
  if (err) {
    Serial.print("[NET] JSON parse error: ");
    Serial.println(err.c_str());
    return false;
  }

  if (!doc["device_id"].is<const char *>() || !doc["nonce"].is<const char *>() ||
      !doc["decision"].is<const char *>() || !doc["reason"].is<const char *>() ||
      !doc["session_id"].is<const char *>() || !doc["mac"].is<const char *>() ||
      !isIntegerField(doc["relay_seconds"])) {
    Serial.println("[NET] Invalid response: missing or mistyped field");
    return false;
  }

  out.deviceId = doc["device_id"].as<String>();
  out.nonce = doc["nonce"].as<String>();
  out.decision = doc["decision"].as<String>();
  out.reason = doc["reason"].as<String>();
  out.sessionId = doc["session_id"].as<String>();
  out.relaySeconds = doc["relay_seconds"].as<int>();
  const String receivedMac = doc["mac"].as<String>();

  if (out.deviceId != DEVICE_ID) {
    Serial.println("[SEC] Invalid device_id (response ignored)");
    return false;
  }
  if (!constantTimeEquals(out.nonce, expectedNonce)) {
    Serial.println("[SEC] Nonce mismatch (response ignored)");
    return false;
  }

  const bool knownDecision =
      heartbeat ? isKnownHeartbeatDecision(out.decision)
                : isKnownRfidDecision(out.decision);
  if (!knownDecision) {
    Serial.println("[SEC] Unknown decision (response ignored)");
    return false;
  }

  const String macString = String("RESP|") + out.deviceId + "|" + out.nonce +
                           "|" + out.decision + "|" + out.reason + "|" +
                           out.sessionId + "|" + String(out.relaySeconds);
  const String expectedMac = hmacSha256Hex(macString);
  if (expectedMac.length() == 0 ||
      !constantTimeEquals(expectedMac, receivedMac)) {
    Serial.println("[SEC] Invalid MAC (response ignored)");
    return false;
  }

  return true;
}

bool postJson(const String &url, const String &requestBody,
              String &payloadOut) {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("[NET] Wi-Fi not connected, request skipped");
    return false;
  }

  WiFiClient client;
  HTTPClient httpClient;
  if (!httpClient.begin(client, url)) {
    Serial.println("[NET] HTTP begin failed");
    return false;
  }
  httpClient.setTimeout(HTTP_TIMEOUT_MS);
  httpClient.addHeader("Content-Type", "application/json");

  const int httpCode = httpClient.POST(requestBody);
  if (httpCode != HTTP_CODE_OK) {
    Serial.print("[NET] HTTP status ");
    Serial.println(httpCode);
    httpClient.end();
    return false;
  }

  payloadOut = httpClient.getString();
  httpClient.end();
  return true;
}

}  // namespace

void networkInit() {
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  wifiAttemptStarted = true;
  wasConnected = false;
  lastWifiAttemptMs = millis();
  Serial.println("[WIFI] Connecting");
}

void networkUpdate() {
  if (WiFi.status() == WL_CONNECTED) {
    if (!wasConnected) {
      wasConnected = true;
      Serial.print("[WIFI] Connected IP=");
      Serial.println(WiFi.localIP());
    }
    return;
  }

  if (wasConnected) {
    wasConnected = false;
    Serial.println("[WIFI] Disconnected");
  }

  const uint32_t now = millis();
  if (!wifiAttemptStarted ||
      (now - lastWifiAttemptMs) >=
          static_cast<uint32_t>(WIFI_RECONNECT_INTERVAL_MS)) {
    wifiAttemptStarted = true;
    lastWifiAttemptMs = now;
    Serial.println("[WIFI] Reconnecting");
    WiFi.disconnect();
    WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  }
}

bool networkIsConnected() {
  return WiFi.status() == WL_CONNECTED;
}

bool sendHeartbeat(const String &nonce, const String &relayState,
                   DeviceResponse &responseOut) {
  responseOut = DeviceResponse();
  if (relayState != "ON" && relayState != "OFF") {
    Serial.println("[NET] Invalid relay_state");
    return false;
  }

  const String mac = hmacSha256Hex(String("HEARTBEAT|") + DEVICE_ID + "|" +
                                   nonce + "|" + relayState);
  if (mac.length() == 0) {
    Serial.println("[SEC] HMAC computation failed");
    return false;
  }

  JsonDocument doc;
  doc["device_id"] = DEVICE_ID;
  doc["nonce"] = nonce;
  doc["relay_state"] = relayState;
  doc["mac"] = mac;

  String requestBody;
  serializeJson(doc, requestBody);

  String payload;
  if (!postJson(backendUrl("/api/device/heartbeat"), requestBody, payload)) {
    return false;
  }
  return parseAndValidateResponse(payload, nonce, true, responseOut);
}

bool sendRfidScan(const String &cardUid, const String &nonce,
                  DeviceResponse &responseOut) {
  responseOut = DeviceResponse();

  const String mac = hmacSha256Hex(String("RFID|") + DEVICE_ID + "|" +
                                   cardUid + "|" + nonce);
  if (mac.length() == 0) {
    Serial.println("[SEC] HMAC computation failed");
    return false;
  }

  JsonDocument doc;
  doc["device_id"] = DEVICE_ID;
  doc["card_uid"] = cardUid;
  doc["nonce"] = nonce;
  doc["mac"] = mac;

  String requestBody;
  serializeJson(doc, requestBody);

  String payload;
  if (!postJson(backendUrl("/api/device/rfid"), requestBody, payload)) {
    return false;
  }
  return parseAndValidateResponse(payload, nonce, false, responseOut);
}
