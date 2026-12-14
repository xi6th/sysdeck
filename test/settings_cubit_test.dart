import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/models/app_settings.dart';
import 'package:systems/state/monitor_cubit.dart';
import 'package:systems/state/settings_cubit.dart';

import 'fakes.dart';

void main() {
  late MonitorCubit monitor;
  setUp(() {
    monitor = MonitorCubit(
      apiFactory: (_) => FakeDockerApi(const []),
      interval: const Duration(seconds: 30),
    );
  });
  tearDown(() => monitor.close());

  blocTest<SettingsCubit, AppSettings>(
    'setTheme emits the new theme once',
    build: () => SettingsCubit(monitor),
    act: (c) => c.setTheme(ThemeMode.dark),
    expect: () => [
      isA<AppSettings>().having(
        (s) => s.themeMode,
        'themeMode',
        ThemeMode.dark,
      ),
    ],
  );

  blocTest<SettingsCubit, AppSettings>(
    'an unchanged value emits nothing',
    build: () => SettingsCubit(monitor),
    act: (c) => c.setRefresh(const Duration(seconds: 30)),
    expect: () => <AppSettings>[],
  );

  blocTest<SettingsCubit, AppSettings>(
    'changes reach the running monitor',
    build: () => SettingsCubit(monitor),
    act: (c) => c.setRefresh(const Duration(seconds: 10)),
    verify: (_) => expect(monitor.interval, const Duration(seconds: 10)),
  );
}
