#ifndef SECRETS_EXAMPLE_H
#define SECRETS_EXAMPLE_H

// Copy this file to secrets.h and fill in the real values.
// Generate DEVICE_SECRET with:
//   python -c "import secrets; print(secrets.token_hex(32))"
// The same DEVICE_SECRET must be configured in the backend.

#define WIFI_SSID        "your-wifi-name"
#define WIFI_PASSWORD    "your-wifi-password"
#define BACKEND_HOST     "192.168.1.100"
#define BACKEND_PORT     8000
#define DEVICE_ID        "ESP32_001"
#define DEVICE_SECRET    "replace-with-64-hex-chars"

#endif
