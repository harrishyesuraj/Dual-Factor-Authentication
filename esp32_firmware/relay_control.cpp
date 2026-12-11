#include "relay_control.h"

RelayControl::RelayControl() : on_(false) {}

void RelayControl::begin() {
  on_ = false;
  pinMode(RELAY_PIN, OUTPUT);
  digitalWrite(RELAY_PIN, RELAY_OFF_LEVEL);
}

void RelayControl::turnOn() {
  on_ = true;
  digitalWrite(RELAY_PIN, RELAY_ON_LEVEL);
}

void RelayControl::turnOff() {
  on_ = false;
  digitalWrite(RELAY_PIN, RELAY_OFF_LEVEL);
}

void RelayControl::toggle() {
  if (on_) {
    turnOff();
  } else {
    turnOn();
  }
}

bool RelayControl::isOn() const {
  return on_;
}
