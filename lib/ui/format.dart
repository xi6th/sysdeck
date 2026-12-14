String formatBytes(num bytes, {int decimals = 1}) {
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KiB', 'MiB', 'GiB', 'TiB'];
  var value = bytes / 1024;
  var i = 0;
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024;
    i++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : decimals)} ${units[i]}';
}

String formatRate(num bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

String formatPercent(double v) =>
    v >= 100 ? '${v.round()}%' : '${v.toStringAsFixed(1)}%';

String formatDuration(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds}s';
  if (d.inMinutes < 60) return '${d.inMinutes}m';
  if (d.inHours < 24) return '${d.inHours}h ${d.inMinutes % 60}m';
  return '${d.inDays}d ${d.inHours % 24}h';
}

String formatClock(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// "3 days ago", "just now". Coarse on purpose.
String formatAge(DateTime? t, {DateTime? now}) {
  if (t == null) return '—';
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 60) return '${d.inDays} d ago';
  if (d.inDays < 730) return '${(d.inDays / 30).floor()} mo ago';
  return '${(d.inDays / 365).floor()} y ago';
}

/// 1234 -> "1.2K", 1187829416 -> "1.2B".
String formatCount(num n) {
  const units = [(1e9, 'B'), (1e6, 'M'), (1e3, 'K')];
  for (final (size, suffix) in units) {
    if (n >= size) {
      final v = n / size;
      return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}$suffix';
    }
  }
  return n.toStringAsFixed(0);
}
