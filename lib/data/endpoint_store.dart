import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/endpoint.dart';

/// Remembers which Docker host the user chose.
class EndpointStore {
  static const _key = 'docker_endpoint';

  Future<DockerEndpoint?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      return DockerEndpoint.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on Object {
      return null;
    }
  }

  Future<void> save(DockerEndpoint endpoint) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(endpoint.toJson()));
  }
}
