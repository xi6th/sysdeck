import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';
import 'package:flutter/services.dart';

import '../../models/log_entry.dart';
import '../../state/log_cubit.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/callout.dart';
import '../widgets/host_widgets.dart';
import '../widgets/message_panel.dart';
import '../widgets/page_header.dart';
import '../widgets/skeleton.dart';
import '../widgets/usage_color.dart';

Color _priorityColor(BuildContext context, int p) => p <= 3
    ? context.status.bad
    : p == 4
    ? context.status.warn
    : context.status.idle;

const _levelNames = [
  'Emergency',
  'Alert',
  'Critical',
  'Error',
  'Warning',
  'Notice',
  'Info',
  'Debug',
];

IconData _categoryIcon(LogCategory c) => switch (c) {
  LogCategory.authFailure => Icons.lock_person_outlined,
  LogCategory.sudo => Icons.admin_panel_settings_outlined,
  LogCategory.login => Icons.login,
  LogCategory.accountChange => Icons.manage_accounts_outlined,
  LogCategory.serviceFailure => Icons.settings_suggest_outlined,
  LogCategory.crash => Icons.bug_report_outlined,
  LogCategory.hardware => Icons.memory_outlined,
  LogCategory.usb => Icons.usb,
  LogCategory.firewall => Icons.local_fire_department_outlined,
};

String _stamp(DateTime t, {bool date = false}) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${date ? '${months[t.month - 1]} ${t.day} ' : ''}${formatClock(t)}';
}

/// What the system has been doing: the journal summarised into activity
/// over time, the kinds of event that matter, the messages that keep
/// repeating, and a filterable list of every entry. Read-only.
class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.controller});
  final LogCubit controller;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final _entries = GlobalKey();
  final _search = TextEditingController();
  int _shown = 150;
  LogCubit get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (_c.supported && _c.analysis == null && !_c.loading) _c.load();
    _c.follow();
  }

  @override
  void dispose() {
    _c.unfollow();
    _search.dispose();
    super.dispose();
  }

  void _jumpToEntries() {
    setState(() => _shown = 150);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _entries.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: MediaQuery.disableAnimationsOf(ctx)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_c.supported) {
      return const MessagePanel(
        icon: Icons.receipt_long_outlined,
        title: 'Log analysis is not available here',
        body: 'It needs Linux with systemd. The Docker pages work as usual.',
      );
    }
    return BlocsBuilder(
      blocs: [_c],
      builder: (context) => LayoutBuilder(
        builder: (context, box) {
          final phone = box.maxWidth < 600;
          final pad = phone ? 12.0 : 20.0;
          final a = _c.analysis;
          final header = PageHeader(
            eyebrow: 'THIS COMPUTER',
            title: 'Logs',
            subtitle:
                'What this computer has been doing: errors, security events '
                'and the messages that keep coming back. Read-only.',
            phone: phone,
            actions: [
              _LiveToggle(controller: _c),
              SegmentedButton<LogRange>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final r in LogRange.values)
                    ButtonSegment(
                      value: r,
                      label: Text(r.short),
                      tooltip: 'Last ${r.label}',
                    ),
                ],
                selected: {_c.range},
                onSelectionChanged: (s) => _c.setRange(s.first),
              ),
              IconButton(
                tooltip: 'Read the logs again',
                onPressed: _c.loading ? null : _c.load,
                icon: _c.loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          );
          if (a == null) {
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
              children: [
                header,
                const SizedBox(height: 12),
                if (_c.error != null)
                  SizedBox(
                    height: 280,
                    child: MessagePanel(
                      icon: Icons.receipt_long_outlined,
                      tone: context.status.bad,
                      title: 'Could not read the logs',
                      body: _c.error!.message,
                      hint: _c.error!.hint,
                      actions: [
                        FilledButton(
                          onPressed: _c.load,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  )
                else
                  const SizedBox(height: 420, child: ListSkeleton()),
              ],
            );
          }
          final cats = [
            for (final c in LogCategory.values)
              if ((a.categories[c]?.count ?? 0) > 0) c,
          ];
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
            children: [
              header,
              if (a.limited) ...[
                const SizedBox(height: 12),
                const _AccessNote(),
              ],
              const SizedBox(height: 12),
              TileGrid(
                tiles: [
                  StatTile(
                    label: 'Entries',
                    value: formatCount(a.entries.length),
                    sub: a.truncated
                        ? 'Newest only: more exist in this window'
                        : 'In the last ${_c.range.label}',
                  ),
                  StatTile(
                    label: 'Errors',
                    value: formatCount(a.errors),
                    level: a.errors > 0 ? Level.bad : Level.ok,
                    sub: a.errors > 0 ? 'Error or worse' : 'None',
                  ),
                  StatTile(
                    label: 'Warnings',
                    value: formatCount(a.warnings),
                    level: a.warnings > 0 ? Level.warn : Level.ok,
                    sub: a.warnings > 0 ? 'Worth a look' : 'None',
                  ),
                  StatTile(
                    label: 'Programs logging',
                    value: formatCount(a.sources.length),
                    sub: a.sources.isEmpty
                        ? null
                        : 'Busiest: ${a.sources.first.name}',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _Timeline(analysis: a),
              const SizedBox(height: 12),
              Section(
                title: 'Events that matter',
                child: cats.isEmpty
                    ? Text(
                        'No logins, failures, crashes or hardware errors in '
                        'this window.',
                        style: context.text.bodyMedium,
                      )
                    : Column(
                        children: [
                          for (final c in cats)
                            _EventRow(
                              category: c,
                              stat: a.categories[c]!,
                              peak: a.categories.values.fold<int>(
                                1,
                                (m, s) => math.max(m, s.count),
                              ),
                              selected: _c.category == c,
                              onTap: () {
                                _c.setCategory(_c.category == c ? null : c);
                                _jumpToEntries();
                              },
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 12),
              _Recurring(
                items: a.recurring,
                onTap: (r) {
                  _c.clearFilters();
                  _c.setSource(r.source);
                  _jumpToEntries();
                },
              ),
              const SizedBox(height: 12),
              _Sources(
                sources: a.sources.take(8).toList(),
                onTap: (s) {
                  _c.setSource(s.name);
                  _jumpToEntries();
                },
              ),
              const SizedBox(height: 12),
              KeyedSubtree(
                key: _entries,
                child: _EntryList(
                  controller: _c,
                  search: _search,
                  shown: _shown,
                  onMore: () => setState(() => _shown += 150),
                  onFilter: () => setState(() => _shown = 150),
                  withDate: _c.range.span > const Duration(hours: 24),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shown when the account can only read its own messages.
class _AccessNote extends StatelessWidget {
  const _AccessNote();

  static const _cmd = r'sudo usermod -aG systemd-journal $USER';

  @override
  Widget build(BuildContext context) {
    final warn = context.status.warn;
    return Callout(
      color: warn,
      icon: Icons.visibility_off_outlined,
      title: 'Only your own messages are visible',
      padding: const EdgeInsets.all(14),
      radius: controlRadius + 4,
      fill: 0.08,
      stroke: 0.5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'System, kernel and security logs (failed logins, sudo, '
            'crashes) are kept by the system. To read them here, add '
            'your account to the systemd-journal group yourself, then '
            'sign out and in again. This app never changes that.',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
            decoration: BoxDecoration(
              color: context.scheme.onSurface.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(controlRadius),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    _cmd,
                    style: context.text.bodySmall?.copyWith(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy command',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy, size: 16),
                  onPressed: () {
                    Clipboard.setData(const ClipboardData(text: _cmd));
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Copied. Run it in a terminal yourself.',
                          ),
                        ),
                      );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Entries over time: errors and warnings stacked in their colours, the
/// rest in a neutral tone, so a burst stands out.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.analysis});
  final LogAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final a = analysis;
    final peak = a.buckets.fold<TimeBucket?>(
      null,
      (p, b) => p == null || b.total > p.total ? b : p,
    );
    final muted = context.scheme.onSurfaceVariant;
    return Section(
      title: 'Activity over time',
      child: Semantics(
        container: true,
        label:
            'Activity chart. ${formatCount(a.entries.length)} entries, '
            '${a.errors} errors, ${a.warnings} warnings.'
            '${peak == null ? '' : ' Busiest around ${_stamp(peak.start, date: true)} with ${peak.total} entries.'}',
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 110,
                child: CustomPaint(
                  painter: _TimelinePainter(
                    buckets: a.buckets,
                    base: context.scheme.primary.withValues(alpha: 0.45),
                    warn: context.status.warn,
                    bad: context.status.bad,
                    grid: context.status.hairline,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      _stamp(a.from, date: true),
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(color: muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _stamp(a.to, date: true),
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(color: muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _Key(context.scheme.primary.withValues(alpha: 0.45), 'Other'),
                  _Key(context.status.warn, 'Warnings'),
                  _Key(context.status.bad, 'Errors'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(this.color, this.text);
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Text(
        text,
        style: context.text.bodySmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.buckets,
    required this.base,
    required this.warn,
    required this.bad,
    required this.grid,
  });
  final List<TimeBucket> buckets;
  final Color base;
  final Color warn;
  final Color bad;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()..color = grid,
    );
    if (buckets.isEmpty) return;
    final peak = buckets.fold<int>(1, (m, b) => math.max(m, b.total));
    final slot = size.width / buckets.length;
    final w = math.max(1.0, slot - 2);
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      if (b.total == 0) continue;
      final x = i * slot + (slot - w) / 2;
      double h(int n) => size.height * n / peak;
      var y = size.height;
      void bar(int n, Color c) {
        if (n <= 0) return;
        final bh = math.max(2.0, h(n));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y - bh, w, bh),
            const Radius.circular(1.5),
          ),
          Paint()..color = c,
        );
        y -= bh;
      }

      bar(b.errors, bad);
      bar(b.warnings, warn);
      bar(b.total - b.errors - b.warnings, base);
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.buckets != buckets || old.base != base || old.bad != bad;
}

/// One kind of event as a ranked bar: the count says how much, the colour
/// how serious, and the latest message shows what it looked like.
class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.category,
    required this.stat,
    required this.peak,
    required this.selected,
    required this.onTap,
  });
  final LogCategory category;
  final CategoryStat stat;
  final int peak;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    final col = category.severe ? context.status.bad : context.scheme.primary;
    final latest = stat.latest.isEmpty ? null : stat.latest.first;
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${category.label}, ${stat.count} events. '
          '${selected ? 'Showing them below. Activate to clear.' : 'Activate to list them.'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(controlRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: selected
                ? context.scheme.primary.withValues(alpha: 0.08)
                : null,
            borderRadius: BorderRadius.circular(controlRadius),
          ),
          child: ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(_categoryIcon(category), size: 20, color: col),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              category.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatCount(stat.count),
                            style: context.text.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: category.severe ? col : null,
                              fontFeatures: tabular,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: stat.count / peak,
                          minHeight: 4,
                          backgroundColor: context.status.hairline,
                          color: col,
                        ),
                      ),
                      if (latest != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${_stamp(latest.time)}  ${latest.message}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(
                            color: muted,
                            fontFamily: monoFont,
                            fontFamilyFallback: monoFamilies,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Switches live following on and off, and says how fresh the view is.
class _LiveToggle extends StatelessWidget {
  const _LiveToggle({required this.controller});
  final LogCubit controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final on = c.live;
    final at = c.updatedAt;
    return Tooltip(
      message: on
          ? 'Following the journal. New entries appear within a few seconds.'
          : 'Paused. Turn on to follow the journal.',
      child: FilterChip(
        avatar: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: on ? context.status.ok : context.status.idle,
            shape: BoxShape.circle,
          ),
        ),
        label: Text(
          on
              ? 'Live${c.arrived > 0 ? ' · +${formatCount(c.arrived)}' : ''}'
                    '${at == null ? '' : ' · ${formatClock(at)}'}'
              : 'Paused',
        ),
        selected: on,
        showCheckmark: false,
        onSelected: c.setLive,
      ),
    );
  }
}

class _Recurring extends StatelessWidget {
  const _Recurring({required this.items, required this.onTap});
  final List<RecurringMessage> items;
  final ValueChanged<RecurringMessage> onTap;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Section(
      title: 'Problems that keep coming back',
      child: items.isEmpty
          ? Text(
              'No warning or error repeated in this window.',
              style: context.text.bodyMedium,
            )
          : Column(
              children: [
                for (final r in items.take(10)) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(controlRadius),
                    onTap: () => onTap(r),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 4,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 56,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _priorityColor(
                                context,
                                r.priority,
                              ).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '×${formatCount(r.count)}',
                              style: context.text.labelMedium?.copyWith(
                                color: _priorityColor(context, r.priority),
                                fontWeight: FontWeight.w600,
                                fontFeatures: tabular,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.sample,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodySmall?.copyWith(
                                    fontFamily: monoFont,
                                    fontFamilyFallback: monoFamilies,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${r.source} · last ${formatAge(r.last)}',
                                  style: context.text.labelSmall?.copyWith(
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _Sources extends StatelessWidget {
  const _Sources({required this.sources, required this.onTap});
  final List<SourceStat> sources;
  final ValueChanged<SourceStat> onTap;

  @override
  Widget build(BuildContext context) {
    final peak = sources.fold<int>(1, (m, s) => math.max(m, s.count));
    return Section(
      title: 'Noisiest programs',
      child: Column(
        children: [
          for (final s in sources)
            InkWell(
              borderRadius: BorderRadius.circular(controlRadius),
              onTap: () => onTap(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall?.copyWith(
                          fontFamily: monoFont,
                          fontFamilyFallback: monoFamilies,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: s.count / peak,
                          minHeight: 6,
                          backgroundColor: context.status.hairline,
                          color: s.errors > 0
                              ? context.status.bad
                              : s.warnings > 0
                              ? context.status.warn
                              : context.scheme.primary.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 70,
                      child: Text(
                        formatCount(s.count),
                        textAlign: TextAlign.end,
                        style: context.text.bodySmall?.copyWith(
                          fontFeatures: tabular,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.controller,
    required this.search,
    required this.shown,
    required this.onMore,
    required this.onFilter,
    required this.withDate,
  });
  final LogCubit controller;
  final TextEditingController search;
  final int shown;
  final VoidCallback onMore;
  final VoidCallback onFilter;
  final bool withDate;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final list = c.filtered;
    final muted = context.scheme.onSurfaceVariant;
    return Section(
      title: 'Entries',
      trailing: Text(
        c.filtering
            ? '${formatCount(list.length)} match'
            : formatCount(list.length),
        style: context.text.bodySmall?.copyWith(color: muted),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  controller: search,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Search messages or programs',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                  onChanged: (v) {
                    c.setQuery(v);
                    onFilter();
                  },
                ),
              ),
              for (final s in LogSeverity.values)
                ChoiceChip(
                  label: Text(s.label),
                  selected: c.severity == s,
                  onSelected: (_) {
                    c.setSeverity(s);
                    onFilter();
                  },
                ),
              if (c.sourceFilter != null)
                InputChip(
                  label: Text('Program: ${c.sourceFilter}'),
                  onDeleted: () {
                    c.setSource(null);
                    onFilter();
                  },
                ),
              if (c.category != null)
                InputChip(
                  label: Text(c.category!.label),
                  onDeleted: () {
                    c.setCategory(null);
                    onFilter();
                  },
                ),
              if (c.filtering)
                TextButton(
                  onPressed: () {
                    search.clear();
                    c.clearFilters();
                    onFilter();
                  },
                  child: const Text('Clear filters'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  c.filtering
                      ? 'Nothing matches these filters.'
                      : 'No entries in this window.',
                  style: context.text.bodyMedium?.copyWith(color: muted),
                ),
              ),
            )
          else ...[
            for (final e in list.take(shown)) ...[
              Divider(height: 1, color: context.status.hairline),
              _EntryRow(entry: e, withDate: withDate),
            ],
            if (list.length > shown)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Center(
                  child: OutlinedButton(
                    onPressed: onMore,
                    child: Text(
                      'Show more (${formatCount(list.length - shown)} left)',
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _EntryRow extends StatefulWidget {
  const _EntryRow({required this.entry, required this.withDate});
  final LogEntry entry;
  final bool withDate;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final col = _priorityColor(context, e.priority);
    final muted = context.scheme.onSurfaceVariant;
    final mono = context.text.bodySmall?.copyWith(
      fontFamily: monoFont,
      fontFamilyFallback: monoFamilies,
    );
    return Semantics(
      button: true,
      expanded: _open,
      label:
          '${_levelNames[e.priority]}, ${e.source}, '
          '${_stamp(e.time, date: true)}: ${e.message}',
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 4,
                  height: _open ? 40 : 18,
                  margin: const EdgeInsets.only(right: 10, top: 1),
                  decoration: BoxDecoration(
                    color: col,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(
                  width: widget.withDate ? 116 : 70,
                  child: Text(
                    _stamp(e.time, date: widget.withDate),
                    style: mono?.copyWith(color: muted, fontFeatures: tabular),
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: Text(
                    e.source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono?.copyWith(
                      color: context.accentText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: _open
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(e.message, style: mono),
                            const SizedBox(height: 4),
                            Text(
                              '${_levelNames[e.priority]}'
                              '${e.unit == null ? '' : ' · ${e.unit}'}'
                              '${e.pid == null ? '' : ' · pid ${e.pid}'}',
                              style: context.text.labelSmall?.copyWith(
                                color: muted,
                              ),
                            ),
                          ],
                        )
                      : Text(
                          e.message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mono,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
