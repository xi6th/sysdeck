import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Docker's MCP plugin has changed its JSON between releases, so everything
/// here reads defensively: a missing field becomes a sensible default rather
/// than an error, and several spellings of the same field are accepted.

/// Decodes [text], or returns null when it is empty or not JSON (some
/// commands print warnings before or instead of JSON).
Object? decodeLooseJson(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  try {
    return jsonDecode(t);
  } on FormatException {
    // Skip leading noise such as a deprecation warning.
    final start = t.indexOf(RegExp(r'[\[{]'));
    if (start <= 0) return null;
    try {
      return jsonDecode(t.substring(start));
    } on FormatException {
      return null;
    }
  }
}

/// Turns the common JSON shapes into a list of records:
/// `[{...}]`, `{"servers": [{...}]}` or `{"servers": {"name": {...}}}`.
/// A map keyed by name gets that key copied into the record as `name`.
List<Map<String, dynamic>> asRecords(Object? json) {
  List<Map<String, dynamic>> fromList(List<dynamic> l) => [
    for (final e in l)
      if (e is Map<String, dynamic>) e else if (e is String) {'name': e},
  ];

  List<Map<String, dynamic>> fromNamedMap(Map<String, dynamic> m) => [
    for (final e in m.entries)
      if (e.value is Map<String, dynamic>)
        {'name': e.key, ...(e.value as Map<String, dynamic>)},
  ];

  if (json is List) return fromList(json);
  if (json is Map<String, dynamic>) {
    for (final v in json.values) {
      if (v is List && (v.isEmpty || v.first is Map || v.first is String)) {
        return fromList(v);
      }
    }
    for (final v in json.values) {
      if (v is Map<String, dynamic> &&
          v.isNotEmpty &&
          v.values.every((e) => e is Map)) {
        return fromNamedMap(v);
      }
    }
  }
  return const [];
}

String? _str(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  return null;
}

bool? _bool(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is bool) return v;
    if (v is String) {
      final s = v.toLowerCase();
      if (const {
        'true',
        'yes',
        'enabled',
        'connected',
        'authorized',
      }.contains(s)) {
        return true;
      }
      if (const {'false', 'no', 'disabled', 'disconnected'}.contains(s)) {
        return false;
      }
    }
  }
  return null;
}

int? _count(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v.toInt();
    if (v is List) return v.length;
    if (v is Map) return v.length;
  }
  return null;
}

@immutable
class McpServer {
  const McpServer({
    required this.name,
    this.description,
    this.toolCount,
    this.needsOAuth = false,
    this.secrets = const [],
  });

  factory McpServer.fromJson(Map<String, dynamic> j) => McpServer(
    name: _str(j, ['name', 'server', 'id', 'title']) ?? 'unknown',
    description: _str(j, ['description', 'summary', 'title']),
    toolCount: _count(j, ['toolCount', 'tool_count', 'tools']),
    needsOAuth: j['oauth'] != null || j['oauthProvider'] != null,
    secrets: [
      for (final s in (j['secrets'] as List?) ?? const [])
        if (s is Map && s['name'] is String)
          s['name'] as String
        else if (s is String)
          s,
    ],
  );

  final String name;
  final String? description;
  final int? toolCount;
  final bool needsOAuth;
  final List<String> secrets;
}

@immutable
class McpProfile {
  const McpProfile({
    required this.id,
    required this.name,
    this.servers = const [],
  });

  factory McpProfile.fromJson(Map<String, dynamic> j) {
    final id = _str(j, ['id', 'name']) ?? 'unknown';
    final raw = j['servers'];
    final names = <String>[
      if (raw is List)
        for (final s in raw)
          if (s is String)
            s
          else if (s is Map)
            _str(s.cast<String, dynamic>(), ['name', 'server', 'id']) ?? '?',
      if (raw is Map) ...raw.keys.cast<String>(),
    ];
    return McpProfile(
      id: id,
      name: _str(j, ['name', 'id']) ?? id,
      servers: names,
    );
  }

  final String id;
  final String name;
  final List<String> servers;
}

@immutable
class McpClient {
  const McpClient({
    required this.name,
    required this.connected,
    this.profile,
    this.detail,
  });

  factory McpClient.fromJson(Map<String, dynamic> j) {
    final connected = _bool(j, [
      'connected',
      'isConnected',
      'configured',
      'isMcpConfigured',
    ]);
    return McpClient(
      name: _str(j, ['name', 'client', 'id', 'displayName']) ?? 'unknown',
      connected: connected ?? false,
      profile: _str(j, ['profile', 'profileId']),
      detail: _str(j, ['configPath', 'path', 'status', 'description']),
    );
  }

  final String name;
  final bool connected;
  final String? profile;
  final String? detail;
}

@immutable
class McpOAuthApp {
  const McpOAuthApp({required this.name, required this.authorized});

  factory McpOAuthApp.fromJson(Map<String, dynamic> j) => McpOAuthApp(
    name: _str(j, ['app', 'name', 'provider', 'id']) ?? 'unknown',
    authorized:
        _bool(j, ['authorized', 'isAuthorized', 'connected']) ??
        (_str(j, ['status', 'state'])?.toLowerCase().contains('author') ??
            false),
  );

  final String name;
  final bool authorized;
}

/// Names only: the values are never read back.
@immutable
class McpSecret {
  const McpSecret(this.name, {this.provider});
  final String name;
  final String? provider;
}

/// Plain `ls` output: a header line, then one secret per row, name first.
List<McpSecret> parseSecretTable(String text) {
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isNotEmpty &&
      RegExp(
        r'^(name|secret|key)\b',
        caseSensitive: false,
      ).hasMatch(lines[0])) {
    lines.removeAt(0);
  }
  return [
    for (final l in lines)
      if (!l.startsWith('No ') && !l.startsWith('no '))
        McpSecret(l.split(RegExp(r'\s+')).first),
  ];
}

/// Names a catalog entry and what it offers.
@immutable
class McpCatalogServer {
  const McpCatalogServer({
    required this.name,
    this.description,
    this.toolCount,
    this.needsOAuth = false,
  });

  factory McpCatalogServer.fromServer(McpServer s) => McpCatalogServer(
    name: s.name,
    description: s.description,
    toolCount: s.toolCount,
    needsOAuth: s.needsOAuth,
  );

  final String name;
  final String? description;
  final int? toolCount;
  final bool needsOAuth;
}
