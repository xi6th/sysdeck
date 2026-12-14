import 'dart:convert';

import '../models/disk_scan.dart';

int? _int(Object? v) => v is int ? v : int.tryParse('${v ?? ''}');
bool _bool(Object? v) => v == true || v == 1 || v == '1';
String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty || s == 'null' ? null : s;
}

/// Parses `lsblk -J -b` output into drives with their partitions flattened
/// in display order.
List<BlockDisk> parseLsblk(String source) {
  final root = jsonDecode(source);
  final out = <BlockDisk>[];
  if (root is! Map || root['blockdevices'] is! List) return out;

  Partition part(Map n, int depth) {
    final mounts = <String>[];
    final mp = n['mountpoints'];
    if (mp is List) {
      for (final m in mp) {
        final s = _str(m);
        if (s != null) mounts.add(s);
      }
    }
    final single = _str(n['mountpoint']);
    if (mounts.isEmpty && single != null) mounts.add(single);
    return Partition(
      name: _str(n['name']) ?? '?',
      path: _str(n['path']) ?? '/dev/${_str(n['name'])}',
      type: _str(n['type']) ?? 'part',
      size: _int(n['size']) ?? 0,
      mountpoints: mounts,
      depth: depth,
      fstype: _str(n['fstype']),
      label: _str(n['label']),
      partLabel: _str(n['partlabel']),
      partType: _str(n['parttypename']),
      used: _int(n['fsused']),
      avail: _int(n['fsavail']),
      readOnly: _bool(n['ro']),
    );
  }

  for (final d in root['blockdevices'] as List) {
    if (d is! Map) continue;
    final parts = <Partition>[];
    void walk(List kids, int depth) {
      for (final k in kids) {
        if (k is! Map) continue;
        parts.add(part(k, depth));
        final more = k['children'];
        if (more is List) walk(more, depth + 1);
      }
    }

    final self = part(d, 0);
    // A drive formatted without a partition table is its own partition.
    if (self.fstype != null || self.mountpoints.isNotEmpty) parts.add(self);
    final kids = d['children'];
    if (kids is List) walk(kids, 1);

    final model = [
      _str(d['vendor']),
      _str(d['model']),
    ].whereType<String>().join(' ');
    out.add(
      BlockDisk(
        name: self.name,
        path: self.path,
        model: model,
        size: self.size,
        removable: _bool(d['rm']) || _bool(d['hotplug']),
        readOnly: self.readOnly,
        type: self.type,
        partitions: parts,
      ),
    );
  }
  return out;
}
