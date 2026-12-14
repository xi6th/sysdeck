import 'package:flutter/foundation.dart';

import 'resources.dart';

/// One tag of a Docker Hub repository.
@immutable
class HubTag {
  const HubTag({
    required this.name,
    required this.updated,
    required this.sizeBytes,
    required this.platforms,
    required this.digest,
  });

  final String name;
  final DateTime? updated;

  /// Compressed size of the whole tag, in bytes.
  final int sizeBytes;

  /// `linux/amd64`, `linux/arm64`, ... as Hub lists them.
  final List<String> platforms;
  final String? digest;

  factory HubTag.fromJson(Map<String, dynamic> j) {
    final images = (j['images'] as List? ?? const []).cast<Map>();
    final platforms = <String>{
      for (final i in images)
        if (i['architecture'] is String && i['architecture'] != 'unknown')
          '${i['os'] ?? 'linux'}/${i['architecture']}'
              '${(i['variant'] as String?)?.isNotEmpty == true ? '/${i['variant']}' : ''}',
    };
    return HubTag(
      name: j['name'] as String,
      updated: DateTime.tryParse((j['last_updated'] as String?) ?? ''),
      sizeBytes: (j['full_size'] as num?)?.toInt() ?? 0,
      platforms: platforms.toList()..sort(),
      digest: j['digest'] as String?,
    );
  }
}

/// A page of tags with the full count.
@immutable
class HubTagPage {
  const HubTagPage({required this.tags, required this.total});
  final List<HubTag> tags;
  final int total;
}

/// Everything Docker Hub's repository page shows, from its public API.
@immutable
class HubRepoDetail {
  const HubRepoDetail({
    required this.repo,
    required this.overview,
    required this.categories,
    required this.registered,
  });

  final HubRepo repo;

  /// The long description, in Markdown.
  final String overview;
  final List<String> categories;
  final DateTime? registered;

  factory HubRepoDetail.fromJson(Map<String, dynamic> j) => HubRepoDetail(
    repo: HubRepo.fromJson(j),
    overview: (j['full_description'] as String?) ?? '',
    categories: [
      for (final c in (j['categories'] as List? ?? const []))
        if (c is Map && c['name'] is String) c['name'] as String,
    ],
    registered: DateTime.tryParse((j['date_registered'] as String?) ?? ''),
  );
}
