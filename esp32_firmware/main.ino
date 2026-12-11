#include <Arduino.h>
#include "config.h"
#include "lcd_display.h"
#include "relay_control.h"
#include "rfid_reader.h"

RelayControl relay;
LcdDisplay lcd;
RfidReader rfidReader;

unsigned long lastToggleMs = 0;
const unsigned long TOGGLE_DEBOUNCE_MS = 1000;

void setup() {
  Serial.begin(SERIAL_BAUD_RATE);

  // Relay first: switches RELAY_PIN to output and drives it OFF
  // immediately, so the relay is OFF from boot before anything else runs.
  relay.begin();

  lcd.begin();
  lcd.showReady(relay.isOn());

  if (!rfidReader.begin()) {
    Serial.println("ERROR: RC522 self-test failed. Check wiring/power.");
    lcd.showMessage("RFID error", "Check wiring");
    return;
  }

  Serial.println("RC522 ready. Scan a card.");
}

void loop() {
  String uid;
  if (!rfidReader.poll(uid)) {
    return;
  }

  // Ignore a second read of the same presentation (card held at the reader).
  const unsigned long now = millis();
  if (now - lastToggleMs < TOGGLE_DEBOUNCE_MS) {
    return;
  }
  lastToggleMs = now;

  Serial.print("Card UID: ");
  Serial.println(uid);

  relay.toggle();
  lcd.showUid(uid, relay.isOn());
}
