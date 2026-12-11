#include "lcd_display.h"
#include "config.h"

#include <LiquidCrystal_I2C.h>
#include <Wire.h>

namespace {

LiquidCrystal_I2C lcd(LCD_I2C_ADDR, LCD_COLS, LCD_ROWS);
bool lcdPresent = false;
bool hasDisplayed = false;
String lastLine1;
String lastLine2;

String padLine(const String &text) {
  String result = text;
  if (result.length() > static_cast<unsigned int>(LCD_COLS)) {
    result = result.substring(0, LCD_COLS);
  }
  while (result.length() < static_cast<unsigned int>(LCD_COLS)) {
    result += ' ';
  }
  return result;
}

}  // namespace

void lcdInit() {
  Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);
  Wire.beginTransmission(LCD_I2C_ADDR);
  const uint8_t err = Wire.endTransmission();
  if (err != 0) {
    Serial.println("[LCD] No response at LCD I2C address, continuing without LCD");
    lcdPresent = false;
    return;
  }
  lcdPresent = true;
  lcd.init();
  lcd.backlight();
  lcd.clear();
  hasDisplayed = false;
}

void lcdShow(const String &line1, const String &line2) {
  const String padded1 = padLine(line1);
  const String padded2 = padLine(line2);
  if (hasDisplayed && padded1 == lastLine1 && padded2 == lastLine2) {
    return;
  }
  lastLine1 = padded1;
  lastLine2 = padded2;
  hasDisplayed = true;
  if (!lcdPresent) {
    return;
  }
  lcd.setCursor(0, 0);
  lcd.print(padded1);
  lcd.setCursor(0, 1);
  lcd.print(padded2);
}
