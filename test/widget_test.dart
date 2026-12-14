import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/ui/side_nav.dart';

import 'fakes.dart';

void main() {
  late FakeDockerApi api;

  setUp(() {
    api = FakeDockerApi([
      container(
        'db',
        image: 'postgres:16',
        status: 'Up 2 days (healthy)',
        health: Health.healthy,
        ports: const [
          PortMapping(privatePort: 5432, publicPort: 5432, type: 'tcp'),
        ],
      ),
      container(
        'api',
        health: Health.unhealthy,
        status: 'Up 1 hour (unhealthy)',
      ),
      container(
        'cron',
        state: RunState.exited,
        status: 'Exited (137) 5 minutes ago',
        exitCode: 137,
      ),
    ]);
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    DockerEndpoint? endpoint = const DockerEndpoint.socket(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      SysdeckApp(
        apiFactory: (_) => api,
        initialEndpoint: endpoint,
        interval: const Duration(seconds: 30),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  // Disposing the app cancels polling timers so the test can finish.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('desktop: shows fleet summary and every container', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.text('build-box'), findsWidgets);
    expect(find.textContaining('Live'), findsOneWidget);
    expect(find.text('db'), findsOneWidget);
    expect(find.text('api'), findsWidgets);
    expect(find.text('cron'), findsWidgets);
    expect(find.text('Unhealthy'), findsWidgets);
    expect(find.text('Exited 137'), findsWidgets);
    expect(find.text('5432→5432/tcp'), findsOneWidget);
    // Summary tile: 2 of 3 running, 2 need attention.
    expect(
      find.bySemanticsLabel(RegExp('^Needs attention: 2')),
      findsOneWidget,
    );
    await finish(tester);
  });

  testWidgets('sidebar collapses to an icon rail and back (button, Ctrl+B)', (
    tester,
  ) async {
    await pumpApp(tester);
    double navWidth() => tester
        .getSize(
          find
              .ancestor(
                of: find.byType(SideNav),
                matching: find.byType(AnimatedContainer),
              )
              .first,
        )
        .width;
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Finder inNav(Finder f) =>
        find.descendant(of: find.byType(SideNav), matching: f);

    expect(navWidth(), 264);
    expect(inNav(find.text('Attention')), findsOneWidget);
    expect(find.byTooltip('Hide sidebar (Ctrl+B)'), findsOneWidget);

    await tester.tap(find.byTooltip('Hide sidebar (Ctrl+B)'));
    await settle();
    expect(navWidth(), 72);
    expect(find.byTooltip('Show sidebar (Ctrl+B)'), findsOneWidget);
    // Labels are gone but every page keeps its icon, and still works.
    expect(inNav(find.text('Attention')), findsNothing);
    expect(inNav(find.byIcon(Icons.layers_outlined)).hitTestable(), findsOne);
    expect(inNav(find.byIcon(Icons.settings_outlined)).hitTestable(), findsOne);
    await tester.tap(inNav(find.byIcon(Icons.layers_outlined)));
    await settle();
    expect(find.text('Images'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Show sidebar (Ctrl+B)'));
    await settle();
    expect(navWidth(), 264);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle();
    expect(navWidth(), 72);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'top bar: search jumps to pages and containers, bell filters, theme flips',
    (tester) async {
      await pumpApp(tester);
      // The old text buttons are gone.
      expect(find.text('Host settings'), findsNothing);
      expect(find.text('Run container'), findsNothing);
      expect(find.byTooltip('Account'), findsOneWidget);
      expect(find.byTooltip('Refresh now'), findsOneWidget);

      // Two of three containers need attention: the bell says so and filters.
      expect(find.byTooltip('2 need attention'), findsOneWidget);
      await tester.tap(find.byTooltip('2 need attention'));
      await tester.pump();
      expect(find.text('db'), findsNothing);

      // Ctrl+K opens the palette; typing narrows; Enter goes.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('Jump to a page or container'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'volumes');
      await tester.pump();
      expect(find.text('db'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Jump to a page or container'), findsNothing);
      expect(find.text('Volumes'), findsWidgets);

      // A container is a target too, and nothing-found says so.
      await tester.tap(find.byTooltip('Search or jump to (Ctrl+K)').first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, 'zzzz');
      await tester.pump();
      expect(find.textContaining('Nothing matches'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'postgres');
      await tester.pump();
      expect(find.text('db'), findsWidgets);

      final before = Theme.of(
        tester.element(find.byType(Scaffold).first),
      ).brightness;
      await tester.tapAt(const Offset(5, 5)); // dismiss the palette
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.byTooltip(
          before == Brightness.dark
              ? 'Switch to light theme'
              : 'Switch to dark theme',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
        isNot(before),
      );
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets('phone width lays out without overflow', (tester) async {
    await pumpApp(tester, size: const Size(375, 760));
    expect(tester.takeException(), isNull);
    // Problems sort first, so the unhealthy API is the first row.
    expect(find.text('api'), findsOneWidget);
    expect(find.text('Unhealthy'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('tablet width lays out without overflow', (tester) async {
    await pumpApp(tester, size: const Size(768, 1024));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'attention filter and search narrow the list; empty state offers a reset',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Attention 2'));
      await tester.pump();
      expect(find.text('db'), findsNothing);
      expect(find.text('api'), findsWidgets);

      await tester.enterText(find.byType(TextField), 'nomatch');
      await tester.pump();
      expect(find.text('No matching containers'), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pump();
      expect(find.text('db'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets('opening a container shows details, health failure and logs', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.text('api').first);
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Failing health check 5 times in a row.\ncurl: (7) connection refused',
      ),
      findsOneWidget,
    );
    expect(find.text('nginx -g daemon off;'), findsOneWidget);
    expect(find.textContaining('listening on :80'), findsOneWidget);
    expect(find.textContaining('upstream timed out'), findsOneWidget);
    expect(find.text('Follow'), findsOneWidget);

    // On a wide window the page opens inside the shell: sidebar and top bar
    // stay on screen, and the breadcrumb names the container.
    expect(find.text('Sysdeck'), findsOneWidget);
    expect(find.text('Containers'.toUpperCase()), findsOneWidget);
    expect(find.text('Resources'.toUpperCase()), findsNothing);
    expect(find.byTooltip('Search or jump to (Ctrl+K)'), findsOneWidget);
    expect(find.text('Dashboard'), findsWidgets);

    await tester.tap(find.byTooltip('Back to containers'));
    await tester.pumpAndSettle();
    expect(find.text('Follow'), findsNothing);
    await finish(tester);
  });

  testWidgets('a sidebar item leaves the open container', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('api').first);
    await tester.pumpAndSettle();
    expect(find.text('Follow'), findsOneWidget);
    await tester.tap(find.text('Images').first);
    await tester.pumpAndSettle();
    expect(find.text('Follow'), findsNothing);
    expect(find.text('Images'), findsWidgets);
    await finish(tester);
  });

  testWidgets('a container removed while open says so', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('db'));
    await tester.pumpAndSettle();
    api.removed = true;
    await tester.tap(find.byTooltip('Refresh now').last);
    await tester.pumpAndSettle();
    expect(find.text('This container was removed'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('first-connect failure explains the problem and how to fix it', (
    tester,
  ) async {
    api.failWith = const DockerException(
      DockerErrorKind.permissionDenied,
      'Permission denied on /var/run/docker.sock.',
      hint: 'Add your user to the "docker" group',
    );
    await pumpApp(tester);
    expect(find.text('Can\'t reach Docker'), findsOneWidget);
    expect(find.textContaining('Permission denied'), findsOneWidget);
    expect(find.textContaining('docker" group'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Change host'), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'no endpoint yet: prompts for setup; dialog validates and tests input',
    (tester) async {
      // flutter_test reports Android, which has no default Docker endpoint.
      await pumpApp(tester, endpoint: null);
      expect(find.text('Choose a Docker host'), findsOneWidget);

      await tester.tap(find.text('Set up connection'));
      await tester.pumpAndSettle();
      expect(find.text('Docker host'), findsOneWidget);

      await tester.tap(find.text('Connect'));
      await tester.pump();
      expect(find.text('Enter a host name or IP'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Host'),
        'box.lan',
      );
      await tester.tap(find.text('Test connection'));
      await tester.pumpAndSettle();
      expect(
        find.text('Connected to build-box · Docker 27.3.1'),
        findsOneWidget,
      );

      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Test connection'), findsNothing); // dialog closed
      expect(find.text('db'), findsOneWidget); // now connected and listing
      await finish(tester);
    },
  );

  group('container actions', () {
    testWidgets('kill asks first, and cancelling does nothing', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Kill db'));
      await tester.pumpAndSettle();
      expect(find.text('Kill db?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.actions, isEmpty);
      await finish(tester);
    });

    testWidgets('confirming kills the container and shows the new state', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Kill db'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kill container'));
      await tester.pumpAndSettle();

      expect(api.actions.single, startsWith('kill:db'));
      expect(find.text('Killed db'), findsOneWidget);
      // The row now offers Start instead of Kill.
      expect(find.byTooltip('Kill db'), findsNothing);
      expect(find.byTooltip('Start db'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('start needs no confirmation', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Start cron'));
      await tester.pumpAndSettle();
      expect(api.actions.single, startsWith('start:cron'));
      expect(find.text('Started cron'), findsOneWidget);
      expect(find.byTooltip('Kill cron'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a refusal from Docker is shown, not swallowed', (
      tester,
    ) async {
      api.actionFails = const DockerException(
        DockerErrorKind.server,
        'permission denied',
      );
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Start cron'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not start cron: permission denied'),
        findsOneWidget,
      );
      await finish(tester);
    });

    testWidgets('the detail page has labelled Kill and Start buttons', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.text('db').first);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'Kill'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Kill'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kill container'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('actions work on a phone-width row too', (tester) async {
      await pumpApp(tester, size: const Size(375, 900));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Kill api'), findsOneWidget);
      await finish(tester);
    });
  });
}
