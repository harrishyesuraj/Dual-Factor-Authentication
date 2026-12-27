import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_model.dart';

final setupCompletedProvider = StateProvider<bool>((ref) => false);

class SettingsRepository {
  static const _urlKey = 'backendBaseUrl';
  static const _deviceKey = 'deviceId';
  static const _cameraKey = 'cameraName';
  static const _flipKey = 'flipUploadedFrames';
  static const _devToolsKey = 'show_dev_tools';
  static const _setupKey = 'setup_completed';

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

  Future<bool> loadShowDevTools() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_devToolsKey) ?? false;
  }

  Future<void> saveShowDevTools(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_devToolsKey, value);
  }

  Future<bool> setupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_setupKey) ?? false;
  }

  Future<void> markSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_setupKey, true);
  }

  Future<void> clearSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_setupKey);
  }

  // Migration: existing installs with a valid URL + device id skip wizard.
  Future<void> migrateSetupCompletedIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_setupKey) == true) return;
    final url = prefs.getString(_urlKey);
    final device = prefs.getString(_deviceKey);
    final urlValid = url != null && url.isNotEmpty && _validUrl(url);
    final deviceValid = device != null && device.isNotEmpty;
    if (urlValid && deviceValid) {
      await prefs.setBool(_setupKey, true);
    }
  }

  bool _validUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        (uri.host.isNotEmpty);
  }
}
