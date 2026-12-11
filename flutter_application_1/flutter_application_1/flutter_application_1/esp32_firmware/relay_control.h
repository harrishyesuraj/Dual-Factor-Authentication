#ifndef RELAY_CONTROL_H
#define RELAY_CONTROL_H

#include <Arduino.h>
#include "config.h"

class RelayControl {
 public:
  RelayControl();

  // Configures RELAY_PIN as output and drives it OFF immediately.
  // Must be called first in setup() so the relay is OFF from boot.
  void begin();

  void turnOn();
  void turnOff();
  void toggle();
  bool isOn() const;

 private:
  bool on_;
};

#endif  // RELAY_CONTROL_H
