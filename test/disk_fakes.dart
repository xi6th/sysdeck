import 'package:systems/data/disk_scanner.dart';
import 'package:systems/data/lsblk_parser.dart';
import 'package:systems/models/disk_scan.dart';

class FakeScanner implements DiskScanner {
  final revealed = <String>[];
  final scanned = <String>[];
  final modes = <String>[];
  @override
  bool get supported => true;
  @override
  String get home => '/home/me';

  ScanUpdate _u(String root) => ScanUpdate(
    entries: [
      DiskEntry(path: '$root/videos', bytes: 80 << 30, isDir: true),
      DiskEntry(path: '$root/cache', bytes: 15 << 30, isDir: true),
      DiskEntry(path: '$root/notes.txt', bytes: 4 << 10, isDir: false),
    ],
    count: 3,
    total: 100 << 30,
    done: true,
    unreadable: 2,
  );

  @override
  Stream<ScanUpdate> scan(String path) {
    scanned.add(path);
    modes.add('folders');
    return Stream.value(_u(path));
  }

  @override
  Stream<ScanUpdate> biggestFiles(
    String path, {
    int minBytes = 0,
    int limit = 0,
  }) {
    scanned.add(path);
    modes.add('files');
    return Stream.value(_u(path));
  }

  @override
  Future<bool> reveal(String path) async {
    revealed.add(path);
    return true;
  }

  final mounted = <String>[];
  final unmounted = <String>[];
  late List<BlockDisk> disks = parseLsblk(lsblk);

  @override
  Future<List<BlockDisk>> blockDevices() async => disks;
  @override
  Future<String> mount(String device) async {
    mounted.add(device);
    return '/media/me/DATA';
  }

  @override
  Future<void> unmount(String device) async => unmounted.add(device);
}

/// Real `lsblk -J -b` shape: an NVMe with an unmounted NTFS partition, the
/// root and boot partitions, swap, an encrypted one, and a USB stick.
const lsblk = r'''
{"blockdevices":[
 {"name":"nvme0n1","path":"/dev/nvme0n1","type":"disk","size":1000204886016,
  "fstype":null,"label":null,"partlabel":null,"mountpoints":[null],
  "fsused":null,"fsavail":null,"rm":false,"ro":false,"hotplug":false,
  "model":"WD_BLACK SN850X","vendor":null,
  "children":[
   {"name":"nvme0n1p1","path":"/dev/nvme0n1p1","type":"part","size":300146491392,
    "fstype":"ntfs","label":"Windows","partlabel":"Basic data partition",
    "mountpoints":[null],"fsused":null,"fsavail":null,"rm":false,"ro":false,"hotplug":false},
   {"name":"nvme0n1p2","path":"/dev/nvme0n1p2","type":"part","size":500000000000,
    "fstype":"ext4","label":null,"partlabel":null,"mountpoints":["/"],
    "fsused":"475000000000","fsavail":"25000000000","rm":false,"ro":false,"hotplug":false},
   {"name":"nvme0n1p3","path":"/dev/nvme0n1p3","type":"part","size":8000000000,
    "fstype":"swap","label":null,"partlabel":null,"mountpoints":["[SWAP]"],
    "fsused":null,"fsavail":null,"rm":false,"ro":false,"hotplug":false},
   {"name":"nvme0n1p4","path":"/dev/nvme0n1p4","type":"part","size":9000000000,
    "fstype":"crypto_LUKS","label":null,"partlabel":null,"mountpoints":[null],
    "fsused":null,"fsavail":null,"rm":false,"ro":false,"hotplug":false}
  ]},
 {"name":"sdb","path":"/dev/sdb","type":"disk","size":32000000000,
  "fstype":null,"label":null,"partlabel":null,"mountpoints":[null],
  "fsused":null,"fsavail":null,"rm":true,"ro":false,"hotplug":true,
  "model":"Cruzer","vendor":"SanDisk ",
  "children":[
   {"name":"sdb1","path":"/dev/sdb1","type":"part","size":31000000000,
    "fstype":"vfat","label":"USBSTICK","partlabel":null,"mountpoints":[null],
    "fsused":null,"fsavail":null,"rm":true,"ro":false,"hotplug":true}
  ]},
 {"name":"loop0","path":"/dev/loop0","type":"loop","size":60000000,
  "fstype":"squashfs","label":null,"partlabel":null,"mountpoints":["/snap/core/1"],
  "fsused":"60000000","fsavail":"0","rm":false,"ro":true,"hotplug":false}
]}
''';
