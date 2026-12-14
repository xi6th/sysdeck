import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';

/// Remembers the app's own preferences between runs.
class SettingsStore {
  static const _key = 'app_settings';

  /// Null when nothing was saved yet.
  Future<AppSettings?> load({
    AppSettings fallback = const AppSettings(),
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      return AppSettings.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
        fallback: fallback,
      );
    } on Object {
      return null;
    }
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(settings.toJson()));
  }
}
