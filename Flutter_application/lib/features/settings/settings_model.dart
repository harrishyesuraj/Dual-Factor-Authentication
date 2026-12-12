import '../../core/platform_defaults.dart';

/// User settings persisted with shared_preferences.
class AppSettings {
  const AppSettings({
    required this.backendBaseUrl,
    required this.deviceId,
    required this.cameraName,
    required this.flipUploadedFrames,
  });

  final String backendBaseUrl;
  final String deviceId;

  /// Platform camera name/id, or null for "default (front if present)".
  final String? cameraName;
  final bool flipUploadedFrames;

  factory AppSettings.defaults() => AppSettings(
        backendBaseUrl: defaultBaseUrl(),
        deviceId: defaultDeviceId,
        cameraName: null,
        flipUploadedFrames: false,
      );

  AppSettings copyWith({
    String? backendBaseUrl,
    String? deviceId,
    String? cameraName,
    bool? flipUploadedFrames,
  }) =>
      AppSettings(
        backendBaseUrl: backendBaseUrl ?? this.backendBaseUrl,
        deviceId: deviceId ?? this.deviceId,
        cameraName: cameraName ?? this.cameraName,
        flipUploadedFrames: flipUploadedFrames ?? this.flipUploadedFrames,
      );
}

final RegExp _deviceIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

/// Returns an error message, or null when valid.
String? validateDeviceId(String value) {
  if (value.trim().isEmpty) return 'Device ID is required';
  if (!_deviceIdPattern.hasMatch(value.trim())) {
    return 'Device ID must be 1-32 letters, digits, _ or -';
  }
  return null;
}

/// Returns an error message, or null when valid.
String? validateBaseUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return 'Backend URL is required';
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return 'Backend URL is not valid';
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return 'Backend URL must start with http:// or https://';
  }
  if (uri.host.isEmpty) return 'Backend URL must include a host';
  return null;
}

bool _isLoopbackHost(String host) =>
    host == '127.0.0.1' ||
    host == 'localhost' ||
    host == '::1' ||
    host == '10.0.2.2';

/// Warning banner predicate: plain http to a non-local host.
bool needsCleartextWarning(String baseUrl) {
  final uri = Uri.tryParse(baseUrl.trim());
  if (uri == null) return false;
  return uri.scheme == 'http' && !_isLoopbackHost(uri.host);
}
