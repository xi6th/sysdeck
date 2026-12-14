import 'dart:async';
import '../widgets/blocs_builder.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/disk_scan.dart';
import '../../models/host_metrics.dart';
import '../../state/disk_usage_cubit.dart';
import '../../state/host_cubit.dart';
import '../dialogs/confirm.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/host_widgets.dart';
import '../widgets/message_panel.dart';
import '../widgets/meter_bar.dart';
import '../widgets/page_header.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';
import '../widgets/usage_color.dart';

/// The Disks page: every drive and partition, live read/write, and an
/// analyser for what is eating the space. Click a partition to browse it
/// (or mount it), and any file or folder to jump to it in Files.
class DiskUsagePage extends StatefulWidget {
  const DiskUsagePage({
    super.key,
    required this.controller,
    required this.host,
  });
  final DiskUsageCubit controller;
  final HostCubit host;

  @override
  State<DiskUsagePage> createState() => _DiskUsagePageState();
}

class _DiskUsagePageState extends State<DiskUsagePage> {
  late final TextEditingController _path = TextEditingController(
    text: widget.controller.path,
  );
  Timer? _tick;
  StreamSubscription<Object?>? _sub;
  Timer? _drivesTimer;
  Timer? _hostTimer;
  final _results = GlobalKey();
  DiskUsageCubit get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (widget.host.snapshot == null) widget.host.refresh();
    _c.refreshDrives();
    // Live read/write rates come from the host sampler.
    _hostTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => widget.host.refresh(),
    );
    _drivesTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_c.busy.isEmpty) _c.refreshDrives();
    });
    _sub = _c.stream.listen((_) => _sync());
    // Re-draw the elapsed time while a scan runs.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_c.scanning && mounted) setState(() {});
    });
  }

  bool _autoPicked = false;

  void _sync() {
    // Start with the partition the system runs from, scanned whole.
    if (!_autoPicked && _c.drivesLoaded && _c.path.isEmpty && _c.supported) {
      _autoPicked = true;
      String? where;
      for (final d in _c.drives) {
        for (final p in d.partitions) {
          if (p.mountpoint == '/') where = '/';
        }
      }
      if (where != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _c.path.isEmpty) _c.scan(where!);
        });
      }
    }
    if (_path.text != _c.path && _c.path.isNotEmpty) _path.text = _c.path;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    _drivesTimer?.cancel();
    _hostTimer?.cancel();
    _path.dispose();
    super.dispose();
  }

  Future<void> _reveal(DiskEntry e) async {
    final ok = await _c.scanner.reveal(e.path);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Showing ${e.name} in Files'
                : 'Could not open ${e.path}. It may have been removed, or no '
                      'file manager is installed.',
          ),
        ),
      );
  }

  void _showResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _results.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          duration: reduceMotion(ctx)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          alignment: 0.02,
        );
      }
    });
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// What clicking a partition does: browse it if it is mounted, offer to
  /// mount it if it is not, and explain when there is nothing to browse.
  Future<void> _partition(Partition p) async {
    final m = p.mountpoint;
    if (m != null) {
      _c.scan(m, mode: ScanMode.folders);
      _showResults();
      return;
    }
    if (p.isSwap) {
      _say(
        '${p.name} is swap space (${formatBytes(p.size)}). It is not a '
        'folder you can browse.',
      );
      return;
    }
    if (p.encrypted) {
      _say(
        '${p.name} is encrypted. Unlock it in Files, then it appears '
        'here ready to analyse.',
      );
      return;
    }
    if (!p.hasFilesystem) {
      _say(
        '${p.name} has no filesystem to browse'
        '${p.fstype == null ? '' : ' (${p.fstype})'}.',
      );
      return;
    }
    await _mount(p);
  }

  Future<void> _mount(Partition p) async {
    final ok = await confirm(
      context,
      title: 'Mount ${p.title}?',
      body:
          '${p.path} (${p.fstype}, ${formatBytes(p.size)}) is not mounted. '
          'Mounting makes it readable so it can be analysed, the same as '
          'opening it in Files. Your system may ask for a password.',
      action: 'Mount and analyse',
      destructive: false,
    );
    if (ok == null || !mounted) return;
    String? where;
    final done = await report(
      context,
      () async => where = await _c.mount(p),
      success: 'Mounted ${p.title}',
      failure: 'Could not mount ${p.title}',
    );
    if (done && where != null && mounted) {
      _c.scan(where!, mode: ScanMode.folders);
      _showResults();
    }
  }

  Future<void> _unmount(Partition p) async {
    final ok = await confirm(
      context,
      title: 'Unmount ${p.title}?',
      body:
          'Programs using ${p.mountpoint} lose access to it. Nothing is '
          'deleted, and you can mount it again here.',
      action: 'Unmount',
      destructive: false,
    );
    if (ok == null || !mounted) return;
    await report(
      context,
      () => _c.unmount(p),
      success: 'Unmounted ${p.title}',
      failure: 'Could not unmount ${p.title}',
    );
  }

  Future<void> _openInFiles(Partition p) async {
    final m = p.mountpoint;
    if (m == null) return;
    final ok = await _c.scanner.reveal(m);
    if (mounted && !ok) _say('Could not open $m in Files.');
  }

  /// The partition the current scan sits in: the deepest mount above it.
  Partition? _current() {
    Partition? best;
    for (final d in _c.drives) {
      for (final p in d.partitions) {
        final m = p.mountpoint;
        if (m == null) continue;
        final under =
            _c.path == m || _c.path.startsWith(m == '/' ? '/' : '$m/');
        if (under && (best == null || m.length > best.mountpoint!.length)) {
          best = p;
        }
      }
    }
    return best;
  }

  DiskUsage? _filesystem(List<DiskUsage> disks) {
    DiskUsage? best;
    for (final d in disks) {
      final under =
          _c.path == d.mount ||
          _c.path.startsWith(d.mount == '/' ? '/' : '${d.mount}/');
      if (under && (best == null || d.mount.length > best.mount.length)) {
        best = d;
      }
    }
    return best;
  }

  /// How much of the scanned total this item is: the colour code.
  Level _share(double share) => share >= 0.5
      ? Level.bad
      : share >= 0.2
      ? Level.warn
      : Level.ok;

  @override
  Widget build(BuildContext context) {
    if (!_c.supported) {
      return const MessagePanel(
        icon: Icons.pie_chart_outline,
        title: 'Disk analysis is not available here',
        body: 'It needs Linux. The Docker pages work as usual.',
      );
    }
    return BlocsBuilder(
      blocs: [_c, widget.host],
      builder: (context) => LayoutBuilder(
        builder: (context, box) {
          final phone = box.maxWidth < 600;
          final pad = phone ? 12.0 : 20.0;
          final r = _c.result;
          final disks = widget.host.snapshot?.disks ?? const <DiskUsage>[];
          final fs = _filesystem(disks);
          final host = widget.host.snapshot;
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
            children: [
              PageHeader(
                eyebrow: 'THIS COMPUTER',
                title: 'Disks',
                subtitle:
                    'Every drive and partition, and what is using the space. '
                    'Click a partition to analyse it, then click any file or '
                    'folder to show it in Files.',
                phone: phone,
              ),
              if (host != null) ...[
                const SizedBox(height: 12),
                _Overview(snapshot: host, controller: widget.host),
              ],
              const SizedBox(height: 12),
              _Drives(
                controller: _c,
                current: _current(),
                onTap: _partition,
                onMount: _mount,
                onUnmount: _unmount,
                onOpen: _openInFiles,
              ),
              const SizedBox(height: 12),
              _Toolbar(controller: _c, path: _path, phone: phone),
              const SizedBox(height: 12),
              TileGrid(
                tiles: [
                  StatTile(
                    label: _c.mode == ScanMode.folders
                        ? 'In this folder'
                        : 'Large files found',
                    value: r == null ? '…' : formatBytes(r.total),
                    sub: r == null
                        ? 'Scanning'
                        : '${formatCount(r.count)} '
                              '${_c.mode == ScanMode.folders ? 'items' : 'files over 50 MiB'}',
                  ),
                  if (fs != null)
                    StatTile(
                      label: 'Filesystem ${fs.mount}',
                      value: '${(fs.fraction * 100).toStringAsFixed(0)}% full',
                      level: usageLevel(fs.fraction),
                      fraction: fs.fraction,
                      sub:
                          '${formatBytes(fs.total - fs.used)} free of '
                          '${formatBytes(fs.total)}',
                    ),
                ],
              ),
              const SizedBox(height: 12),
              KeyedSubtree(key: _results, child: _body(context, r, phone)),
              if (r != null) ...[
                const SizedBox(height: 12),
                const Panel(child: _ShareLegend()),
              ],
              if (host != null && host.diskIo.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Activity(snapshot: host),
              ],
            ],
          );
        },
      ),
    );
  }

  /// The result as a tree: each open folder shows what is inside it, with
  /// sizes measured against that folder.
  List<Widget> _rows(BuildContext context, ScanUpdate r, bool phone) {
    final tree = _c.mode == ScanMode.folders;
    final out = <Widget>[];
    var n = 0;
    void divider() {
      if (out.isNotEmpty) {
        out.add(Divider(height: 1, color: context.status.hairline));
      }
    }

    void note(String text, int depth, {Widget? lead}) {
      divider();
      out.add(
        Padding(
          padding: EdgeInsets.fromLTRB(
            16 + (phone ? 14.0 : 22.0) * depth + 36,
            8,
            16,
            8,
          ),
          child: Row(
            children: [
              if (lead != null) ...[lead, const SizedBox(width: 8)],
              Expanded(
                child: Text(
                  text,
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    void add(ScanUpdate u, int depth) {
      for (final e in u.entries) {
        divider();
        final canOpen = tree && e.isDir && !e.isLink;
        final open = canOpen && _c.expanded.contains(e.path);
        out.add(
          Reveal(
            index: depth > 0 || n > 12 ? 0 : n,
            child: _Row(
              entry: e,
              share: u.total == 0 ? 0 : e.bytes / u.total,
              level: _share,
              showParent: !tree,
              depth: depth,
              expandable: canOpen,
              open: open,
              loading: open && _c.loadingDirs.contains(e.path),
              onTap: canOpen ? () => _c.toggle(e.path) : () => _reveal(e),
              onReveal: () => _reveal(e),
              onInside: canOpen
                  ? () => _c.scan(e.path, mode: ScanMode.folders)
                  : null,
              phone: phone,
            ),
          ),
        );
        n++;
        if (!open) continue;
        final kids = _c.children[e.path];
        final err = _c.childErrors[e.path];
        if (err != null) {
          note('Could not read this folder: ${err.message}', depth + 1);
        } else if (kids == null) {
          note(
            'Reading…',
            depth + 1,
            lead: const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        } else {
          if (kids.entries.isEmpty && kids.done) {
            note('Empty folder', depth + 1);
          }
          add(kids, depth + 1);
          if (kids.count > kids.entries.length) {
            note(
              'Showing the largest ${kids.entries.length} of '
              '${formatCount(kids.count)} here.',
              depth + 1,
            );
          }
          if (kids.unreadable > 0) {
            note(
              '${formatCount(kids.unreadable)} items here could not be read.',
              depth + 1,
            );
          }
        }
      }
    }

    add(r, 0);
    return out;
  }

  Widget _body(BuildContext context, ScanUpdate? r, bool phone) {
    if (_c.error != null) {
      return SizedBox(
        height: 280,
        child: MessagePanel(
          icon: Icons.folder_off_outlined,
          tone: context.status.bad,
          title: 'Could not scan ${_c.path}',
          body: _c.error!.message,
          hint: _c.error!.hint,
          actions: [
            FilledButton(
              onPressed: () => _c.scan(_c.path),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    if (r == null && _c.path.isEmpty && _c.drivesLoaded && !_c.scanning) {
      return SizedBox(
        height: 240,
        child: MessagePanel(
          icon: Icons.pie_chart_outline,
          tone: context.scheme.primary,
          title: 'Pick a partition to analyse',
          body:
              'Choose one of the partitions above. The whole partition is '
              'scanned, and clicking a result opens it in Files.',
        ),
      );
    }
    if (r == null) return const SizedBox(height: 320, child: ListSkeleton());
    final secs = _c.startedAt == null
        ? 0
        : DateTime.now().difference(_c.startedAt!).inSeconds;
    final stopped = !r.done && !_c.scanning;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_c.scanning || stopped || r.unreadable > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_c.scanning) ...[
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    Text(
                      'Scanning… ${formatCount(r.count)} items so far · ${secs}s. '
                      'The list updates as folders finish.',
                      style: context.text.bodySmall,
                    ),
                  ],
                  if (stopped)
                    Text(
                      'Scan stopped. These are partial results.',
                      style: context.text.bodySmall?.copyWith(
                        color: context.status.warn,
                      ),
                    ),
                  if (r.unreadable > 0)
                    Text(
                      '${formatCount(r.unreadable)} items could not be read '
                      '(permission denied), so real use may be higher.',
                      style: context.text.bodySmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          if (r.entries.isEmpty)
            SizedBox(
              height: 220,
              child: MessagePanel(
                icon: Icons.check_circle_outline,
                title: _c.mode == ScanMode.files
                    ? 'No files over 50 MiB'
                    : 'This folder is empty',
                body: _c.scanning
                    ? 'Still looking…'
                    : 'Nothing here is using noticeable space.',
              ),
            )
          else
            ..._rows(context, r, phone),
          if (r.count > r.entries.length)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Showing the largest ${r.entries.length} of ${formatCount(r.count)}.',
                style: context.text.bodySmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.controller,
    required this.path,
    required this.phone,
  });
  final DiskUsageCubit controller;
  final TextEditingController path;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final field = TextField(
      controller: path,
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Folder to analyse, e.g. /var',
        prefixIcon: const Icon(Icons.folder_open_outlined, size: 20),
        labelText: 'Folder',
      ),
      onSubmitted: (v) => c.scan(v),
    );
    return Container(
      padding: EdgeInsets.all(phone ? 12 : 16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Up one folder',
                onPressed: c.canGoUp ? c.up : null,
                icon: const Icon(Icons.arrow_upward),
              ),
              Expanded(child: field),
              const SizedBox(width: 8),
              if (c.scanning)
                OutlinedButton.icon(
                  onPressed: c.cancel,
                  icon: const Icon(Icons.stop, size: 18),
                  label: const Text('Stop'),
                )
              else
                FilledButton.icon(
                  onPressed: () => c.scan(path.text),
                  icon: const Icon(Icons.search, size: 18),
                  label: Text(phone ? 'Scan' : 'Scan folder'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<ScanMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: ScanMode.folders,
                    icon: Icon(Icons.folder_outlined, size: 18),
                    label: Text('Folders & files'),
                  ),
                  ButtonSegment(
                    value: ScanMode.files,
                    icon: Icon(Icons.insert_drive_file_outlined, size: 18),
                    label: Text('Biggest files'),
                  ),
                ],
                selected: {c.mode},
                onSelectionChanged: (s) => c.setMode(s.first),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.entry,
    required this.share,
    required this.level,
    required this.showParent,
    required this.depth,
    required this.expandable,
    required this.open,
    required this.loading,
    required this.onTap,
    required this.onReveal,
    required this.onInside,
    required this.phone,
  });
  final int depth;
  final bool expandable;
  final bool open;
  final bool loading;
  final VoidCallback onTap;
  final DiskEntry entry;
  final double share;
  final Level Function(double) level;
  final bool showParent;
  final VoidCallback onReveal;
  final VoidCallback? onInside;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final col = level(share).color(context);
    final muted = context.scheme.onSurfaceVariant;
    final e = entry;
    return Semantics(
      button: true,
      expanded: expandable ? open : null,
      label: expandable
          ? '${open ? 'Collapse' : 'Expand'} ${e.name}, ${formatBytes(e.bytes)}'
          : 'Show ${e.name} in Files, ${formatBytes(e.bytes)}',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16 + (phone ? 14.0 : 22.0) * depth,
            10,
            4,
            10,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                child: expandable
                    ? (loading
                          ? const Center(
                              child: SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : Icon(
                              open ? Icons.expand_more : Icons.chevron_right,
                              size: 20,
                              color: muted,
                            ))
                    : null,
              ),
              Icon(
                e.isLink
                    ? Icons.link
                    : e.isDir
                    ? (open ? Icons.folder_open : Icons.folder)
                    : Icons.insert_drive_file_outlined,
                size: 22,
                color: e.isDir ? context.scheme.primary : muted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFamily: monoFont,
                          fontFamilyFallback: monoFamilies,
                        ),
                      ),
                      if (showParent)
                        Text(
                          e.parent,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(color: muted),
                        ),
                      const SizedBox(height: 6),
                      MeterBar(fraction: share, height: 5, color: col),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: phone ? 84 : 110,
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        e.pending && e.bytes == 0
                            ? 'scanning…'
                            : formatBytes(e.bytes),
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: e.pending
                              ? FontWeight.w400
                              : FontWeight.w600,
                          color: e.pending && e.bytes == 0 ? muted : col,
                          fontFeatures: tabular,
                        ),
                      ),
                      Text(
                        e.pending && e.bytes == 0
                            ? ''
                            : '${(share * 100).toStringAsFixed(share >= 0.1 ? 0 : 1)}%',
                        style: context.text.bodySmall?.copyWith(
                          color: muted,
                          fontFeatures: tabular,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (onInside != null)
                IconButton(
                  tooltip: 'Scan inside ${e.name}',
                  onPressed: onInside,
                  icon: const Icon(Icons.subdirectory_arrow_right, size: 20),
                )
              else
                const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: 'Actions for ${e.name}',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (v) {
                  if (v == 'open') onReveal();
                  if (v == 'copy') {
                    Clipboard.setData(ClipboardData(text: e.path));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied path')),
                    );
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'open', child: Text('Show in Files')),
                  PopupMenuItem(value: 'copy', child: Text('Copy path')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareLegend extends StatelessWidget {
  const _ShareLegend();

  @override
  Widget build(BuildContext context) {
    Widget item(Level l, String t) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: l.color(context),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            t,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        item(Level.ok, 'Under 20% of what you scanned'),
        item(Level.warn, '20–50%: a big consumer'),
        item(Level.bad, 'Over 50%: most of the space is here'),
      ],
    );
  }
}

/// Every drive with its partitions as a grid of cards. Mounted ones are
/// browsed on tap, unmounted ones offer to mount.
class _Drives extends StatelessWidget {
  const _Drives({
    required this.controller,
    required this.current,
    required this.onTap,
    required this.onMount,
    required this.onUnmount,
    required this.onOpen,
  });
  final DiskUsageCubit controller;
  final Partition? current;
  final ValueChanged<Partition> onTap;
  final ValueChanged<Partition> onMount;
  final ValueChanged<Partition> onUnmount;
  final ValueChanged<Partition> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final drives = [
      for (final d in c.drives)
        if (c.showLoops || !d.isLoop) d,
    ];
    final loops = c.drives.where((d) => d.isLoop).length;
    return Section(
      title: 'Drives & partitions',
      trailing: loops == 0
          ? null
          : FilterChip(
              label: Text('Show $loops snap/loop'),
              selected: c.showLoops,
              onSelected: c.setShowLoops,
            ),
      child: !c.drivesLoaded
          ? const LinearProgressIndicator()
          : c.drivesError != null && c.drives.isEmpty
          ? Text(c.drivesError!.message)
          : drives.isEmpty
          ? const Text('No drives were reported.')
          : LayoutBuilder(
              builder: (context, box) {
                const gap = 12.0;
                final cols = box.maxWidth >= 980
                    ? 3
                    : box.maxWidth >= 620
                    ? 2
                    : 1;
                Widget card(Partition p) => _PartitionCard(
                  p: p,
                  selected: identical(p, current),
                  busy: c.busy.contains(p.path),
                  onTap: () => onTap(p),
                  onMount: () => onMount(p),
                  onUnmount: () => onUnmount(p),
                  onOpen: () => onOpen(p),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < drives.length; i++) ...[
                      if (i > 0) const SizedBox(height: 18),
                      _DriveHeader(disk: drives[i]),
                      const SizedBox(height: 10),
                      // Row by row, every card as tall as the tallest.
                      for (
                        var k = 0;
                        k < drives[i].partitions.length;
                        k += cols
                      ) ...[
                        if (k > 0) const SizedBox(height: gap),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var j = 0; j < cols; j++) ...[
                                if (j > 0) const SizedBox(width: gap),
                                Expanded(
                                  child: k + j < drives[i].partitions.length
                                      ? card(drives[i].partitions[k + j])
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _DriveHeader extends StatelessWidget {
  const _DriveHeader({required this.disk});
  final BlockDisk disk;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(
          disk.removable ? Icons.usb : Icons.storage_outlined,
          size: 20,
          color: muted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                disk.model.isEmpty ? disk.name : disk.model,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${formatBytes(disk.size)} · ${disk.path}',
                style: context.text.bodySmall?.copyWith(color: muted),
              ),
              if (disk.removable) const PillBadge('Removable'),
              if (disk.readOnly) const PillBadge('Read-only'),
            ],
          ),
        ),
      ],
    );
  }
}

/// One partition as a card: what it is, how full, and where it is mounted.
class _PartitionCard extends StatelessWidget {
  const _PartitionCard({
    required this.p,
    required this.selected,
    required this.busy,
    required this.onTap,
    required this.onMount,
    required this.onUnmount,
    required this.onOpen,
  });
  final Partition p;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onMount;
  final VoidCallback onUnmount;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    final accent = context.scheme.primary;
    final frac = p.usedFraction;
    final col = frac == null ? null : usageLevel(frac).color(context);
    final state = p.isSwap
        ? 'Swap'
        : p.mounted
        ? null
        : p.encrypted
        ? 'Encrypted'
        : p.hasFilesystem
        ? 'Not mounted'
        : 'No filesystem';
    final action = p.mounted
        ? 'Analyse ${p.title}'
        : p.hasFilesystem
        ? 'Mount ${p.title}'
        : p.title;
    final icon = p.isSwap
        ? Icons.swap_horiz
        : p.encrypted
        ? Icons.lock_outline
        : p.mounted
        ? Icons.folder_open
        : p.hasFilesystem
        ? Icons.eject_outlined
        : Icons.block;

    return Semantics(
      button: true,
      label:
          '$action, ${p.path}, ${p.fstype ?? 'no filesystem'}, '
          '${formatBytes(p.size)}'
          ', ${p.os ?? _kind(p)}'
          '${p.mounted ? ', mounted at ${p.mountpoint}' : ''}'
          '${frac == null ? '' : ', ${(frac * 100).round()}% full'}',
      child: Material(
        color: selected
            ? accent.withValues(alpha: 0.07)
            : context.status.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius + 4),
          side: BorderSide(
            color: selected ? accent : context.status.hairline,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(controlRadius + 4),
          onTap: busy ? null : onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 172),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: (p.mounted ? accent : muted).withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            icon,
                            size: 18,
                            color: p.mounted ? accent : muted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                p.title != p.name ? p.name : p.path,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall?.copyWith(
                                  color: muted,
                                  fontFamily: monoFont,
                                  fontFamilyFallback: monoFamilies,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _menu(context),
                      ],
                    ),
                    ...[
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Row(
                          children: [
                            Icon(
                              p.os == null
                                  ? Icons.label_outline
                                  : Icons.computer_outlined,
                              size: 15,
                              color: p.os == null ? muted : context.accentText,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                p.os ?? _kind(p),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall?.copyWith(
                                  color: p.os == null
                                      ? muted
                                      : context.accentText,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: busy
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: LinearProgressIndicator(),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  frac == null
                                      ? formatBytes(p.size)
                                      : '${(frac * 100).toStringAsFixed(0)}% full',
                                  style: context.text.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: col,
                                    fontFeatures: tabular,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  p.avail != null
                                      ? '${formatBytes(p.avail!)} free of '
                                            '${formatBytes(p.size)}'
                                      : p.mounted
                                      ? 'of ${formatBytes(p.size)}'
                                      : 'Capacity',
                                  style: context.text.bodySmall?.copyWith(
                                    color: muted,
                                    fontFeatures: tabular,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (frac != null)
                                  MeterBar(
                                    fraction: frac,
                                    coded: true,
                                    height: 6,
                                  )
                                else
                                  Container(
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: context.status.hairline,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (p.fstype != null && !p.isSwap)
                            PillBadge(p.fstype!, color: muted),
                          if (state != null) PillBadge(state, color: muted),
                          if (p.readOnly) const PillBadge('Read-only'),
                          if (p.mounted)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 220),
                              child: Text(
                                'Mounted at ${p.mountpoint}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall?.copyWith(
                                  color: muted,
                                  fontFamily: monoFont,
                                  fontFamilyFallback: monoFamilies,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Actions for ${p.name}',
    icon: const Icon(Icons.more_vert, size: 20),
    onSelected: (v) {
      switch (v) {
        case 'scan':
          onTap();
        case 'mount':
          onMount();
        case 'unmount':
          onUnmount();
        case 'open':
          onOpen();
        case 'copy':
          Clipboard.setData(ClipboardData(text: p.path));
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Copied ${p.path}')));
      }
    },
    itemBuilder: (_) => [
      PopupMenuItem(
        value: 'scan',
        enabled: p.mounted,
        child: const Text('Analyse usage'),
      ),
      PopupMenuItem(
        value: 'open',
        enabled: p.mounted,
        child: const Text('Show in Files'),
      ),
      const PopupMenuDivider(),
      if (p.mounted)
        PopupMenuItem(
          value: 'unmount',
          enabled: !p.isSystemMount,
          child: Text(p.isSystemMount ? 'Unmount (system mount)' : 'Unmount'),
        )
      else
        PopupMenuItem(
          value: 'mount',
          enabled: p.hasFilesystem,
          child: const Text('Mount'),
        ),
      const PopupMenuItem(value: 'copy', child: Text('Copy device path')),
    ],
  );
}

/// Totals across every mounted filesystem, and live disk throughput.
class _Overview extends StatelessWidget {
  const _Overview({required this.snapshot, required this.controller});
  final HostSnapshot snapshot;
  final HostCubit controller;

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    final total = s.disks.fold(0, (a, d) => a + d.total);
    final used = s.disks.fold(0, (a, d) => a + d.used);
    final frac = total == 0 ? 0.0 : used / total;
    final fullest = s.disks.isEmpty
        ? null
        : s.disks.map((d) => d.fraction).reduce((a, b) => a > b ? a : b);
    return TileGrid(
      tiles: [
        StatTile(
          label: 'Used',
          value: formatBytes(used),
          level: usageLevel(frac),
          fraction: frac,
          sub: 'of ${formatBytes(total)} across ${s.disks.length} filesystems',
        ),
        StatTile(
          label: 'Read',
          value: formatRate(s.diskRead),
          trend: controller.diskReadHistory,
        ),
        StatTile(
          label: 'Write',
          value: formatRate(s.diskWrite),
          trend: controller.diskWriteHistory,
        ),
        StatTile(
          label: 'Fullest filesystem',
          value: fullest == null
              ? '–'
              : '${(fullest * 100).toStringAsFixed(0)}%',
          level: fullest == null ? null : usageLevel(fullest),
        ),
      ],
    );
  }
}

class _Activity extends StatelessWidget {
  const _Activity({required this.snapshot});
  final HostSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Section(
      title: 'Disk activity',
      child: Column(
        children: [
          for (final d in snapshot.diskIo)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storage_outlined),
              title: Text(
                d.name,
                style: const TextStyle(
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                ),
              ),
              trailing: Text(
                'R ${formatRate(d.readRate)}   W ${formatRate(d.writeRate)}',
                style: context.text.bodySmall?.copyWith(fontFeatures: tabular),
              ),
            ),
        ],
      ),
    );
  }
}

/// What to say about a partition whose operating system could not be told:
/// still a label, so every card has one.
String _kind(Partition p) {
  final type = (p.partType ?? '').toLowerCase();
  if (p.isSwap) return 'Swap space';
  if (p.encrypted) return 'Encrypted volume';
  if (type.contains('efi system')) return 'EFI boot partition';
  if (p.fstype == 'LVM2_member') return 'LVM volume member';
  if (p.fstype == 'linux_raid_member') return 'RAID member';
  if (!p.hasFilesystem) return 'No operating system';
  final fs = (p.fstype ?? '').toUpperCase();
  return p.mounted ? 'Data · $fs' : 'Not mounted · mount to identify';
}
