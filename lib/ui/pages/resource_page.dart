import 'dart:async';
import '../widgets/blocs_builder.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/docker_exception.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/page_header.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';

/// One row in an images/volumes/networks list.
class ResourceRowData {
  const ResourceRowData({
    required this.id,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badges = const [],
    this.meta = const [],
    this.menu,
    this.busy = false,
    this.onTap,
    this.below,
    this.tones = const {},
    this.leadingColor,
    this.indent = 0,
  });

  final String id;
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> badges;

  /// Short label/value pairs, shown as columns when there is room.
  final List<(String, String)> meta;
  final Widget? menu;
  final bool busy;

  /// Makes the whole row clickable.
  final VoidCallback? onTap;

  /// Shown under the text, e.g. a usage bar.
  final Widget? below;

  /// Colours for [meta] values by label, e.g. red for a hot CPU.
  final Map<String, Color> tones;

  /// Tints the row icon, e.g. with a status colour.
  final Color? leadingColor;

  /// Extra left padding, for rows nested under another.
  final double indent;
}

/// Shared shell for the Images, Volumes and Networks pages: a search box,
/// page actions, a polled list, and the loading/empty/error states.
class ResourcePage extends StatefulWidget {
  const ResourcePage({
    super.key,
    required this.noun,
    required this.blocs,
    required this.refresh,
    required this.loaded,
    required this.error,
    required this.total,
    required this.rows,
    required this.actions,
    required this.empty,
    this.filters = const [],
    this.title,
    this.eyebrow = 'DOCKER',
    this.header,
    this.searchController,
    this.footer,
    this.searchHint,
    this.onQuery,
    this.poll = const Duration(seconds: 5),
  });

  /// Plural noun for labels: "images".
  final String noun;
  final List<StateStreamable<Object?>> blocs;
  final Future<void> Function() refresh;
  final bool Function() loaded;
  final DockerException? Function() error;

  /// Count before searching, to tell "nothing exists" from "nothing matches".
  final int Function() total;
  final List<ResourceRowData> Function(String query) rows;
  final List<Widget> actions;
  final Widget empty;
  final List<Widget> filters;

  /// Page heading; the capitalised [noun] when left out.
  final String? title;

  /// Small label above the title.
  final String eyebrow;

  /// Shown between the toolbar and the list, e.g. topic chips.
  final Widget? header;

  /// Lets the page clear the search box itself.
  final TextEditingController? searchController;

  /// Shown under the list, e.g. page controls.
  final Widget? footer;

  /// Placeholder text for the search box.
  final String? searchHint;

  /// Called as the search text changes, for pages that search remotely.
  final ValueChanged<String>? onQuery;
  final Duration poll;

  @override
  State<ResourcePage> createState() => _ResourcePageState();
}

class _ResourcePageState extends State<ResourcePage> {
  late final TextEditingController _search =
      widget.searchController ?? TextEditingController();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => widget.onQuery?.call(_search.text));
    widget.refresh();
    _timer = Timer.periodic(widget.poll, (_) => widget.refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (widget.searchController == null) _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: widget.blocs,
      listenables: [_search],
      builder: (context) {
        final err = widget.error();
        final loaded = widget.loaded();
        if (!loaded) {
          return const ListSkeleton();
        }
        // While a search is typed the box stays, so it can be cleared.
        if (err != null && widget.total() == 0 && _search.text.isEmpty) {
          return MessagePanel(
            icon: Icons.link_off,
            tone: context.status.bad,
            title: 'Could not load ${widget.noun}',
            body: err.message,
            hint: err.hint,
            actions: [
              FilledButton(
                onPressed: widget.refresh,
                child: const Text('Try again'),
              ),
            ],
          );
        }
        final q = _search.text.trim().toLowerCase();
        final rows = widget.rows(q);
        return LayoutBuilder(
          builder: (context, box) {
            final phone = box.maxWidth < 600;
            final pad = phone ? 12.0 : 20.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
              children: [
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Could not refresh: ${err.message}',
                      style: context.text.bodySmall?.copyWith(
                        color: context.status.bad,
                      ),
                    ),
                  ),
                PageHeader(
                  title:
                      widget.title ??
                      '${widget.noun[0].toUpperCase()}${widget.noun.substring(1)}',
                  eyebrow: widget.eyebrow,
                  actions: widget.actions,
                  phone: phone,
                ),
                const SizedBox(height: 12),
                _Toolbar(
                  search: _search,
                  hint: widget.searchHint ?? 'Search ${widget.noun}',
                  filters: widget.filters,
                  phone: phone,
                ),
                if (widget.header != null) ...[
                  const SizedBox(height: 12),
                  widget.header!,
                ],
                const SizedBox(height: 16),
                if (widget.total() == 0)
                  SizedBox(height: 360, child: widget.empty)
                else if (rows.isEmpty)
                  SizedBox(
                    height: 280,
                    child: MessagePanel(
                      icon: Icons.search_off,
                      title: 'No matching ${widget.noun}',
                      body: 'Nothing matches the current search or filter.',
                      actions: [
                        OutlinedButton(
                          onPressed: _search.clear,
                          child: const Text('Clear search'),
                        ),
                      ],
                    ),
                  )
                else
                  Panel(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < rows.length; i++) ...[
                          if (i > 0)
                            Divider(height: 1, color: context.status.hairline),
                          Reveal(
                            index: i,
                            child: _Row(
                              data: rows[i],
                              wide: box.maxWidth >= 720,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (widget.footer != null && rows.isNotEmpty) widget.footer!,
              ],
            );
          },
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.search,
    required this.hint,
    required this.filters,
    required this.phone,
  });
  final TextEditingController search;
  final String hint;
  final List<Widget> filters;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: search,
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: search.clear,
                icon: const Icon(Icons.close, size: 18),
              ),
      ),
    );
    // The card a list's search and filters sit in.
    return Container(
      padding: EdgeInsets.all(phone ? 12 : 16),
      decoration: cardDecoration(context),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field,
                if (filters.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: filters),
                ],
              ],
            )
          : Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 360,
                    minWidth: 200,
                  ),
                  child: field,
                ),
                ...filters,
              ],
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.data, required this.wide});
  final ResourceRowData data;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    final d = data;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          d.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontFamily: monoFont,
            fontFamilyFallback: monoFamilies,
          ),
        ),
        if (d.subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              d.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(color: muted),
            ),
          ),
        if (d.below != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: d.below),
        if (d.badges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: d.badges),
          ),
        if (!wide && d.meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              d.meta.map((m) => '${m.$1} ${m.$2}').join('  ·  '),
              style: context.text.bodySmall?.copyWith(
                color: muted,
                fontFeatures: tabular,
              ),
            ),
          ),
      ],
    );
    final row = Padding(
      padding: EdgeInsets.fromLTRB(16 + d.indent, 10, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(d.icon, size: 22, color: d.leadingColor ?? muted),
          const SizedBox(width: 14),
          Expanded(child: content),
          if (wide) const SizedBox(width: 16),
          if (wide)
            for (final (label, value) in d.meta)
              SizedBox(
                width: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: context.text.labelSmall?.copyWith(color: muted),
                    ),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(
                        fontFeatures: tabular,
                        color: d.tones[label],
                        fontWeight: d.tones[label] == null
                            ? null
                            : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          SizedBox(
            width: 48,
            child: d.busy
                ? const Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : d.menu,
          ),
        ],
      ),
    );
    return d.onTap == null ? row : InkWell(onTap: d.onTap, child: row);
  }
}
