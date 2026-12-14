@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';

/// Runs the real client against a tiny local HTTP server that behaves like
/// the Docker daemon for the two things Docker Desktop handles specially.
void main() {
  late HttpServer server;
  late DockerClient api;
  final requests = <String>[];

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add('${req.method} ${req.uri}');
      if (req.uri.path.endsWith('/start')) {
        req.response.statusCode = 304; // already started
      } else if (req.uri.path == '/events') {
        req.response.headers.contentType = ContentType('application', 'json');
        const first =
            '{"Type":"container","Action":"die","Actor":{"ID":"abc"},';
        const second = '"time":1700000000}\n';
        req.response.add(utf8.encode(first));
        await req.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        req.response.add(
          utf8.encode(
            '$second'
            '{"Type":"container","Action":"exec_start: sh -c ls",'
            '"Actor":{"ID":"abc"},"time":1700000001}\n'
            'not json\n'
            '{"Type":"container","Action":"health_status: healthy",'
            '"Actor":{"ID":"def"},"time":1700000002}\n',
          ),
        );
      }
      await req.response.close();
    });
    api = DockerClient(
      createTransport(DockerEndpoint.tcp(host: '127.0.0.1', port: server.port)),
    );
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('HTTP 304 on start (already running) counts as success', () async {
    await api.startContainer('abc');
    expect(requests, ['POST /containers/abc/start']);
  });

  test(
    'events: reassembles split lines, skips junk, strips suffixes',
    () async {
      final events = await api
          .containerEvents(since: DateTime.fromMillisecondsSinceEpoch(0))
          .toList();
      expect(events.map((e) => '${e.action}:${e.id}'), [
        'die:abc',
        'exec_start:abc',
        'health_status:def',
      ]);
      expect(events.map((e) => e.changesState), [true, false, true]);
      expect(requests.single, contains('filters='));
      expect(requests.single, contains('since='));
    },
  );

  test('DockerEvent ignores non-container types', () {
    final e = DockerEvent.fromJson({
      'Type': 'network',
      'Action': 'create',
      'Actor': {'ID': 'n1'},
    });
    expect(e.changesState, isFalse);
  });
}
