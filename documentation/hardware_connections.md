# Hardware Connections

Target board: ESP32 DevKit V1 (30-pin), Arduino framework.
All pin numbers below are the GPIO numbers, and match
`esp32_firmware/src/config.h`.

## Power rules

- The RC522 RFID reader is **3.3 V ONLY**. Power it from the ESP32
  `3V3` pin. Never connect RC522 VCC to 5 V: the module is a 3.3 V
  device and 5 V can damage it.
- The LCD module and the relay module are powered at 5 V: use the
  ESP32 `VIN` pin (5 V from USB or an external 5 V supply) for both.
- All grounds are common: connect every module GND to ESP32 GND.

## Wiring table

### RC522 RFID reader (SPI)

| RC522 pin | Connect to | ESP32 GPIO | Notes |
|---|---|---|---|
| SDA (SS) | PIN_RFID_SS | 5 | Chip select |
| SCK | PIN_SPI_SCK | 18 | SPI clock |
| MOSI (SI) | PIN_SPI_MOSI | 23 | MOSI |
| MISO (SO) | PIN_SPI_MISO | 19 | MISO |
| RST | PIN_RFID_RST | 27 | Reset |
| 3.3V | 3V3 | — | **3.3 V only, never 5 V** |
| GND | GND | — | Common ground |

### 16x2 I2C LCD

| LCD pin | Connect to | ESP32 GPIO | Notes |
|---|---|---|---|
| GND | GND | — | Common ground |
| VCC | VIN (5 V) | — | 5 V supply |
| SDA | PIN_I2C_SDA | 21 | I2C data |
| SCL | PIN_I2C_SCL | 22 | I2C clock |

I2C address: `0x27` (`LCD_I2C_ADDR`). Some LCD backpack variants use
`0x3F`; if the display does not respond, check the address with an
I2C scanner and update `LCD_I2C_ADDR` in `config.h`.

### Relay module

| Relay pin | Connect to | ESP32 GPIO | Notes |
|---|---|---|---|
| VCC | VIN (5 V) | — | 5 V supply |
| GND | GND | — | Common ground |
| IN | PIN_RELAY | 26 | Control input |

Relay terminals (COM / NO / NC) go on the load side of the circuit.
See the mains warning below.

## Relay active-low note

`RELAY_ACTIVE_LOW` is `true` in `config.h` because many relay modules
turn **ON when the input is LOW**. The firmware translates logical
ON/OFF through this setting (`relay_control.cpp`), writes the OFF
level to the pin before setting it as an output at boot
(`relayInit()` is the first call in `setup()`), and forces the relay
OFF on boot, Wi-Fi loss, any failed or invalid RFID response,
request timeout, and the OFFLINE state. Check the polarity of your
actual relay module on the bench (low-voltage side only) before
connecting any load.

## Safety warning: mains wiring

> **WARNING:** The relay terminals may switch mains voltage. Mains
> wiring must be done and checked by a qualified person. This device
> must not replace emergency stops or certified safety circuits, and
> must not be relied on as a safety device. Use a relay/contact rated
> for the load voltage and current, appropriate fusing and
> insulation, and keep mains conductors physically separated from the
> low-voltage (ESP32 / RC522 / LCD) wiring. When in doubt, have the
> installation inspected by a qualified electrician before energising
> the load side.

## Notes

- There is no local way to switch the relay: no serial commands and
  no buttons. The relay can only be turned on by a valid, HMAC-signed
  GRANTED response from the backend (see `esp32_protocol.md`).
- The firmware has not been tested on hardware; verify RC522 reads,
  the LCD I2C address, relay polarity, and real Wi-Fi/HTTP behaviour
  on the actual modules before connecting a load.
