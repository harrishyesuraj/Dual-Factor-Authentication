#ifndef SECURITY_H
#define SECURITY_H

#include <Arduino.h>

// HMAC-SHA256 over message using DEVICE_SECRET as the key (the UTF-8
// bytes of the DEVICE_SECRET string). Returns lowercase hex, or an
// empty string on failure.
String hmacSha256Hex(const String &message);

// 32 lowercase hex characters (16 bytes) from esp_random().
String generateNonce();

// Constant-time equality for MAC comparison.
bool constantTimeEquals(const String &a, const String &b);

#endif
