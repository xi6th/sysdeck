import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/hub_detail.dart';
import '../../models/resources.dart';
import '../../state/hub_cubit.dart';
import '../../state/hub_detail_cubit.dart';
import '../../state/monitor_cubit.dart';
import '../../state/resources_cubit.dart';
import '../dialogs/pull_dialog.dart';
import '../format.dart';
import '../open_url.dart';
import '../theme.dart';
import '../widgets/markdown_lite.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';

/// One Docker Hub repository inside the app: overview, tags, and a Pull
/// button, loaded from Hub's public API.
class HubDetailPage extends StatefulWidget {
  const HubDetailPage({
    super.key,
    required this.hub,
    required this.repo,
    required this.monitor,
    required this.resources,
    required this.onBack,
  });
  final HubCubit hub;
  final HubRepo repo;
  final MonitorCubit monitor;
  final ResourcesCubit resources;
  final VoidCallback onBack;

  @override
  State<HubDetailPage> createState() => _HubDetailPageState();
}

enum _Tab { overview, tags }

class _HubDetailPageState extends State<HubDetailPage> {
  late final HubDetailCubit _c = HubDetailCubit(widget.hub.client, widget.repo);
  _Tab _tab = _Tab.overview;

  @override
  void dispose() {
    _c.close();
    super.dispose();
  }

  HubRepo get _repo => widget.repo;

  String get _url => _repo.official
      ? '${hubHome}_/${_repo.name}'
      : '${hubHome}r/${_repo.namespace}/${_repo.name}';

  void _pull(String tag) => showPullDialog(
    context,
    widget.resources,
    initial: '${_repo.reference}:$tag',
  );

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [_c, widget.monitor],
      builder: (context) {
        final d = _c.detail?.repo ?? _repo;
        final phone = MediaQuery.sizeOf(context).width < 600;
        final pad = phone ? 12.0 : 20.0;
        return ListView(
          padding: EdgeInsets.fromLTRB(pad, 16, pad, 32),
          children: [
            _Header(
              repo: d,
              categories: _c.detail?.categories ?? const [],
              canPull: widget.monitor.hasData,
              phone: phone,
              onBack: widget.onBack,
              onPull: () => _pull('latest'),
              onOpen: () => openInBrowser(context, _url),
            ),
            const SizedBox(height: 12),
            _Stats(repo: d, registered: _c.detail?.registered),
            const SizedBox(height: 16),
            _Tabs(
              value: _tab,
              tagCount: _c.tagsLoaded ? _c.tagTotal : null,
              onChanged: (t) => setState(() => _tab = t),
            ),
            const SizedBox(height: 12),
            if (_tab == _Tab.overview) _overview(context) else _tags(context),
          ],
        );
      },
    );
  }

  Widget _overview(BuildContext context) {
    if (_c.detailError != null && _c.detail == null) {
      return SizedBox(
        height: 260,
        child: MessagePanel(
          icon: Icons.link_off,
          tone: context.status.bad,
          title: 'Could not load this repository',
          body: _c.detailError!.message,
          hint: _c.detailError!.hint,
          actions: [
            FilledButton(onPressed: _c.load, child: const Text('Try again')),
          ],
        ),
      );
    }
    final d = _c.detail;
    if (d == null) {
      return const SkeletonScope(
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Skeleton(width: 160, height: 16),
              SizedBox(height: 14),
              Skeleton(height: 11),
              SizedBox(height: 8),
              Skeleton(height: 11),
              SizedBox(height: 8),
              Skeleton(width: 220, height: 11),
            ],
          ),
        ),
      );
    }
    if (d.overview.trim().isEmpty) {
      return Panel(
        child: Text(
          d.repo.description.isEmpty
              ? 'The publisher has not written an overview for this repository.'
              : d.repo.description,
          style: context.text.bodyMedium?.copyWith(
            color: context.scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Panel(child: MarkdownLite(d.overview));
  }

  Widget _tags(BuildContext context) {
    if (!_c.tagsLoaded) {
      return const SkeletonScope(
        child: Panel(
          padding: EdgeInsets.all(16),
          child: Column(
            children: [
              Skeleton(height: 14),
              SizedBox(height: 14),
              Skeleton(height: 14),
              SizedBox(height: 14),
              Skeleton(height: 14),
            ],
          ),
        ),
      );
    }
    if (_c.tagsError != null && _c.tags.isEmpty) {
      return SizedBox(
        height: 240,
        child: MessagePanel(
          icon: Icons.link_off,
          tone: context.status.bad,
          title: 'Could not load tags',
          body: _c.tagsError!.message,
          hint: _c.tagsError!.hint,
          actions: [
            FilledButton(
              onPressed: () => _c.loadTags(_c.tagPage),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    if (_c.tags.isEmpty) {
      return const SizedBox(
        height: 200,
        child: MessagePanel(
          icon: Icons.sell_outlined,
          title: 'No tags',
          body: 'Nothing has been pushed to this repository yet.',
        ),
      );
    }
    final c = context.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _c.tags.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.hairline),
                _TagRow(
                  tag: _c.tags[i],
                  canPull: widget.monitor.hasData,
                  onPull: () => _pull(_c.tags[i].name),
                ),
              ],
            ],
          ),
        ),
        if (_c.tagPages > 1)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_c.tagsLoading)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                IconButton(
                  tooltip: 'Previous page of tags',
                  onPressed: _c.tagPage > 1 && !_c.tagsLoading
                      ? () => _c.loadTags(_c.tagPage - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  'Page ${_c.tagPage} of ${_c.tagPages}',
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                    fontFeatures: tabular,
                  ),
                ),
                IconButton(
                  tooltip: 'Next page of tags',
                  onPressed: _c.tagPage < _c.tagPages && !_c.tagsLoading
                      ? () => _c.loadTags(_c.tagPage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.repo,
    required this.categories,
    required this.canPull,
    required this.phone,
    required this.onBack,
    required this.onPull,
    required this.onOpen,
  });
  final HubRepo repo;
  final List<String> categories;
  final bool canPull;
  final bool phone;
  final VoidCallback onBack;
  final VoidCallback onPull;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: Text(
                  repo.official ? repo.name : '${repo.namespace}/${repo.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.headlineSmall?.copyWith(
                    fontSize: phone ? 22 : 26,
                  ),
                ),
              ),
            ),
            if (repo.official) ...[
              const SizedBox(width: 10),
              PillBadge('Official', color: c.ok),
            ],
          ],
        ),
        if (repo.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            repo.description,
            style: context.text.bodyMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (categories.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final x in categories) PillBadge(x)],
          ),
        ],
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: canPull ? onPull : null,
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Pull latest'),
        ),
        OutlinedButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.open_in_new, size: 18),
          label: const Text('Open on Docker Hub'),
        ),
      ],
    );
    return Container(
      padding: EdgeInsets.all(phone ? 16 : 24),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back to Docker Hub',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Text(
                'DOCKER HUB',
                style: context.text.labelSmall?.copyWith(
                  color: context.scheme.brightness == Brightness.dark
                      ? const Color(0xFF5CD0E8)
                      : const Color(0xFF06667E),
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (phone) ...[
            heading,
            const SizedBox(height: 16),
            actions,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: 24),
                actions,
              ],
            ),
        ],
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.repo, required this.registered});
  final HubRepo repo;
  final DateTime? registered;

  @override
  Widget build(BuildContext context) {
    Widget tile(String label, String value) => Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: context.text.titleLarge?.copyWith(fontFeatures: tabular),
          ),
        ],
      ),
    );
    final tiles = [
      tile('Pulls', formatCount(repo.pulls)),
      tile('Stars', formatCount(repo.stars)),
      tile('Updated', repo.updated == null ? '—' : formatAge(repo.updated!)),
      tile('Created', registered == null ? '—' : formatAge(registered!)),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth < 560 ? 2 : 4;
        final w = (box.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [for (final t in tiles) SizedBox(width: w, child: t)],
        );
      },
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({
    required this.value,
    required this.tagCount,
    required this.onChanged,
  });
  final _Tab value;
  final int? tagCount;
  final ValueChanged<_Tab> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget tab(_Tab t, String label) {
      final on = value == t;
      return Semantics(
        button: true,
        selected: on,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: on
              ? context.scheme.primary.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(controlRadius),
          child: InkWell(
            borderRadius: BorderRadius.circular(controlRadius),
            onTap: () => onChanged(t),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(
                label,
                style: context.text.bodyMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  color: on
                      ? context.scheme.primary
                      : context.scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        tab(_Tab.overview, 'Overview'),
        const SizedBox(width: 4),
        tab(_Tab.tags, tagCount == null ? 'Tags' : 'Tags · $tagCount'),
      ],
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.tag,
    required this.canPull,
    required this.onPull,
  });
  final HubTag tag;
  final bool canPull;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 640;
        final meta = [
          if (tag.platforms.isNotEmpty) tag.platforms.join(', '),
          if (tag.sizeBytes > 0) formatBytes(tag.sizeBytes),
          if (tag.updated != null) formatAge(tag.updated!),
        ];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tag.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFamily: monoFont,
                        fontFamilyFallback: monoFamilies,
                      ),
                    ),
                    if (!wide && meta.isNotEmpty)
                      Text(
                        meta.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall?.copyWith(color: muted),
                      ),
                  ],
                ),
              ),
              if (wide) ...[
                Expanded(
                  flex: 3,
                  child: Text(
                    tag.platforms.isEmpty ? '—' : tag.platforms.join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall?.copyWith(color: muted),
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Text(
                    tag.sizeBytes > 0 ? formatBytes(tag.sizeBytes) : '—',
                    style: context.text.bodySmall?.copyWith(
                      color: muted,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Text(
                    tag.updated == null ? '—' : formatAge(tag.updated!),
                    style: context.text.bodySmall?.copyWith(color: muted),
                  ),
                ),
              ],
              IconButton(
                tooltip: 'Pull ${tag.name}',
                onPressed: canPull ? onPull : null,
                icon: const Icon(Icons.download_outlined),
              ),
            ],
          ),
        );
      },
    );
  }
}
