import 'dart:typed_data';

import '../models/endpoint.dart';
import 'docker_exception.dart';
import 'docker_transport_stub.dart'
    if (dart.library.io) 'docker_transport_io.dart'
    as impl;

/// Minimal HTTP GET abstraction so the client is testable and web builds
/// still compile (they report "unsupported" at runtime).
abstract class DockerTransport {
  Future<Uint8List> get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 10),
  });

  /// POST with an optional JSON body, used for actions and creation.
  Future<Uint8List> post(
    String path, {
    Map<String, String>? query,
    Object? jsonBody,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 30),
  });

  Future<Uint8List> delete(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  });

  /// Response body as it arrives (log following, image pull progress).
  /// Cancelling the subscription closes the connection.
  Stream<Uint8List> stream(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
  });

  /// POSTs and, once Docker upgrades the connection, hands back the raw
  /// two-way stream (exec sessions). Throws on an HTTP error.
  Future<DockerDuplex> hijack(
    String path, {
    Map<String, String>? query,
    Object? jsonBody,
  });

  void close();
}

/// A raw bidirectional connection taken over from an HTTP request.
abstract class DockerDuplex {
  Stream<Uint8List> get output;
  void write(List<int> data);
  Future<void> close();
}

DockerTransport createTransport(DockerEndpoint endpoint) =>
    impl.createTransport(endpoint);

/// Pulls Docker's `{"message": "..."}` error body, if there is one.
String? dockerErrorMessage(String body) {
  final m = RegExp(r'"message"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(body);
  return m?.group(1);
}

DockerException httpError(int status, String body) {
  final message = dockerErrorMessage(body) ?? 'HTTP $status';
  return DockerException(
    status == 404 ? DockerErrorKind.notFound : DockerErrorKind.server,
    message,
  );
}
