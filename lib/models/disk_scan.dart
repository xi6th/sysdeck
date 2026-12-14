/// One file or folder in a disk scan.
class DiskEntry {
  const DiskEntry({
    required this.path,
    required this.bytes,
    required this.isDir,
    this.isLink = false,
    this.pending = false,
  });
  final String path;
  final int bytes;
  final bool isDir;
  final bool isLink;

  /// A folder whose size is still being measured.
  final bool pending;

  String get name {
    final i = path.lastIndexOf('/');
    return i < 0 || i == path.length - 1 ? path : path.substring(i + 1);
  }

  /// Folder that holds this entry.
  String get parent {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }
}

/// A scan in progress or finished. Updates arrive while `du` is still
/// working, so the list fills in instead of making you wait.
class ScanUpdate {
  const ScanUpdate({
    required this.entries,
    required this.count,
    required this.total,
    required this.done,
    required this.unreadable,
  });

  /// The largest entries so far, biggest first.
  final List<DiskEntry> entries;

  /// How many entries exist in all (entries is capped).
  final int count;

  /// Bytes in the whole scanned folder (or all large files found).
  final int total;
  final bool done;

  /// Items the scan was not allowed to read.
  final int unreadable;
}

/// A partition, or any other block device that can hold data (an unlocked
/// encrypted volume, an LVM volume, a whole disk with no partition table).
class Partition {
  const Partition({
    required this.name,
    required this.path,
    required this.type,
    required this.size,
    required this.mountpoints,
    required this.depth,
    this.fstype,
    this.label,
    this.partLabel,
    this.partType,
    this.os,
    this.used,
    this.avail,
    this.readOnly = false,
  });

  /// Kernel name, e.g. `nvme0n1p2`.
  final String name;

  /// `/dev/…` path.
  final String path;

  /// part, disk, crypt, lvm, raid…
  final String type;
  final int size;
  final List<String> mountpoints;

  /// 0 for a whole disk used directly, 1 for a partition, 2 for a volume
  /// inside one.
  final int depth;
  final String? fstype;
  final String? label;
  final String? partLabel;

  /// GPT partition type name, e.g. `EFI System` (from `lsblk`).
  final String? partType;

  /// The operating system this partition holds or boots, when it could be
  /// told (e.g. `Debian GNU/Linux 13 (trixie)`, `Windows`).
  final String? os;
  final int? used;
  final int? avail;
  final bool readOnly;

  Partition withOs(String? os) => Partition(
    name: name,
    path: path,
    type: type,
    size: size,
    mountpoints: mountpoints,
    depth: depth,
    fstype: fstype,
    label: label,
    partLabel: partLabel,
    partType: partType,
    os: os,
    used: used,
    avail: avail,
    readOnly: readOnly,
  );

  /// Where it is mounted, if anywhere. Swap is not a place you can browse.
  String? get mountpoint {
    for (final m in mountpoints) {
      if (m.isNotEmpty && m != '[SWAP]') return m;
    }
    return null;
  }

  bool get mounted => mountpoint != null;
  bool get isSwap => fstype == 'swap' || mountpoints.contains('[SWAP]');
  bool get encrypted => fstype == 'crypto_LUKS';

  /// Holds a filesystem you could mount and look inside.
  bool get hasFilesystem =>
      fstype != null &&
      fstype!.isNotEmpty &&
      !isSwap &&
      !encrypted &&
      fstype != 'LVM2_member' &&
      fstype != 'linux_raid_member';

  /// Mounts the system depends on. Unmounting these would break the
  /// running desktop, so the app does not offer it.
  bool get isSystemMount {
    final m = mountpoint;
    if (m == null) return false;
    const protected = {
      '/', '/boot', '/boot/efi', '/home', '/usr', '/var', '/etc', '/opt', //
      '/srv', '/tmp', '/nix',
    };
    return protected.contains(m);
  }

  /// How full the filesystem is, when it is mounted.
  double? get usedFraction {
    final u = used;
    if (u == null) return null;
    final total = avail == null ? size : u + avail!;
    return total <= 0 ? null : u / total;
  }

  String get title => (label != null && label!.isNotEmpty)
      ? label!
      : (partLabel != null && partLabel!.isNotEmpty)
      ? partLabel!
      : name;
}

/// A physical (or virtual) drive and what is on it.
class BlockDisk {
  const BlockDisk({
    required this.name,
    required this.path,
    required this.model,
    required this.size,
    required this.removable,
    required this.readOnly,
    required this.type,
    required this.partitions,
  });
  final String name;
  final String path;
  final String model;
  final int size;
  final bool removable;
  final bool readOnly;
  final String type;
  final List<Partition> partitions;

  bool get isLoop => type == 'loop';
}
