#ifndef LCD_DISPLAY_H
#define LCD_DISPLAY_H

#include <Arduino.h>
#include <LiquidCrystal_I2C.h>
#include <Wire.h>
#include "config.h"

class LcdDisplay {
 public:
  LcdDisplay();

  // Initialises I2C and the LCD, turns the backlight on, clears the screen.
  void begin();

  // Idle screen: prompt on line 1, current relay state on line 2.
  void showReady(bool relayOn);

  // Result screen: UID on line 1, new relay state on line 2.
  void showUid(const String &uid, bool relayOn);

  void showMessage(const String &line1, const String &line2);

 private:
  LiquidCrystal_I2C lcd_;
  void printLine(int row, const String &text);
};

#endif  // LCD_DISPLAY_H
