import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/docker_exception.dart';
import '../../models/resources.dart';
import '../theme.dart';
import '../widgets/panel.dart';

/// Image reference input: suggests images already on the host, and can
/// search Docker Hub through the daemon.
class ImageField extends StatefulWidget {
  const ImageField({
    super.key,
    required this.controller,
    required this.local,
    required this.search,
    this.enabled = true,
    this.onSubmitted,
    this.errorText,
  });

  final TextEditingController controller;

  /// Tags already present on the host.
  final List<String> local;
  final Future<List<HubResult>> Function(String term) search;
  final bool enabled;
  final VoidCallback? onSubmitted;
  final String? errorText;

  @override
  State<ImageField> createState() => _ImageFieldState();
}

class _ImageFieldState extends State<ImageField> {
  final _focus = FocusNode();
  List<HubResult>? _results;
  bool _searching = false;
  String? _searchError;
  String? _searchedTerm;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
  }

  // Typing again makes the search results stale.
  void _onText() {
    if (_results != null && widget.controller.text.trim() != _searchedTerm) {
      setState(() => _results = null);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final term = widget.controller.text.trim();
    if (term.isEmpty) {
      setState(() => _searchError = 'Type a name to search for.');
      return;
    }
    _focus.unfocus(); // closes the suggestion list so results are visible
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final r = await widget.search(term);
      if (!mounted) return;
      setState(() {
        _results = r;
        _searchedTerm = term;
      });
    } on DockerException catch (e) {
      if (!mounted) return;
      setState(() => _searchError = e.message);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RawAutocomplete<String>(
          textEditingController: widget.controller,
          focusNode: _focus,
          optionsBuilder: (v) {
            final q = v.text.trim().toLowerCase();
            // Hub results are showing; don't cover them with suggestions.
            if (q.isEmpty || _results != null) {
              return const Iterable<String>.empty();
            }
            return widget.local.where((t) => t.toLowerCase().contains(q));
          },
          fieldViewBuilder: (context, c, f, onSubmit) => TextField(
            controller: c,
            focusNode: f,
            enabled: widget.enabled,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: 'Image',
              hintText: 'nginx:latest',
              errorText: widget.errorText,
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Search Docker Hub',
                      onPressed: widget.enabled ? _search : null,
                      icon: const Icon(Icons.search),
                    ),
            ),
            onSubmitted: (_) => widget.onSubmitted?.call(),
          ),
          optionsViewBuilder: (context, onSelected, options) => Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(controlRadius),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 200,
                  maxWidth: 420,
                ),
                child: ListView(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  children: [
                    for (final o in options)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.inventory_2_outlined,
                          size: 18,
                        ),
                        title: Text(o),
                        subtitle: const Text('On this host'),
                        onTap: () => onSelected(o),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_searchError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _searchError!,
              style: context.text.bodySmall?.copyWith(
                color: context.status.bad,
              ),
            ),
          ),
        if (_results != null) ...[
          const SizedBox(height: 8),
          if (_results!.isEmpty)
            Text(
              'Nothing found on Docker Hub for that name.',
              style: context.text.bodySmall?.copyWith(color: muted),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: context.status.hairline),
                  borderRadius: BorderRadius.circular(controlRadius),
                ),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final r in _results!.take(8))
                      ListTile(
                        dense: true,
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                r.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (r.official) ...[
                              const SizedBox(width: 8),
                              PillBadge('Official', color: context.status.ok),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          r.description.isEmpty
                              ? '${r.stars} stars'
                              : '${r.stars} stars · ${r.description}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () {
                          widget.controller.text = r.name;
                          setState(() => _results = null);
                        },
                      ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
