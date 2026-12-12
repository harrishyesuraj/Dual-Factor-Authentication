import 'package:flutter/foundation.dart';

/// Platform-specific default backend base URLs.
String defaultBaseUrl() {
  if (defaultTargetPlatform == TargetPlatform.android) {
    // Android emulator reaches the host machine as 10.0.2.2. A real
    // phone must use the laptop's LAN IP instead (see app_overview.md).
    return 'http://10.0.2.2:8000';
  }
  return 'http://127.0.0.1:8000';
}

const String defaultDeviceId = 'ESP32_001';
const String appVersionLabel = '1.0.0+1';
