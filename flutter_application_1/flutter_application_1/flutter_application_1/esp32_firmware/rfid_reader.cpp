#include "rfid_reader.h"

RfidReader::RfidReader() : mfrc522_(RFID_SS_PIN, RFID_RST_PIN) {}

bool RfidReader::begin() {
  SPI.begin(RFID_SCK_PIN, RFID_MISO_PIN, RFID_MOSI_PIN, RFID_SS_PIN);
  mfrc522_.PCD_Init();
  return mfrc522_.PCD_PerformSelfTest();
}

bool RfidReader::poll(String &uidOut) {
  if (!mfrc522_.PICC_IsNewCardReady()) {
    return false;
  }
  if (!mfrc522_.PICC_ReadCardSerial()) {
    return false;
  }

  uidOut = formatUid();

  mfrc522_.PICC_HaltA();
  mfrc522_.PCD_StopCrypto1();
  return true;
}

String RfidReader::formatUid() {
  String uid;
  for (byte i = 0; i < mfrc522_.uid.size; i++) {
    if (i > 0) {
      uid += ':';
    }
    if (mfrc522_.uid.uidByte[i] < 0x10) {
      uid += '0';
    }
    uid += String(mfrc522_.uid.uidByte[i], HEX);
  }
  uid.toUpperCase();
  return uid;
}
