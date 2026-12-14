import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/endpoint.dart';

/// A stand-in for the Docker daemon's exec endpoints, on loopback.
class _FakeDaemon {
  late final HttpServer server;
  final bodies = <String, Object?>{};
  final resizes = <Map<String, String>>[];

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final text = await utf8.decoder.bind(req).join();
      final path = req.uri.path;
      void json(int code, Object body) {
        req.response
          ..statusCode = code
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
        req.response.close();
      }

      if (path == '/containers/c1/exec') {
        bodies[path] = jsonDecode(text);
        json(201, {'Id': 'e1'});
      } else if (path == '/containers/stopped/exec') {
        json(409, {'message': 'Container stopped is not running'});
      } else if (path == '/exec/e1/start') {
        req.response
          ..statusCode = 101
          ..headers.set('Connection', 'Upgrade')
          ..headers.set('Upgrade', 'tcp')
          ..headers.contentType = ContentType(
            'application',
            'vnd.docker.raw-stream',
          );
        final socket = await req.response.detachSocket(writeHeaders: true);
        socket.add(utf8.encode('ready\r\n'));
        // Echo input back upper-cased, until the client hangs up.
        socket.listen(
          (d) => socket.add(utf8.encode(utf8.decode(d).toUpperCase())),
          onDone: socket.destroy,
        );
      } else if (path == '/exec/e1/resize') {
        resizes.add(req.uri.queryParameters);
        req.response.statusCode = 200;
        req.response.close();
      } else if (path == '/exec/e1/json') {
        json(200, {'Running': false, 'ExitCode': 3});
      } else if (path == '/exec/gone/start') {
        json(404, {'message': 'No such exec instance: gone'});
      } else {
        json(404, {'message': 'unexpected $path'});
      }
    });
  }

  DockerClient client() => DockerClient(
    createTransport(DockerEndpoint.tcp(host: '127.0.0.1', port: server.port)),
  );
}

void main() {
  late _FakeDaemon d;
  setUp(() async {
    d = _FakeDaemon();
    await d.start();
  });
  tearDown(() => d.server.close(force: true));

  test('starts a tty exec, streams both ways, resizes, reports exit', () async {
    final session = await d.client().startExec('c1', cols: 100, rows: 30);
    addTearDown(session.close);

    // The request asks for an interactive tty with a TERM set.
    final create = d.bodies['/containers/c1/exec']! as Map;
    expect(create['Tty'], isTrue);
    expect(create['AttachStdin'], isTrue);
    expect((create['Env']! as List).single, 'TERM=xterm-256color');
    expect((create['Cmd']! as List).first, 'sh');

    final received = StringBuffer();
    final gotReady = Completer<void>();
    final gotEcho = Completer<void>();
    session.output.listen((chunk) {
      received.write(utf8.decode(chunk));
      if (received.toString().contains('ready') && !gotReady.isCompleted) {
        gotReady.complete();
      }
      if (received.toString().contains('LS -LA')) gotEcho.complete();
    });
    await gotReady.future.timeout(const Duration(seconds: 5));
    session.write(utf8.encode('ls -la\n'));
    await gotEcho.future.timeout(const Duration(seconds: 5));

    // Initial size went out right after start; a resize follows.
    expect(d.resizes.first, {'h': '30', 'w': '100'});
    await session.resize(120, 40);
    expect(d.resizes.last, {'h': '40', 'w': '120'});
    expect(await session.exitCode(), 3);
  });

  test('a stopped container is refused with Docker\'s own message', () async {
    await expectLater(
      d.client().startExec('stopped'),
      throwsA(
        isA<DockerException>().having(
          (e) => e.message,
          'message',
          contains('is not running'),
        ),
      ),
    );
  });

  test('an error reply to the upgrade becomes a DockerException', () async {
    final t = createTransport(
      DockerEndpoint.tcp(host: '127.0.0.1', port: d.server.port),
    );
    addTearDown(t.close);
    await expectLater(
      t.hijack('/exec/gone/start', jsonBody: const {'Detach': false}),
      throwsA(
        isA<DockerException>()
            .having((e) => e.kind, 'kind', DockerErrorKind.notFound)
            .having((e) => e.message, 'message', contains('No such exec')),
      ),
    );
  });

  test('closing the session hangs up the connection', () async {
    final session = await d.client().startExec('c1');
    final done = Completer<void>();
    session.output.listen((_) {}, onDone: done.complete);
    await session.close();
    await done.future.timeout(const Duration(seconds: 5));
  });
}
