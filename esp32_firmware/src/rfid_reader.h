#ifndef RFID_READER_H
#define RFID_READER_H

#include <Arduino.h>

// Initialises SPI and the RC522. Returns false if the version register
// reads 0x00 or 0xFF (reader missing or not responding).
bool rfidInit();

// Returns true only for a NEW card: fills uid with uppercase hex, no
// separators, zero-padded per byte (8 chars for 4-byte UIDs, 14 for
// 7-byte). The same UID within SAME_CARD_COOLDOWN_MS is ignored.
bool rfidReadUid(String &uid);

#endif
