#ifndef RELAY_CONTROL_H
#define RELAY_CONTROL_H

#include <Arduino.h>

// Must be the FIRST call in setup(): writes the relay OFF level to the
// pin BEFORE setting pinMode(PIN_RELAY, OUTPUT).
void relayInit();

// Turns the relay ON for durationMs, clamped to MAX_RELAY_ON_MS.
// A duration of 0 leaves the relay OFF.
void relayOn(uint32_t durationMs);

// Forces the relay OFF immediately.
void relayOff();

bool relayIsOn();

// Called every loop(): turns the relay OFF when its duration expires.
void relayUpdate();

#endif
