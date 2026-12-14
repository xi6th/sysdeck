import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/settings_store.dart';
import '../models/app_settings.dart';
import '../models/app_version.dart';
import 'daemon_config_cubit.dart';
import 'kube_cubit.dart';
import 'monitor_cubit.dart';

/// The app's preferences, applied to the running monitor as they change.
///
/// The state is the [AppSettings] value itself. Equal states are not
/// re-emitted, so listeners rebuild only when something really changed.
class SettingsCubit extends Cubit<AppSettings> {
  SettingsCubit(
    this.monitor, {
    this.store,
    this.kube,
    this.daemonConfig,
    this.versionLoader,
  }) : super(
         // Start from what the monitor was built with, so a test or caller
         // that picked its own interval is not overridden by defaults.
         AppSettings(refresh: monitor.interval, history: monitor.historyWindow),
       );

  final MonitorCubit monitor;

  /// Null skips persistence (tests).
  final SettingsStore? store;

  /// The local Kubernetes tooling and the daemon's config file. Null hides
  /// those panels.
  final KubeCubit? kube;
  final DaemonConfigCubit? daemonConfig;

  /// Reads the running build's version text. Null reports it as unknown.
  final Future<String> Function()? versionLoader;

  /// Which version of Sysdeck this is. Never fails: an unreadable version
  /// is [AppVersion.unknown].
  late final Future<AppVersion> version = _readVersion();

  Future<AppVersion> _readVersion() async {
    try {
      final text = await versionLoader?.call();
      return text == null ? AppVersion.unknown : AppVersion.parse(text);
    } on Object {
      return AppVersion.unknown;
    }
  }

  AppSettings get settings => state;
  ThemeMode get themeMode => state.themeMode;

  /// Applies saved preferences, if there are any.
  Future<void> load() async {
    final saved = await store?.load(fallback: state);
    if (saved == null || isClosed) return;
    _apply(saved);
  }

  void _apply(AppSettings next) {
    monitor.interval = next.refresh;
    monitor.historyWindow = next.history;
    monitor.hideKubeSystem = next.hideKubeSystem;
    if (!isClosed) emit(next);
  }

  Future<void> update(AppSettings next) async {
    if (next == state) return;
    _apply(next);
    await store?.save(next);
  }

  Future<void> setTheme(ThemeMode mode) =>
      update(state.copyWith(themeMode: mode));
  Future<void> setRefresh(Duration d) => update(state.copyWith(refresh: d));
  Future<void> setHistory(Duration d) => update(state.copyWith(history: d));
  Future<void> setHideKubeSystem(bool v) =>
      update(state.copyWith(hideKubeSystem: v));

  /// Back to the defaults for everything on this page.
  Future<void> reset() => update(const AppSettings());
}
