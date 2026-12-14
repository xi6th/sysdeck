import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/hub_detail.dart';
import '../models/resources.dart';
import 'docker_exception.dart';
import 'hub_api.dart';

HubApi createHubApi() => _HubClient();

class _HubClient implements HubApi {
  _HubClient() : _http = HttpClient()..connectionTimeout = _timeout;

  static const _timeout = Duration(seconds: 12);
  final HttpClient _http;

  @override
  Future<HubRepoPage> repositories(
    String namespace, {
    RegistryAuth? auth,
    int page = 1,
    int pageSize = 25,
  }) async {
    String? token;
    String? authNote;
    final own =
        auth != null &&
        auth.isHub &&
        auth.username.toLowerCase() == namespace.toLowerCase();
    if (own) {
      token = await _guard(() => _token(auth));
      if (token == null) {
        authNote =
            'Docker Hub did not accept the saved token, so private '
            'repositories are hidden. Sign in again with a token that has '
            'read access.';
      }
    }
    // The namespace is user input: encode it so it stays one path segment.
    final json = await _get(
      Uri.https(
        'hub.docker.com',
        '/v2/repositories/${Uri.encodeComponent(namespace)}/',
        {'page': '$page', 'page_size': '$pageSize', 'ordering': 'last_updated'},
      ),
      token: token,
      notFound: 'No Docker Hub user or organisation is named "$namespace".',
    );
    return HubRepoPage(
      total: (json['count'] as num?)?.toInt() ?? 0,
      authNote: authNote,
      repos: [
        for (final r in (json['results'] as List? ?? const []))
          HubRepo.fromJson(r as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<HubRepoPage> search(
    String query, {
    int page = 1,
    int pageSize = 25,
    bool byPulls = false,
  }) async {
    final json = await _get(
      Uri.https('hub.docker.com', '/v2/search/repositories/', {
        'query': query,
        if (byPulls) 'ordering': '-pull_count',
        'page': '$page',
        'page_size': '$pageSize',
      }),
      notFound: 'Docker Hub found nothing for "$query".',
    );
    return HubRepoPage(
      total: (json['count'] as num?)?.toInt() ?? 0,
      repos: [
        for (final r in (json['results'] as List? ?? const []))
          HubRepo.fromSearchJson(r as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<HubRepoDetail> detail(String namespace, String name) async {
    final json = await _get(
      Uri.https(
        'hub.docker.com',
        '/v2/repositories/${Uri.encodeComponent(namespace)}/'
            '${Uri.encodeComponent(name)}/',
      ),
      notFound: 'Docker Hub has no repository "$namespace/$name".',
    );
    return HubRepoDetail.fromJson(json);
  }

  @override
  Future<HubTagPage> tags(
    String namespace,
    String name, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final json = await _get(
      Uri.https(
        'hub.docker.com',
        '/v2/repositories/${Uri.encodeComponent(namespace)}/'
            '${Uri.encodeComponent(name)}/tags/',
        {'page': '$page', 'page_size': '$pageSize', 'ordering': 'last_updated'},
      ),
      notFound: 'Docker Hub has no repository "$namespace/$name".',
    );
    return HubTagPage(
      total: (json['count'] as num?)?.toInt() ?? 0,
      tags: [
        for (final t in (json['results'] as List? ?? const []))
          HubTag.fromJson(t as Map<String, dynamic>),
      ],
    );
  }

  /// GETs [uri] and decodes the JSON object, turning every failure into a
  /// [DockerException] with a next step.
  Future<Map<String, dynamic>> _get(
    Uri uri, {
    String? token,
    required String notFound,
  }) => _guard(() async {
    final req = await _http.getUrl(uri).timeout(_timeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    final res = await req.close().timeout(_timeout);
    final body = await res.transform(utf8.decoder).join().timeout(_timeout);
    switch (res.statusCode) {
      case 200:
        return jsonDecode(body) as Map<String, dynamic>;
      case 404:
        throw DockerException(
          DockerErrorKind.notFound,
          notFound,
          hint: 'Check the spelling. Names are lower case.',
        );
      case 400:
        // Hub rejects malformed names itself, with a readable reason.
        throw DockerException(
          DockerErrorKind.notFound,
          _hubMessage(body) ?? 'Docker Hub did not accept that name.',
          hint: 'Names are 2 to 30 lower-case letters and digits.',
        );
      case 429:
        throw const DockerException(
          DockerErrorKind.server,
          'Docker Hub is rate limiting requests.',
          hint: 'Wait a minute and refresh.',
        );
      default:
        throw DockerException(
          DockerErrorKind.server,
          'Docker Hub answered ${res.statusCode}.',
        );
    }
  });

  /// Maps transport failures to friendly errors.
  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on DockerException {
      rethrow;
    } on TimeoutException {
      throw const DockerException(
        DockerErrorKind.timeout,
        'Docker Hub did not answer in time.',
        hint: 'Check your internet connection.',
      );
    } on SocketException catch (e) {
      throw DockerException(
        DockerErrorKind.unreachable,
        'Could not reach Docker Hub (${e.message}).',
        hint: 'Check your internet connection.',
      );
    } on HandshakeException {
      throw const DockerException(
        DockerErrorKind.unreachable,
        'Could not make a secure connection to Docker Hub.',
      );
    } on FormatException {
      throw const DockerException(
        DockerErrorKind.server,
        'Docker Hub sent a reply this app could not read.',
      );
    }
  }

  /// Trades a username and password or access token for a short-lived Hub
  /// token. Null when Hub refuses it. Goes to hub.docker.com only.
  Future<String?> _token(RegistryAuth auth) async {
    final req = await _http
        .postUrl(Uri.https('hub.docker.com', '/v2/auth/token'))
        .timeout(_timeout);
    req.headers.contentType = ContentType.json;
    req.write(
      jsonEncode({'identifier': auth.username, 'secret': auth.password}),
    );
    final res = await req.close().timeout(_timeout);
    final body = await res.transform(utf8.decoder).join().timeout(_timeout);
    if (res.statusCode != 200) return null;
    final t = (jsonDecode(body) as Map<String, dynamic>)['access_token'];
    return t is String && t.isNotEmpty ? t : null;
  }

  static String? _hubMessage(String body) {
    try {
      final m = (jsonDecode(body) as Map<String, dynamic>)['message'];
      return m is String && m.isNotEmpty ? 'Docker Hub: $m' : null;
    } on FormatException {
      return null;
    }
  }

  @override
  void close() => _http.close(force: true);
}
