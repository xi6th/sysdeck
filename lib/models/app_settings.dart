import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/foundation.dart';

/// How often the monitor polls, offered in the settings page.
const refreshChoices = [
  Duration(seconds: 1),
  Duration(seconds: 3),
  Duration(seconds: 5),
  Duration(seconds: 10),
  Duration(seconds: 30),
];

/// How much metric history is kept for the charts.
const historyChoices = [
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(hours: 1),
];

/// Preferences that belong to this app (not to the Docker daemon).
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.refresh = const Duration(seconds: 3),
    this.history = const Duration(hours: 1),
    this.hideKubeSystem = false,
  });

  final ThemeMode themeMode;
  final Duration refresh;
  final Duration history;

  /// Leave Kubernetes system containers (kube-system pods) out of the lists.
  final bool hideKubeSystem;

  AppSettings copyWith({
    ThemeMode? themeMode,
    Duration? refresh,
    Duration? history,
    bool? hideKubeSystem,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    refresh: refresh ?? this.refresh,
    history: history ?? this.history,
    hideKubeSystem: hideKubeSystem ?? this.hideKubeSystem,
  );

  Map<String, Object?> toJson() => {
    'theme': themeMode.name,
    'refreshSeconds': refresh.inSeconds,
    'historyMinutes': history.inMinutes,
    'hideKubeSystem': hideKubeSystem,
  };

  /// Reads what [toJson] wrote. Missing or out-of-range values fall back to
  /// [fallback], so an old or damaged file never breaks start-up.
  factory AppSettings.fromJson(
    Map<String, Object?> json, {
    AppSettings fallback = const AppSettings(),
  }) {
    final theme = ThemeMode.values.where((m) => m.name == json['theme']);
    final refresh = json['refreshSeconds'];
    final history = json['historyMinutes'];
    return AppSettings(
      themeMode: theme.isEmpty ? fallback.themeMode : theme.first,
      refresh: refresh is int && refresh >= 1 && refresh <= 300
          ? Duration(seconds: refresh)
          : fallback.refresh,
      history: history is int && history >= 1 && history <= 24 * 60
          ? Duration(minutes: history)
          : fallback.history,
      hideKubeSystem: json['hideKubeSystem'] is bool
          ? json['hideKubeSystem'] as bool
          : fallback.hideKubeSystem,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.themeMode == themeMode &&
      other.refresh == refresh &&
      other.history == history &&
      other.hideKubeSystem == hideKubeSystem;

  @override
  int get hashCode => Object.hash(themeMode, refresh, history, hideKubeSystem);
}
