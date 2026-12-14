import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/ui/terminal_page.dart';
import 'package:systems/app.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/state/container_shell.dart';

import 'fakes.dart';

void main() {
  // The shell's own sidebar also says "Connected"; look inside the page.
  Finder inTerminal(String text) =>
      find.descendant(of: find.byType(TerminalPage), matching: find.text(text));

  group('ContainerShell', () {
    late FakeDockerApi api;
    late ContainerShell shell;

    setUp(() {
      api = FakeDockerApi([container('web')]);
      shell = ContainerShell(api, 'web'.padRight(64, '0'));
    });
    tearDown(() => shell.close());

    String screen() => shell.terminal.buffer.getText();
    Future<void> tick() => Future<void>.delayed(Duration.zero);

    test('connects, shows output, and sends keystrokes', () async {
      await shell.connect();
      expect(shell.phase, ShellPhase.connected);
      final s = api.execs.single;

      s.emit('root@web:/# ');
      await tick();
      expect(screen(), contains('root@web:/#'));

      shell.terminal.textInput('ls\r');
      expect(s.typed, 'ls\r');
    });

    test('a character split across chunks stays whole', () async {
      await shell.connect();
      final bytes = utf8.encode('€'); // three bytes
      api.execs.single.emitBytes(bytes.sublist(0, 1));
      api.execs.single.emitBytes(bytes.sublist(1));
      await tick();
      expect(screen(), contains('€'));
    });

    test('window resizes reach the program', () async {
      await shell.connect();
      shell.terminal.resize(132, 43);
      await tick();
      expect(api.execs.single.cols, 132);
      expect(api.execs.single.rows, 43);
    });

    test('ends with the exit code, and reconnect starts clean', () async {
      await shell.connect();
      api.execs.single.emit('old output');
      await tick();
      await api.execs.single.finish(2);
      await tick();
      await tick();
      expect(shell.phase, ShellPhase.ended);
      expect(shell.exitCode, 2);

      await shell.connect();
      expect(api.execs, hasLength(2));
      expect(api.execs.first.closed, isTrue);
      expect(shell.phase, ShellPhase.connected);
      expect(screen(), isNot(contains('old output')));
      expect(shell.exitCode, isNull);
    });

    test('a refused start is a failure with the reason', () async {
      api.execFails = const DockerException(
        DockerErrorKind.server,
        'Container web is not running',
      );
      await shell.connect();
      expect(shell.phase, ShellPhase.failed);
      expect(shell.error?.message, contains('not running'));
    });

    test('dispose closes the session', () async {
      await shell.connect();
      final s = api.execs.single;
      shell.close();
      await tick();
      expect(s.closed, isTrue);
      // tearDown disposes again; that must be harmless.
    });
  });

  group('terminal screen', () {
    late FakeDockerApi api;

    setUp(() {
      api = FakeDockerApi([
        container('db', project: 'shop', service: 'db'),
        container(
          'web',
          state: RunState.exited,
          status: 'Exited (0) 1 hour ago',
          exitCode: 0,
        ),
      ]);
    });

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pumpApp(
      WidgetTester t, {
      Size size = const Size(1440, 1400),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => api,
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hubApi: FakeHubApi(),
        ),
      );
      await settle(t);
    }

    Future<void> openFromMenu(WidgetTester t) async {
      await t.tap(find.byTooltip('More actions for db'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
      await t.tap(find.text('Open terminal'));
      await settle(t);
    }

    testWidgets('opens from the row menu, reports state, reconnects', (
      t,
    ) async {
      await pumpApp(t);
      await openFromMenu(t);
      expect(api.execs, hasLength(1));
      expect(inTerminal('Connected'), findsOneWidget);
      expect(find.byTooltip('Reconnect'), findsNothing);

      await api.execs.single.finish(1);
      await settle(t);
      expect(find.text('Exited with code 1'), findsOneWidget);

      await t.tap(find.text('Reconnect'));
      await settle(t);
      expect(api.execs, hasLength(2));
      expect(inTerminal('Connected'), findsOneWidget);

      // Wide windows open it inside the shell; Back closes the session.
      await t.tap(find.byTooltip('Back'));
      await settle(t);
      expect(api.execs.last.closed, isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the container page has Logs and Terminal tabs', (t) async {
      await pumpApp(t);
      await t.tap(find.text('db').first);
      await settle(t);
      // Logs first; no shell is started until asked for.
      expect(api.execs, isEmpty);
      expect(find.text('Follow'), findsOneWidget);

      await t.tap(find.widgetWithText(OutlinedButton, 'Terminal'));
      await settle(t);
      expect(api.execs, hasLength(1));
      expect(inTerminal('Connected'), findsOneWidget);

      // Back to logs keeps the session alive.
      await t.tap(find.text('Logs').last);
      await settle(t);
      expect(api.execs.single.closed, isFalse);

      // The tab (the button of the same name is in the left column).
      await t.tap(find.text('Terminal').last);
      await settle(t);
      expect(api.execs, hasLength(1));

      // Leaving the container closes it.
      await t.tap(find.byTooltip('Back to containers'));
      await settle(t);
      expect(api.execs.single.closed, isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a stopped container has no terminal entry', (t) async {
      await pumpApp(t);
      await t.tap(find.byTooltip('More actions for web'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
      expect(find.text('Open terminal'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a refused session says why and can retry', (t) async {
      api.execFails = const DockerException(
        DockerErrorKind.server,
        'Container db is not running',
      );
      await pumpApp(t);
      await openFromMenu(t);
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.textContaining('is not running'), findsOneWidget);

      api.execFails = null;
      await t.tap(find.text('Reconnect'));
      await settle(t);
      expect(inTerminal('Connected'), findsOneWidget);
      expect(find.textContaining('is not running'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('phones get Esc, Tab and Ctrl keys', (t) async {
      await pumpApp(t, size: const Size(375, 780));
      // Phones reach the menu through the same row control.
      await t.tap(find.byTooltip('More actions for db'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
      await t.tap(find.text('Open terminal'));
      await settle(t);
      await t.tap(find.text('Ctrl+C'));
      await t.tap(find.text('Esc'));
      await t.tap(find.text('Tab'));
      expect(api.execs.single.written, [3, 27, 9]);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });
}
