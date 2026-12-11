#include "rfid_reader.h"
#include "config.h"

#include <MFRC522.h>
#include <SPI.h>

namespace {

MFRC522 mfrc522(PIN_RFID_SS, PIN_RFID_RST);
bool rfidPresent = false;
bool hasLastUid = false;
String lastUid;
uint32_t lastUidMs = 0;

const char *kHexDigits = "0123456789ABCDEF";

String formatUid() {
  String uid;
  for (uint8_t i = 0; i < mfrc522.uid.size; ++i) {
    const uint8_t value = mfrc522.uid.uidByte[i];
    uid += kHexDigits[(value >> 4) & 0x0F];
    uid += kHexDigits[value & 0x0F];
  }
  return uid;
}

}  // namespace

bool rfidInit() {
  SPI.begin(PIN_SPI_SCK, PIN_SPI_MISO, PIN_SPI_MOSI, PIN_RFID_SS);
  mfrc522.PCD_Init();
  const uint8_t version = mfrc522.PCD_ReadRegister(MFRC522::VersionReg);
  if (version == 0x00 || version == 0xFF) {
    rfidPresent = false;
    mfrc522.PCD_StopCrypto1();
    return false;
  }
  rfidPresent = true;
  hasLastUid = false;
  lastUid = String();
  lastUidMs = 0;
  return true;
}

bool rfidReadUid(String &uid) {
  uid = String();
  if (!rfidPresent) {
    return false;
  }
  if (!mfrc522.PICC_IsNewCardPresent()) {
    return false;
  }
  if (!mfrc522.PICC_ReadCardSerial()) {
    return false;
  }

  const String readUid = formatUid();
  mfrc522.PICC_HaltA();
  mfrc522.PCD_StopCrypto1();

  const uint32_t now = millis();
  if (hasLastUid && readUid == lastUid &&
      (now - lastUidMs) < static_cast<uint32_t>(SAME_CARD_COOLDOWN_MS)) {
    return false;
  }

  hasLastUid = true;
  lastUid = readUid;
  lastUidMs = now;
  uid = readUid;
  return true;
}
