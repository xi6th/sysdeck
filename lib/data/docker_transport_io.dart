import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/endpoint.dart';
import 'docker_exception.dart';
import 'docker_transport.dart';

DockerTransport createTransport(DockerEndpoint endpoint) =>
    IoDockerTransport(endpoint);

class IoDockerTransport implements DockerTransport {
  IoDockerTransport(this.endpoint) {
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = ((_) => 'DIRECT');
    if (endpoint.kind == EndpointKind.socket) {
      final address = InternetAddress(
        endpoint.socketPath,
        type: InternetAddressType.unix,
      );
      _client.connectionFactory = (uri, proxyHost, proxyPort) =>
          Socket.startConnect(address, 0);
    }
  }

  final DockerEndpoint endpoint;
  late final HttpClient _client;

  @override
  Future<Uint8List> get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    return _send('GET', path, query, timeout);
  }

  @override
  Future<Uint8List> post(
    String path, {
    Map<String, String>? query,
    Object? jsonBody,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 30),
  }) => _send('POST', path, query, timeout, jsonBody, headers);

  @override
  Future<Uint8List> delete(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  }) => _send('DELETE', path, query, timeout);

  Future<Uint8List> _send(
    String method,
    String path,
    Map<String, String>? query,
    Duration timeout, [
    Object? jsonBody,
    Map<String, String>? headers,
  ]) async {
    try {
      return await _fetch(
        method,
        path,
        query,
        jsonBody,
        headers,
      ).timeout(timeout);
    } on TimeoutException {
      throw const DockerException(
        DockerErrorKind.timeout,
        'Docker did not respond in time.',
      );
    } on SocketException catch (e) {
      throw _describe(e);
    } on HandshakeException catch (e) {
      throw DockerException(
        DockerErrorKind.unreachable,
        'TLS handshake failed: ${e.message}',
        hint:
            'Check the certificate, or connect without TLS over a trusted '
            'tunnel.',
      );
    } on HttpException catch (e) {
      throw DockerException(DockerErrorKind.unreachable, e.message);
    }
  }

  /// A controller rather than `async*`: cancelling an async* generator waits
  /// for its next yield, which for a quiet log stream may never come.
  /// Cancelling here closes the connection straight away.
  @override
  Stream<Uint8List> stream(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
  }) {
    late final StreamController<Uint8List> out;
    StreamSubscription<List<int>>? sub;
    var cancelled = false;

    Future<void> start() async {
      try {
        final request = await _client.openUrl(
          method,
          endpoint.uri(path, query),
        );
        headers?.forEach(request.headers.set);
        if (method == 'POST') request.contentLength = 0;
        final response = await request.close();
        if (response.statusCode >= 400) {
          final builder = BytesBuilder(copy: false);
          await response.forEach(builder.add);
          throw httpError(
            response.statusCode,
            utf8.decode(builder.takeBytes(), allowMalformed: true),
          );
        }
        final s = response.listen(
          (chunk) => out.add(Uint8List.fromList(chunk)),
          onError: (Object e) {
            out.addError(
              e is SocketException
                  ? _describe(e)
                  : DockerException(DockerErrorKind.unreachable, '$e'),
            );
            out.close();
          },
          onDone: out.close,
          cancelOnError: true,
        );
        if (cancelled) {
          await s.cancel(); // closes the connection
        } else {
          sub = s;
        }
      } on SocketException catch (e) {
        if (!cancelled) out.addError(_describe(e));
        await out.close();
      } on HttpException catch (e) {
        if (!cancelled) {
          out.addError(DockerException(DockerErrorKind.unreachable, e.message));
        }
        await out.close();
      } on DockerException catch (e) {
        if (!cancelled) out.addError(e);
        await out.close();
      }
    }

    out = StreamController<Uint8List>(
      onListen: () => unawaited(start()),
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        cancelled = true;
        return sub?.cancel();
      },
    );
    return out.stream;
  }

  Future<Uint8List> _fetch(
    String method,
    String path,
    Map<String, String>? query, [
    Object? jsonBody,
    Map<String, String>? headers,
  ]) async {
    final request = await _client.openUrl(method, endpoint.uri(path, query));
    headers?.forEach(request.headers.set);
    if (jsonBody != null) {
      final body = utf8.encode(jsonEncode(jsonBody));
      request.headers.contentType = ContentType.json;
      request.contentLength = body.length;
      request.add(body);
    } else if (method == 'POST') {
      request.contentLength = 0;
    }
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await response.forEach(builder.add);
    final bytes = builder.takeBytes();
    if (response.statusCode >= 400) {
      throw httpError(
        response.statusCode,
        utf8.decode(bytes, allowMalformed: true),
      );
    }
    return bytes;
  }

  DockerException _describe(SocketException e) {
    final code = e.osError?.errorCode;
    if (endpoint.kind == EndpointKind.socket) {
      if (code == 13) {
        return DockerException(
          DockerErrorKind.permissionDenied,
          'Permission denied on ${endpoint.socketPath}.',
          hint:
              'Add your user to the "docker" group, then log out and back '
              'in.',
        );
      }
      if (code == 2 || code == 111) {
        return DockerException(
          DockerErrorKind.unreachable,
          'Docker is not listening on ${endpoint.socketPath}.',
          hint: 'Start the Docker daemon, or choose another socket path.',
        );
      }
    }
    return DockerException(
      DockerErrorKind.unreachable,
      'Could not reach ${endpoint.label}.',
      hint: endpoint.kind == EndpointKind.tcp
          ? 'Check the host and port, and that the daemon exposes its API '
                'there.'
          : null,
    );
  }

  @override
  Future<DockerDuplex> hijack(
    String path, {
    Map<String, String>? query,
    Object? jsonBody,
  }) async {
    final Socket socket;
    try {
      socket = await _connectRaw().timeout(const Duration(seconds: 5));
    } on TimeoutException {
      throw const DockerException(
        DockerErrorKind.timeout,
        'Docker did not respond in time.',
      );
    } on SocketException catch (e) {
      throw _describe(e);
    } on HandshakeException catch (e) {
      throw DockerException(
        DockerErrorKind.unreachable,
        'TLS handshake failed: ${e.message}',
      );
    }
    final uri = endpoint.uri(path, query);
    final body = utf8.encode(jsonEncode(jsonBody ?? const {}));
    final host = endpoint.kind == EndpointKind.socket
        ? 'localhost'
        : '${endpoint.host}:${endpoint.port}';
    socket.add(
      ascii.encode(
        'POST ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''} HTTP/1.1\r\n'
        'Host: $host\r\n'
        'Content-Type: application/json\r\n'
        'Content-Length: ${body.length}\r\n'
        'Connection: Upgrade\r\n'
        'Upgrade: tcp\r\n\r\n',
      ),
    );
    socket.add(body);
    try {
      await socket.flush();
    } on SocketException catch (e) {
      socket.destroy();
      throw _describe(e);
    }
    return _Hijacked.open(socket);
  }

  Future<Socket> _connectRaw() {
    switch (endpoint.kind) {
      case EndpointKind.socket:
        return Socket.connect(
          InternetAddress(endpoint.socketPath, type: InternetAddressType.unix),
          0,
        );
      case EndpointKind.tcp:
        return endpoint.tls
            ? SecureSocket.connect(endpoint.host, endpoint.port)
            : Socket.connect(endpoint.host, endpoint.port);
    }
  }

  @override
  void close() => _client.close(force: true);
}

/// Reads the HTTP reply head off a raw socket, then passes everything after
/// it through as the session's output.
class _Hijacked implements DockerDuplex {
  _Hijacked._(this._socket);

  final Socket _socket;
  final _out = StreamController<Uint8List>();
  StreamSubscription<Uint8List>? _sub;
  bool _closed = false;

  @override
  Stream<Uint8List> get output => _out.stream;

  static Future<_Hijacked> open(Socket socket) {
    final self = _Hijacked._(socket);
    final ready = Completer<_Hijacked>();
    final head = BytesBuilder(copy: false);
    var inBody = false;
    int? status;
    int? needed; // body bytes of an error reply still to read
    final errorBody = BytesBuilder(copy: false);

    void fail(DockerException e) {
      if (!ready.isCompleted) ready.completeError(e);
      self._shutdown();
    }

    self._sub = socket.listen(
      (chunk) {
        if (inBody) {
          if (status == 101 || status == 200) {
            self._out.add(chunk);
          } else {
            errorBody.add(chunk);
            if (needed != null && errorBody.length >= needed!) {
              fail(httpError(status!, utf8.decode(errorBody.takeBytes())));
            }
          }
          return;
        }
        head.add(chunk);
        final bytes = head.toBytes();
        final end = _headerEnd(bytes);
        if (end < 0) return;
        inBody = true;
        final text = ascii.decode(bytes.sublist(0, end), allowInvalid: true);
        status = int.tryParse(text.split(' ').elementAtOrNull(1) ?? '');
        final rest = bytes.sublist(end + 4);
        if (status == 101 || status == 200) {
          ready.complete(self);
          if (rest.isNotEmpty) self._out.add(Uint8List.fromList(rest));
        } else {
          final len = RegExp(
            r'content-length:\s*(\d+)',
            caseSensitive: false,
          ).firstMatch(text)?.group(1);
          needed = int.tryParse(len ?? '') ?? 0;
          errorBody.add(rest);
          if (errorBody.length >= needed!) {
            fail(httpError(status ?? 500, utf8.decode(errorBody.takeBytes())));
          }
        }
      },
      onError: (Object e) {
        final err = DockerException(
          DockerErrorKind.unreachable,
          'The connection to Docker was lost.',
        );
        if (!ready.isCompleted) {
          fail(err);
        } else {
          self._out.addError(err);
          self._shutdown();
        }
      },
      onDone: () {
        if (!ready.isCompleted) {
          fail(
            const DockerException(
              DockerErrorKind.unreachable,
              'Docker closed the connection before replying.',
            ),
          );
        } else {
          self._shutdown();
        }
      },
      cancelOnError: true,
    );
    return ready.future;
  }

  static int _headerEnd(List<int> b) {
    for (var i = 0; i + 3 < b.length; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  @override
  void write(List<int> data) {
    if (_closed) return;
    try {
      _socket.add(data);
    } on Object {
      // The peer went away; the read side reports it.
    }
  }

  void _shutdown() {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    unawaited(_sub?.cancel());
    if (!_out.isClosed) unawaited(_out.close());
  }

  @override
  Future<void> close() async => _shutdown();
}
