#ifndef LCD_DISPLAY_H
#define LCD_DISPLAY_H

#include <Arduino.h>

void lcdInit();

// Pad/truncate each line to LCD_COLS characters, redraw only on change.
void lcdShow(const String &line1, const String &line2);

#endif
