import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/log_parser.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/metrics.dart';

void main() {
  group('ContainerSummary.fromJson', () {
    Map<String, dynamic> json({
      String status = 'Up 3 hours',
      String state = 'running',
    }) => {
      'Id': 'a' * 64,
      'Names': ['/web'],
      'Image': 'nginx:1.27',
      'State': state,
      'Status': status,
      'Created': 1735689600,
      'Ports': [
        {'IP': '0.0.0.0', 'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
        {'IP': '::', 'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
        {'PrivatePort': 443, 'Type': 'tcp'},
      ],
    };

    test('strips the leading slash and collapses IPv4/IPv6 port bindings', () {
      final c = ContainerSummary.fromJson(json());
      expect(c.name, 'web');
      expect(c.shortId, 'a' * 12);
      expect(c.ports.map((p) => p.label), ['8080→80/tcp', '443/tcp']);
    });

    test('reads health from the status text', () {
      expect(
        ContainerSummary.fromJson(json(status: 'Up 1 hour (unhealthy)')).health,
        Health.unhealthy,
      );
      expect(
        ContainerSummary.fromJson(json(status: 'Up 1 hour (healthy)')).health,
        Health.healthy,
      );
      expect(
        ContainerSummary.fromJson(
          json(status: 'Up 5 seconds (health: starting)'),
        ).health,
        Health.starting,
      );
    });

    test(
      'flags recent failures and unhealthy containers as needing attention',
      () {
        ContainerSummary exited(String status) =>
            ContainerSummary.fromJson(json(status: status, state: 'exited'));

        final crashed = exited('Exited (137) 2 minutes ago');
        expect(crashed.exitCode, 137);
        expect(crashed.needsAttention, isTrue);
        expect(exited('Exited (1) About an hour ago').needsAttention, isTrue);
        expect(exited('Exited (2) 20 hours ago').needsAttention, isTrue);

        // Clean exits, normal stops, and old failures are just "stopped".
        expect(exited('Exited (0) 2 minutes ago').needsAttention, isFalse);
        expect(exited('Exited (143) 2 minutes ago').needsAttention, isFalse);
        expect(exited('Exited (137) 3 days ago').needsAttention, isFalse);
        expect(exited('Exited (255) 2 months ago').needsAttention, isFalse);

        expect(
          ContainerSummary.fromJson(
            json(status: 'Up 1 hour (unhealthy)'),
          ).needsAttention,
          isTrue,
        );
      },
    );
  });

  group('metrics', () {
    final t0 = DateTime(2026, 1, 1, 12);

    RawStats raw({
      required DateTime at,
      required int cpu,
      required int sys,
      int rx = 0,
    }) => RawStats(
      at: at,
      cpuTotal: cpu,
      systemCpu: sys,
      onlineCpus: 4,
      memUsed: 100,
      memLimit: 1000,
      netRx: rx,
      netTx: 0,
      blockRead: 0,
      blockWrite: 0,
      pids: 1,
    );

    test('CPU percent matches docker stats (delta ratio × cores × 100)', () {
      final a = raw(at: t0, cpu: 1000000000, sys: 10000000000);
      final b = raw(
        at: t0.add(const Duration(seconds: 2)),
        cpu: 1500000000,
        sys: 12000000000,
        rx: 4000,
      );
      final p = MetricPoint.derive(a, b)!;
      expect(p.cpuPercent, closeTo(100, 0.001)); // 0.5/2 × 4 × 100
      expect(p.netRxRate, closeTo(2000, 0.001));
    });

    test('no point on the first sample or when counters reset', () {
      final a = raw(at: t0, cpu: 5000, sys: 10000);
      expect(MetricPoint.derive(null, a), isNull);
      final restarted = raw(
        at: t0.add(const Duration(seconds: 3)),
        cpu: 10,
        sys: 20000,
      );
      expect(MetricPoint.derive(a, restarted), isNull);
    });

    test('memory excludes reclaimable cache on cgroup v2 and v1', () {
      RawStats parse(Map<String, dynamic> stats) => RawStats.fromJson({
        'memory_stats': {'usage': 1000, 'limit': 5000, 'stats': stats},
      });
      expect(parse({'inactive_file': 300}).memUsed, 700);
      expect(parse({'total_inactive_file': 400}).memUsed, 600);
      expect(parse({'inactive_file': 9999}).memUsed, 0); // never negative
    });

    test('series keeps at most `capacity` points', () {
      final s = MetricSeries(capacity: 3);
      for (var i = 0; i < 8; i++) {
        s.add(
          raw(
            at: t0.add(Duration(seconds: i * 3)),
            cpu: i * 1000,
            sys: i * 100000,
          ),
        );
      }
      expect(s.points.length, 3);
    });

    test('series keeps one hour by default and drops older samples', () {
      final s = MetricSeries();
      // 3 s apart for 70 minutes.
      for (var i = 0; i < 1400; i++) {
        s.add(
          raw(
            at: t0.add(Duration(seconds: i * 3)),
            cpu: i * 1000,
            sys: i * 100000,
          ),
        );
      }
      final span = s.points.last.at.difference(s.points.first.at);
      expect(span, lessThan(const Duration(hours: 1)));
      expect(span, greaterThan(const Duration(minutes: 59)));
      expect(s.recent(60).length, 60);
      expect(s.recent(60).last, s.latest);
    });
  });

  group('parseLogs', () {
    Uint8List frame(int stream, String text) {
      final body = utf8.encode(text);
      final header = ByteData(8)
        ..setUint8(0, stream)
        ..setUint32(4, body.length, Endian.big);
      return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
    }

    test('demultiplexes stdout and stderr frames and reads timestamps', () {
      final bytes = Uint8List.fromList([
        ...frame(1, '2026-01-01T10:00:01.123456789Z hello\n'),
        ...frame(2, '2026-01-01T10:00:02.000000000Z \x1B[31mboom\x1B[0m\n'),
      ]);
      final lines = parseLogs(bytes, tty: false);
      expect(lines.map((l) => l.text), ['hello', 'boom']);
      expect(lines.map((l) => l.stream), [LogStream.stdout, LogStream.stderr]);
      expect(lines.first.timestamp, isNotNull);
    });

    test('splits multi-line frames and tolerates a truncated tail', () {
      final good = frame(1, 'a\nb\n');
      final truncated = Uint8List.fromList([
        ...good,
        ...frame(1, 'cut off here').sublist(0, 12),
      ]);
      // Header promised 12 bytes but only 4 arrived: keep what we have.
      expect(parseLogs(truncated, tty: false).map((l) => l.text), [
        'a',
        'b',
        'cut ',
      ]);
    });

    test('TTY containers return raw text', () {
      final lines = parseLogs(
        Uint8List.fromList(utf8.encode('one\ntwo\n')),
        tty: true,
      );
      expect(lines.map((l) => l.text), ['one', 'two']);
    });
  });

  group('DockerEndpoint', () {
    test('round-trips through JSON', () {
      for (final e in [
        const DockerEndpoint.socket('/run/user/1000/docker.sock'),
        const DockerEndpoint.tcp(host: 'box.lan', port: 2376, tls: true),
      ]) {
        expect(DockerEndpoint.fromJson(e.toJson()), e);
      }
    });

    test('rejects malformed stored values', () {
      expect(
        DockerEndpoint.fromJson({'kind': 'tcp', 'host': '', 'port': 1}),
        isNull,
      );
      expect(DockerEndpoint.fromJson({'kind': 'nope'}), isNull);
    });
  });
}
