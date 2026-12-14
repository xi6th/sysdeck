import 'package:flutter/foundation.dart';

enum EndpointKind { socket, tcp }

/// Where the Docker Engine API lives: a local unix socket or a TCP host.
@immutable
class DockerEndpoint {
  const DockerEndpoint.socket([this.socketPath = defaultSocketPath])
    : kind = EndpointKind.socket,
      host = '',
      port = 0,
      tls = false;

  const DockerEndpoint.tcp({
    required this.host,
    this.port = 2375,
    this.tls = false,
  }) : kind = EndpointKind.tcp,
       socketPath = '';

  static const defaultSocketPath = '/var/run/docker.sock';

  final EndpointKind kind;
  final String socketPath;
  final String host;
  final int port;
  final bool tls;

  /// Unix sockets need dart:io and a POSIX desktop; Windows named pipes are
  /// not supported by dart:io's HttpClient.
  static bool get socketSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// The endpoint to try before the user has configured anything, or null if
  /// the platform has no sensible default (mobile, web, Windows).
  static DockerEndpoint? platformDefault() =>
      socketSupported ? const DockerEndpoint.socket() : null;

  String get label => kind == EndpointKind.socket
      ? 'unix://$socketPath'
      : '${tls ? 'https' : 'http'}://$host:$port';

  Uri uri(String path, [Map<String, String>? query]) {
    if (kind == EndpointKind.socket) {
      // Host is ignored by the socket connection factory.
      return Uri(
        scheme: 'http',
        host: 'localhost',
        path: path,
        queryParameters: query,
      );
    }
    return Uri(
      scheme: tls ? 'https' : 'http',
      host: host,
      port: port,
      path: path,
      queryParameters: query,
    );
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'socketPath': socketPath,
    'host': host,
    'port': port,
    'tls': tls,
  };

  static DockerEndpoint? fromJson(Map<String, Object?> json) {
    final kind = json['kind'];
    if (kind == EndpointKind.socket.name) {
      final path = json['socketPath'];
      return DockerEndpoint.socket(
        path is String && path.isNotEmpty ? path : defaultSocketPath,
      );
    }
    if (kind == EndpointKind.tcp.name) {
      final host = json['host'];
      final port = json['port'];
      if (host is! String || host.isEmpty || port is! int) return null;
      return DockerEndpoint.tcp(
        host: host,
        port: port,
        tls: json['tls'] == true,
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is DockerEndpoint &&
      other.kind == kind &&
      other.socketPath == socketPath &&
      other.host == host &&
      other.port == port &&
      other.tls == tls;

  @override
  int get hashCode => Object.hash(kind, socketPath, host, port, tls);
}
