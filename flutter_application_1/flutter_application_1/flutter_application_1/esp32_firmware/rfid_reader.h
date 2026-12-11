#ifndef RFID_READER_H
#define RFID_READER_H

#include <Arduino.h>
#include <MFRC522.h>
#include <SPI.h>
#include "config.h"

class RfidReader {
 public:
  RfidReader();

  // Initialises SPI and the RC522. Returns true if the reader responds.
  bool begin();

  // Non-blocking: returns true (and fills uidOut, e.g. "A1:B2:C3:D4") when a
  // new card has been read. Returns false if no new card is present.
  bool poll(String &uidOut);

 private:
  MFRC522 mfrc522_;
  String formatUid();
};

#endif  // RFID_READER_H
