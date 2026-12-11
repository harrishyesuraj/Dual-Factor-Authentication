#include "lcd_display.h"

LcdDisplay::LcdDisplay() : lcd_(LCD_I2C_ADDRESS, LCD_COLS, LCD_ROWS) {}

void LcdDisplay::begin() {
  Wire.begin(LCD_SDA_PIN, LCD_SCL_PIN);
  lcd_.init();
  lcd_.backlight();
  lcd_.clear();
}

void LcdDisplay::showReady(bool relayOn) {
  showMessage("Scan card...", relayOn ? "Relay: ON" : "Relay: OFF");
}

void LcdDisplay::showUid(const String &uid, bool relayOn) {
  showMessage(uid, relayOn ? "Relay: ON" : "Relay: OFF");
}

void LcdDisplay::showMessage(const String &line1, const String &line2) {
  lcd_.clear();
  printLine(0, line1);
  printLine(1, line2);
}

void LcdDisplay::printLine(int row, const String &text) {
  lcd_.setCursor(0, row);
  // 16x2 LCD: truncate so long UIDs (e.g. 7-byte) still fit one line.
  lcd_.print(text.substring(0, LCD_COLS));
}
