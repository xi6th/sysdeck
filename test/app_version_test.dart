import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/cli_runner.dart' show CliResult;
import 'package:systems/models/app_version.dart';
import 'package:systems/models/endpoint.dart';

import 'fakes.dart';

void main() {
  group('AppVersion.parse', () {
    test('a plain version is stable', () {
      final v = AppVersion.parse('1.2.3');
      expect((v.major, v.minor, v.patch), (1, 2, 3));
      expect(v.channel, ReleaseChannel.stable);
      expect(v.isStable, isTrue);
      expect(v.name, '1.2.3');
    });

    test('the suffix picks the channel and keeps its number', () {
      expect(AppVersion.parse('1.2.0-alpha.3').channel, ReleaseChannel.alpha);
      final beta = AppVersion.parse('1.2.0-beta.1');
      expect(beta.channel, ReleaseChannel.beta);
      expect(beta.preNumber, 1);
      expect(beta.isPrerelease, isTrue);
      expect(beta.name, '1.2.0-beta.1');
      expect(AppVersion.parse('1.2.0-rc.2').channel, ReleaseChannel.rc);
    });

    test('a pre-release without a number is still read', () {
      final v = AppVersion.parse('1.2.0-beta');
      expect(v.channel, ReleaseChannel.beta);
      expect(v.preNumber, isNull);
      expect(v.name, '1.2.0-beta');
    });

    test(
      'a leading v and a build number are accepted and dropped from name',
      () {
        final v = AppVersion.parse('v2.0.1+7');
        expect(v.build, '7');
        expect(v.name, '2.0.1');
      },
    );

    test('anything else is unknown, shown as dev', () {
      for (final bad in [
        '',
        'dev',
        '1.2',
        '1.2.3-nightly.1',
        'one.two.three',
      ]) {
        expect(AppVersion.parse(bad), AppVersion.unknown, reason: bad);
      }
      expect(AppVersion.unknown.name, 'dev');
      expect(AppVersion.unknown.channel, ReleaseChannel.dev);
    });

    test('channels are ordered from least to most settled', () {
      expect(ReleaseChannel.values, [
        ReleaseChannel.dev,
        ReleaseChannel.alpha,
        ReleaseChannel.beta,
        ReleaseChannel.rc,
        ReleaseChannel.stable,
      ]);
    });
  });

  group('About panel', () {
    Future<void> openSettings(
      WidgetTester t,
      Future<String> Function() loader,
    ) async {
      t.view.physicalSize = const Size(1440, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          kubectl: (_) async => const CliResult(127, '', 'not found'),
          versionLoader: loader,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.text('Settings').first);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('shows the version and its channel', (t) async {
      await openSettings(t, () async => '1.4.0-beta.2');
      expect(find.text('About'), findsOneWidget);
      expect(find.text('1.4.0-beta.2'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a build with no readable version says dev', (t) async {
      await openSettings(t, () async => throw StateError('no plugin'));
      expect(find.text('About'), findsOneWidget);
      expect(find.text('dev'), findsOneWidget);
      expect(find.text('Development'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
