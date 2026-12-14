import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/registry_login_source.dart';
import 'package:systems/data/registry_login_source_io.dart';
import 'package:systems/data/web_login.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/ui/dialogs/login_dialog.dart';
import 'package:systems/models/resources.dart';
import 'package:systems/state/monitor_cubit.dart';

import 'fakes.dart';

class _Source implements RegistryLoginSource {
  RegistryAuth? found;
  int reads = 0;
  @override
  Future<RegistryAuth?> read() async {
    reads++;
    return found;
  }
}

class _Web implements WebLogin {
  final controller = StreamController<WebLoginEvent>();
  int starts = 0;
  bool cancelled = false;
  @override
  bool get supported => true;
  @override
  Stream<WebLoginEvent> start() {
    starts++;
    controller.onCancel = () => cancelled = true;
    return controller.stream;
  }
}

String _b64(String s) => base64.encode(utf8.encode(s));

void main() {
  group('DockerConfigLogin', () {
    late Directory dir;
    late File config;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('dockercfg');
      config = File('${dir.path}/config.json');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<RegistryAuth?> read() =>
        DockerConfigLogin(configFile: config).read();

    test('reads the inline Docker Hub login', () async {
      config.writeAsStringSync(
        jsonEncode({
          'auths': {
            'https://index.docker.io/v1/': {'auth': _b64('ada:s3:cret')},
          },
        }),
      );
      final a = await read();
      expect(a?.username, 'ada');
      expect(a?.password, 's3:cret');
      expect(a?.isHub, isTrue);
    });

    test('ignores other registries and the OAuth bookkeeping keys', () async {
      config.writeAsStringSync(
        jsonEncode({
          'auths': {
            'ghcr.io': {'auth': _b64('bob:pw')},
            'https://index.docker.io/v1/access-token': {
              'auth': _b64('ada:jwt'),
            },
          },
        }),
      );
      expect(await read(), isNull);
    });

    test('missing, empty and malformed configs mean no login', () async {
      expect(await read(), isNull);
      config.writeAsStringSync('not json');
      expect(await read(), isNull);
      config.writeAsStringSync('{"auths":{"docker.io":{"auth":"%%%"}}}');
      expect(await read(), isNull);
    });

    test('a credential helper name with odd characters is not run', () async {
      config.writeAsStringSync(jsonEncode({'credsStore': r'x; rm -rf /'}));
      expect(await read(), isNull);
    });
  });

  group('MonitorCubit follows this computer\'s login', () {
    late FakeDockerApi api;
    late _Source source;
    late MonitorCubit m;
    const ada = RegistryAuth(username: 'ada', password: 'pw1');

    setUp(() async {
      api = FakeDockerApi(const []);
      source = _Source();
      m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
        loginSource: source,
        loginWatch: const Duration(days: 1),
      );
      await m.connect(const DockerEndpoint.socket());
    });
    tearDown(() => m.close());

    test(
      'connects when a login appears, and says where it came from',
      () async {
        expect(m.registryUser, isNull);
        source.found = ada;
        expect(await m.syncMachineLogin(), 'ada');
        expect(m.registryUser?.username, 'ada');
        expect(m.state.registryFromMachine, isTrue);
        expect(m.registryUser?.password, isEmpty);
      },
    );

    test('lets go when the computer signs out', () async {
      source.found = ada;
      await m.syncMachineLogin();
      source.found = null;
      await m.syncMachineLogin();
      expect(m.registryUser, isNull);
    });

    test('never replaces a login typed in here', () async {
      await m.loginRegistry(const RegistryAuth(username: 'me', password: 'x'));
      source.found = ada;
      await m.syncMachineLogin();
      expect(m.registryUser?.username, 'me');
      expect(m.state.registryFromMachine, isFalse);
    });

    test('a sign-out by the user sticks until they ask again', () async {
      source.found = ada;
      await m.syncMachineLogin();
      m.logoutRegistry();
      await m.syncMachineLogin();
      expect(m.registryUser, isNull);
      expect(await m.syncMachineLogin(force: true), 'ada');
      expect(m.registryUser?.username, 'ada');
    });

    test('a refused login is not asked about again every tick', () async {
      api.loginFails = const DockerException(
        DockerErrorKind.permissionDenied,
        'denied',
      );
      source.found = ada;
      expect(await m.syncMachineLogin(), isNull);
      expect(await m.syncMachineLogin(), isNull);
      expect(m.registryUser, isNull);
      api.loginFails = null;
      expect(await m.syncMachineLogin(force: true), 'ada');
    });

    test('without a source nothing is read or connected', () async {
      final plain = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
      await plain.connect(const DockerEndpoint.socket());
      expect(plain.canUseMachineLogin, isFalse);
      expect(await plain.syncMachineLogin(), isNull);
      await plain.close();
    });
  });

  group('account menu', () {
    testWidgets('picks up the computer\'s login by itself and can drop it', (
      t,
    ) async {
      final source = _Source()
        ..found = const RegistryAuth(username: 'ada', password: 'pw');
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi(const []),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hubApi: FakeHubApi(),
          loginSource: source,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.byTooltip('Account: ada'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('ada'), findsOneWidget);
      expect(find.text('Docker Hub, from this computer'), findsOneWidget);
      await t.tap(find.text('Disconnect'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.byTooltip('Account'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Not signed in'), findsOneWidget);
      expect(find.text('Use this computer\'s login'), findsOneWidget);
      await t.tap(find.text('Use this computer\'s login'));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Connected as ada from this computer'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('browser sign-in', () {
    testWidgets('shows the code, then connects when the website is done', (
      t,
    ) async {
      final source = _Source();
      final web = _Web();
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi(const []),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hubApi: FakeHubApi(),
          loginSource: source,
          webLogin: web,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.byTooltip('Account'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Sign in to registry'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));

      expect(find.text('Sign in to Docker Hub'), findsOneWidget);
      expect(find.text('Username'), findsNothing);
      await t.tap(find.text('Continue in browser'));
      await t.pump();
      expect(web.starts, 1);

      web.controller.add(
        const WebLoginCode(
          code: 'ABCD-1234',
          url: 'https://login.docker.com/activate?user_code=ABCD-1234',
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('ABCD-1234'), findsOneWidget);
      expect(find.textContaining('Waiting for you'), findsOneWidget);

      // The website finishes: Docker now holds the login.
      source.found = const RegistryAuth(username: 'ada', password: 'pw');
      web.controller.add(const WebLoginDone(ok: true));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Sign in to Docker Hub'), findsNothing);
      expect(find.text('Signed in to Docker Hub as ada'), findsOneWidget);
      await t.tap(find.byTooltip('Account: ada'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Docker Hub, from this computer'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets(
      'a failed sign-in says why, and the token form is one tap away',
      (t) async {
        final web = _Web();
        t.view.physicalSize = const Size(1440, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          SysdeckApp(
            apiFactory: (_) => FakeDockerApi(const []),
            initialEndpoint: const DockerEndpoint.socket(),
            interval: const Duration(seconds: 30),
            hubApi: FakeHubApi(),
            loginSource: _Source(),
            webLogin: web,
          ),
        );
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        await t.tap(find.byTooltip('Account'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('Sign in to registry'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('Continue in browser'));
        await t.pump();
        web.controller.add(
          const WebLoginDone(ok: false, message: 'The sign-in timed out.'),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(find.text('The sign-in timed out.'), findsOneWidget);
        await t.tap(find.text('Use an access token instead'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        expect(find.text('Username'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets('closing the dialog abandons the sign-in', (t) async {
      final web = _Web();
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi(const []),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hubApi: FakeHubApi(),
          loginSource: _Source(),
          webLogin: web,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.byTooltip('Account'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Sign in to registry'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Continue in browser'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(web.cancelled, isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('fits a phone without overflowing', (t) async {
      final web = _Web();
      final m = MonitorCubit(
        apiFactory: (_) => FakeDockerApi(const []),
        interval: const Duration(seconds: 30),
        loginSource: _Source(),
        webLogin: web,
        loginWatch: const Duration(days: 1),
      );
      await m.connect(const DockerEndpoint.socket());
      t.view.physicalSize = const Size(375, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLoginDialog(context, m),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Continue in browser'));
      await t.pump();
      web.controller.add(
        const WebLoginCode(
          code: 'MTHK-NHZC',
          url: 'https://login.docker.com/activate?user_code=MTHK-NHZC',
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('MTHK-NHZC'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      unawaited(m.close());
      await t.pump();
    });
  });
}
