import 'package:flutter/foundation.dart';

/// How far along a release is. Ordered from least to most settled.
enum ReleaseChannel {
  /// A build from source with no release version.
  dev('Development'),
  alpha('Alpha'),
  beta('Beta'),
  rc('Release candidate'),
  stable('Stable');

  const ReleaseChannel(this.label);
  final String label;
}

/// A Sysdeck version such as `1.2.0`, `1.2.0-beta.1` or `1.2.0-rc.2+5`.
///
/// The text after the hyphen names the channel: `alpha`, `beta` or `rc`.
/// No suffix is a stable release.
@immutable
class AppVersion {
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    required this.channel,
    this.preNumber,
    this.build,
  });

  /// What a build reports when it carries no usable version.
  static const unknown = AppVersion(
    major: 0,
    minor: 0,
    patch: 0,
    channel: ReleaseChannel.dev,
  );

  final int major;
  final int minor;
  final int patch;
  final ReleaseChannel channel;

  /// The `1` in `beta.1`, if the pre-release has one.
  final int? preNumber;

  /// The build number after `+`, if any.
  final String? build;

  bool get isStable => channel == ReleaseChannel.stable;
  bool get isPrerelease => !isStable;

  static final _pattern = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z]+)(?:\.(\d+))?)?(?:\+([0-9A-Za-z.]+))?$',
  );

  /// Reads [text], or returns [unknown] if it is not a version Sysdeck uses.
  static AppVersion parse(String text) {
    final m = _pattern.firstMatch(text.trim());
    if (m == null) return unknown;
    final tag = m.group(4);
    final channel = switch (tag) {
      null => ReleaseChannel.stable,
      'alpha' => ReleaseChannel.alpha,
      'beta' => ReleaseChannel.beta,
      'rc' => ReleaseChannel.rc,
      _ => null,
    };
    if (channel == null) return unknown;
    return AppVersion(
      major: int.parse(m.group(1)!),
      minor: int.parse(m.group(2)!),
      patch: int.parse(m.group(3)!),
      channel: channel,
      preNumber: m.group(5) == null ? null : int.parse(m.group(5)!),
      build: m.group(6),
    );
  }

  /// `1.2.0` or `1.2.0-beta.1`, without the build number.
  String get name {
    if (this == unknown) return 'dev';
    final core = '$major.$minor.$patch';
    if (isStable) return core;
    final tag = channel.name;
    return preNumber == null ? '$core-$tag' : '$core-$tag.$preNumber';
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.channel == channel &&
      other.preNumber == preNumber &&
      other.build == build;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, channel, preNumber, build);

  @override
  String toString() => name;
}
