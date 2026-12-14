import 'dart:async';
import 'dart:io';

import '../models/disk_scan.dart';

/// Fills in [Partition.os] for every partition that gives itself away.
///
/// Read-only and best effort: a mounted partition is peeked at (its
/// `os-release`, a `Windows` folder, its EFI boot entries); an unmounted one
/// is judged from its GPT type and label only, because looking inside would
/// mean mounting it. Anything slow or unreadable is simply left unlabelled.
Future<List<BlockDisk>> withOperatingSystems(List<BlockDisk> disks) async {
  final out = <BlockDisk>[];
  for (final d in disks) {
    final labelled = await Future.wait([
      for (final p in d.partitions)
        detectOperatingSystem(p)
            .timeout(const Duration(seconds: 2), onTimeout: () => null)
            .catchError((_) => null)
            .then(p.withOs),
    ]);
    out.add(
      BlockDisk(
        name: d.name,
        path: d.path,
        model: d.model,
        size: d.size,
        removable: d.removable,
        readOnly: d.readOnly,
        type: d.type,
        partitions: labelled,
      ),
    );
  }
  return out;
}

/// What [p] holds, or null when nothing says so.
Future<String?> detectOperatingSystem(Partition p) async {
  final root = p.mountpoint;
  if (root != null && p.hasFilesystem) {
    final found = await _inspectMounted(root, p.fstype);
    if (found != null) return found;
  }
  return _fromMetadata(p);
}

Future<String?> _inspectMounted(String root, String? fstype) async {
  final base = root.endsWith('/') ? root : '$root/';
  for (final rel in const ['etc/os-release', 'usr/lib/os-release']) {
    final f = File('$base$rel');
    if (await f.exists()) {
      final name = _prettyName(await f.readAsString());
      if (name != null) return name;
    }
  }
  if (await Directory('${base}Windows/System32').exists()) return 'Windows';
  if (await File(
    '${base}System/Library/CoreServices/SystemVersion.plist',
  ).exists()) {
    return 'macOS';
  }
  final efi = Directory('${base}EFI');
  if (await efi.exists()) {
    final names = <String>{};
    await for (final e in efi.list(followLinks: false)) {
      if (e is! Directory) continue;
      final n = _bootLoaderOs(
        e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      );
      if (n != null) names.add(n);
    }
    if (names.isNotEmpty) {
      final sorted = names.toList()..sort();
      return 'Boots ${sorted.join(' · ')}';
    }
  }
  return null;
}

/// `PRETTY_NAME` from an os-release file, else `NAME` + `VERSION`.
String? _prettyName(String text) {
  final values = <String, String>{};
  for (final line in text.split('\n')) {
    final i = line.indexOf('=');
    if (i <= 0 || line.startsWith('#')) continue;
    var v = line.substring(i + 1).trim();
    if (v.length >= 2 &&
        (v.startsWith('"') && v.endsWith('"') ||
            v.startsWith("'") && v.endsWith("'"))) {
      v = v.substring(1, v.length - 1);
    }
    values[line.substring(0, i).trim()] = v;
  }
  final pretty = values['PRETTY_NAME'];
  if (pretty != null && pretty.isNotEmpty) return pretty;
  final name = values['NAME'];
  if (name == null || name.isEmpty) return null;
  final version = values['VERSION'];
  return version == null || version.isEmpty ? name : '$name $version';
}

/// Folder name under `EFI/` → the system that installed it.
String? _bootLoaderOs(String folder) {
  const known = {
    'microsoft': 'Windows',
    'debian': 'Debian',
    'ubuntu': 'Ubuntu',
    'fedora': 'Fedora',
    'arch': 'Arch Linux',
    'opensuse': 'openSUSE',
    'pop': 'Pop!_OS',
    'linuxmint': 'Linux Mint',
    'manjaro': 'Manjaro',
    'endeavouros': 'EndeavourOS',
    'zorin': 'Zorin OS',
    'kali': 'Kali Linux',
    'centos': 'CentOS',
    'rocky': 'Rocky Linux',
    'almalinux': 'AlmaLinux',
    'elementary': 'elementary OS',
    'nixos': 'NixOS',
    'apple': 'macOS',
  };
  return known[folder.toLowerCase()];
}

/// What can be said without opening the partition.
String? _fromMetadata(Partition p) {
  final type = (p.partType ?? '').toLowerCase();
  final names = '${p.label ?? ''} ${p.partLabel ?? ''}'.toLowerCase();
  if (type.contains('windows recovery')) return 'Windows recovery';
  if (type.contains('microsoft reserved')) return 'Windows (reserved)';
  if (type.contains('apple') || p.fstype == 'apfs' || p.fstype == 'hfsplus') {
    return 'macOS';
  }
  if (type.startsWith('linux root') || type.startsWith('linux home')) {
    return 'Linux';
  }
  final ntfs = p.fstype == 'ntfs' || p.fstype == 'BitLocker';
  if ((ntfs || type.contains('microsoft basic data')) &&
      RegExp(r'\bwindows\b|\bwin(10|11)\b').hasMatch(names)) {
    return 'Windows';
  }
  if (p.fstype == 'BitLocker') return 'Windows (BitLocker)';
  return null;
}
