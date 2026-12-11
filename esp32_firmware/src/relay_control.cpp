#include "relay_control.h"
#include "config.h"

namespace {

bool relayIsOnState = false;
uint32_t relayOnSinceMs = 0;
uint32_t relayDurationMs = 0;

uint8_t relayOnLevel() {
  return RELAY_ACTIVE_LOW ? LOW : HIGH;
}

uint8_t relayOffLevel() {
  return RELAY_ACTIVE_LOW ? HIGH : LOW;
}

}  // namespace

void relayInit() {
  digitalWrite(PIN_RELAY, relayOffLevel());
  pinMode(PIN_RELAY, OUTPUT);
  digitalWrite(PIN_RELAY, relayOffLevel());
  relayIsOnState = false;
  relayOnSinceMs = 0;
  relayDurationMs = 0;
}

void relayOn(uint32_t durationMs) {
  if (durationMs == 0) {
    relayOff();
    return;
  }
  uint32_t cappedMs = durationMs;
  if (cappedMs > static_cast<uint32_t>(MAX_RELAY_ON_MS)) {
    cappedMs = static_cast<uint32_t>(MAX_RELAY_ON_MS);
  }
  digitalWrite(PIN_RELAY, relayOnLevel());
  relayIsOnState = true;
  relayOnSinceMs = millis();
  relayDurationMs = cappedMs;
  Serial.print("[RELAY] ON ");
  Serial.print(cappedMs);
  Serial.println("ms");
}

void relayOff() {
  const bool wasOn = relayIsOnState;
  digitalWrite(PIN_RELAY, relayOffLevel());
  relayIsOnState = false;
  relayDurationMs = 0;
  if (wasOn) {
    Serial.println("[RELAY] OFF");
  }
}

bool relayIsOn() {
  return relayIsOnState;
}

void relayUpdate() {
  if (!relayIsOnState) {
    return;
  }
  if ((millis() - relayOnSinceMs) >= relayDurationMs) {
    relayOff();
  }
}
