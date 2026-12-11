#include <Arduino.h>
#include <esp_task_wdt.h>

#include "config.h"
#include "lcd_display.h"
#include "network_communication.h"
#include "relay_control.h"
#include "rfid_reader.h"
#include "security.h"

namespace {

enum class NormalState { Idle, AwaitingRfid };
enum class ResultKind { None, Granted, Denied };

bool rfidPresent = true;
NormalState normalState = NormalState::Idle;
ResultKind resultKind = ResultKind::None;
uint32_t resultStartedMs = 0;
String deniedLcdText;

uint32_t lastHeartbeatMs = 0;
bool heartbeatDue = true;
uint32_t consecutiveHeartbeatFailures = 0;
bool offlineDueToFailures = false;

bool wifiEverConnected = false;
bool wasWiFiConnected = false;

String pendingNonce;
uint32_t pendingSinceMs = 0;
bool pendingActive = false;

esp_err_t watchdogInitResult = ESP_OK;
esp_err_t watchdogAddResult = ESP_OK;

void feedWatchdog() {
  (void)esp_task_wdt_reset();
}

void initWatchdog() {
  watchdogInitResult =
      esp_task_wdt_init(static_cast<uint32_t>(WATCHDOG_TIMEOUT_S), true);
  watchdogAddResult = esp_task_wdt_add(NULL);
}

String reasonToLcdText(const String &reason) {
  if (reason == "NO_SESSION") {
    return "No face session";
  }
  if (reason == "SESSION_EXPIRED") {
    return "Session expired";
  }
  if (reason == "UNKNOWN_CARD") {
    return "Unknown card";
  }
  if (reason == "CARD_USER_MISMATCH") {
    return "Wrong card";
  }
  if (reason == "CARD_DISABLED") {
    return "Card disabled";
  }
  if (reason == "LOCKED_OUT") {
    return "Locked out";
  }
  if (reason == "SERVER_ERROR") {
    return "Server error";
  }
  return "Denied";
}

void showDenied(const String &reasonCode, const String &lcdText) {
  resultKind = ResultKind::Denied;
  resultStartedMs = millis();
  deniedLcdText = lcdText;
  Serial.print("[AUTH] DENIED reason=");
  Serial.println(reasonCode);
}

void updateDisplay(uint32_t now) {
  if (!rfidPresent) {
    lcdShow("RFID NOT FOUND", "Relay OFF");
    return;
  }

  if (resultKind == ResultKind::Granted) {
    if ((now - resultStartedMs) <
        static_cast<uint32_t>(GRANTED_VERIFY_DISPLAY_MS)) {
      lcdShow("RFID Verified", "");
      return;
    }
    if (relayIsOn()) {
      lcdShow("Access Granted", "Relay: ON");
      return;
    }
    resultKind = ResultKind::None;
  } else if (resultKind == ResultKind::Denied) {
    if ((now - resultStartedMs) < static_cast<uint32_t>(RESULT_DISPLAY_MS)) {
      lcdShow("Access Denied", deniedLcdText);
      return;
    }
    resultKind = ResultKind::None;
  }

  if (!networkIsConnected()) {
    if (!wifiEverConnected) {
      lcdShow("Connecting WiFi", "Please wait");
    } else {
      lcdShow("Server Offline", "Relay OFF");
    }
    return;
  }
  if (offlineDueToFailures) {
    lcdShow("Server Offline", "Relay OFF");
    return;
  }

  if (normalState == NormalState::AwaitingRfid) {
    lcdShow("Face Verified", "Scan RFID Card");
  } else {
    lcdShow("System Ready", "Start in app");
  }
}

void sendHeartbeatNow() {
  const String nonce = generateNonce();
  const String relayState = relayIsOn() ? "ON" : "OFF";

  DeviceResponse response;
  const bool ok = sendHeartbeat(nonce, relayState, response);
  feedWatchdog();
  lastHeartbeatMs = millis();
  heartbeatDue = false;

  if (!ok) {
    ++consecutiveHeartbeatFailures;
    Serial.print("[HB] Failed consecutive=");
    Serial.println(consecutiveHeartbeatFailures);
    if (consecutiveHeartbeatFailures >=
            static_cast<uint32_t>(OFFLINE_AFTER_FAILURES) &&
        !offlineDueToFailures) {
      offlineDueToFailures = true;
      relayOff();
      Serial.println("[NET] Offline after failed heartbeats, relay OFF");
    }
    return;
  }

  consecutiveHeartbeatFailures = 0;
  offlineDueToFailures = false;
  if (response.decision == "AWAITING_RFID") {
    normalState = NormalState::AwaitingRfid;
    Serial.println("[HB] AWAITING_RFID");
  } else {
    normalState = NormalState::Idle;
    Serial.println("[HB] IDLE");
  }
}

uint32_t cappedRelayDurationMs(int relaySeconds) {
  const int maxSeconds = MAX_RELAY_ON_MS / 1000;
  if (relaySeconds >= maxSeconds) {
    return static_cast<uint32_t>(MAX_RELAY_ON_MS);
  }
  return static_cast<uint32_t>(relaySeconds) * 1000U;
}

void handleCardScan(const String &uid) {
  Serial.print("[RFID] UID=");
  Serial.println(uid);
  lcdShow("Checking Card", "Please wait");

  pendingNonce = generateNonce();
  pendingSinceMs = millis();
  pendingActive = true;

  DeviceResponse response;
  const bool received = sendRfidScan(uid, pendingNonce, response);
  feedWatchdog();
  const uint32_t elapsedMs = millis() - pendingSinceMs;
  const bool nonceMatches =
      constantTimeEquals(response.nonce, pendingNonce);
  const bool pendingNonceMatched = nonceMatches && pendingActive;
  const bool notTimedOut =
      elapsedMs <= static_cast<uint32_t>(HTTP_TIMEOUT_MS);
  pendingActive = false;
  pendingNonce = String();

  if (!received || !pendingNonceMatched || !notTimedOut) {
    relayOff();
    if (received && !pendingNonceMatched) {
      Serial.println("[SEC] Nonce mismatch (response ignored)");
    }
    if (received && !notTimedOut) {
      Serial.println("[SEC] RFID request timed out (response ignored)");
    }
    showDenied("SERVER_ERROR", "Server error");
    return;
  }

  if (response.decision == "DENIED") {
    relayOff();
    showDenied(response.reason, reasonToLcdText(response.reason));
    return;
  }

  if (response.decision != "GRANTED" || response.sessionId.length() == 0 ||
      response.relaySeconds <= 0) {
    relayOff();
    Serial.println("[SEC] GRANTED rejected: missing session_id or "
                   "relay_seconds (response ignored)");
    showDenied("SERVER_ERROR", "Server error");
    return;
  }

  const uint32_t durationMs = cappedRelayDurationMs(response.relaySeconds);
  resultKind = ResultKind::Granted;
  resultStartedMs = millis();
  relayOn(durationMs);
  Serial.print("[AUTH] GRANTED session=");
  Serial.println(response.sessionId);
}

}  // namespace

void setup() {
  relayInit();

  initWatchdog();

  Serial.begin(SERIAL_BAUD);
  Serial.println("[BOOT] Relay forced OFF");
  if (watchdogInitResult == ESP_OK) {
    Serial.print("[WDT] Enabled timeout=");
    Serial.print(WATCHDOG_TIMEOUT_S);
    Serial.println("s");
  } else {
    Serial.print("[WDT] Init failed err=");
    Serial.println(static_cast<int>(watchdogInitResult));
  }
  if (watchdogAddResult != ESP_OK) {
    Serial.print("[WDT] Add failed err=");
    Serial.println(static_cast<int>(watchdogAddResult));
  }

  lcdInit();

  rfidPresent = rfidInit();
  if (!rfidPresent) {
    Serial.println("[RFID] Not found, relay stays OFF");
  }

  networkInit();
}

void loop() {
  feedWatchdog();
  relayUpdate();
  networkUpdate();

  const bool connectedNow = networkIsConnected();
  if (connectedNow && !wasWiFiConnected) {
    wifiEverConnected = true;
    heartbeatDue = true;
  }
  if (wasWiFiConnected && !connectedNow) {
    resultKind = ResultKind::None;
    relayOff();
    Serial.println("[WIFI] Connection lost, relay OFF");
  }
  wasWiFiConnected = connectedNow;

  updateDisplay(millis());

  String uid;
  if (rfidReadUid(uid)) {
    if (!connectedNow || offlineDueToFailures ||
        resultKind != ResultKind::None) {
      Serial.print("[RFID] UID=");
      Serial.print(uid);
      Serial.println(" ignored (offline or busy)");
    } else {
      handleCardScan(uid);
    }
  }

  updateDisplay(millis());

  const uint32_t now = millis();
  if (connectedNow && resultKind == ResultKind::None &&
      (heartbeatDue ||
       (now - lastHeartbeatMs) >=
           static_cast<uint32_t>(HEARTBEAT_INTERVAL_MS))) {
    sendHeartbeatNow();
  }

  updateDisplay(millis());
}
