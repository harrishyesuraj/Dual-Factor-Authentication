#ifndef CONFIG_H
#define CONFIG_H

// RC522 RFID reader (SPI)
#define PIN_RFID_SS   5
#define PIN_RFID_RST  27
#define PIN_SPI_SCK   18
#define PIN_SPI_MISO  19
#define PIN_SPI_MOSI  23

// 16x2 I2C LCD
#define PIN_I2C_SDA   21
#define PIN_I2C_SCL   22
#define LCD_I2C_ADDR  0x27
#define LCD_COLS      16
#define LCD_ROWS      2

// Relay: many relay modules turn ON when input is LOW
#define PIN_RELAY         26
#define RELAY_ACTIVE_LOW  true

// Timings (milliseconds unless noted)
#define MAX_RELAY_ON_MS             10000
#define HEARTBEAT_INTERVAL_MS       2000
#define HTTP_TIMEOUT_MS             3000
#define OFFLINE_AFTER_FAILURES      3
#define SAME_CARD_COOLDOWN_MS       1500
#define RESULT_DISPLAY_MS           2500
#define GRANTED_VERIFY_DISPLAY_MS   1000
#define WIFI_RECONNECT_INTERVAL_MS  5000
#define WATCHDOG_TIMEOUT_S          15
#define SERIAL_BAUD                 115200

#endif
