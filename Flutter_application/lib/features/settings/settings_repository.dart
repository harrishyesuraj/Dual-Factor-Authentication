import 'package:shared_preferences/shared_preferences.dart';

import 'settings_model.dart';

class SettingsRepository {
  static const _urlKey = 'backendBaseUrl';
  static const _deviceKey = 'deviceId';
  static const _cameraKey = 'cameraName';
  static const _flipKey = 'flipUploadedFrames';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final defaults = AppSettings.defaults();
    return AppSettings(
      backendBaseUrl: prefs.getString(_urlKey) ?? defaults.backendBaseUrl,
      deviceId: prefs.getString(_deviceKey) ?? defaults.deviceId,
      cameraName: prefs.getString(_cameraKey),
      flipUploadedFrames: prefs.getBool(_flipKey) ?? false,
    );
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_urlKey, settings.backendBaseUrl);
    await prefs.setString(_deviceKey, settings.deviceId);
    if (settings.cameraName == null) {
      await prefs.remove(_cameraKey);
    } else {
      await prefs.setString(_cameraKey, settings.cameraName!);
    }
    await prefs.setBool(_flipKey, settings.flipUploadedFrames);
  }
}
