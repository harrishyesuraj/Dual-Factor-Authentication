#ifndef CONFIG_H
#define CONFIG_H

#include <Arduino.h>

// ---------------------------------------------------------------------------
// Pin definitions — edit here only
// ---------------------------------------------------------------------------

// RC522 RFID reader (SPI, ESP32 default VSPI bus)
#define RFID_SCK_PIN 18
#define RFID_MISO_PIN 19
#define RFID_MOSI_PIN 23
#define RFID_SS_PIN 5
#define RFID_RST_PIN 4

// 16x2 I2C LCD (ESP32 default I2C pins)
#define LCD_SDA_PIN 21
#define LCD_SCL_PIN 22
#define LCD_I2C_ADDRESS 0x27
#define LCD_COLS 16
#define LCD_ROWS 2

// Relay
#define RELAY_PIN 25
// Most relay modules are active-HIGH (HIGH = ON). If yours is active-LOW,
// change this to LOW.
#define RELAY_ON_LEVEL HIGH
#define RELAY_OFF_LEVEL (!RELAY_ON_LEVEL)

// Misc
#define SERIAL_BAUD_RATE 115200

#endif  // CONFIG_H
