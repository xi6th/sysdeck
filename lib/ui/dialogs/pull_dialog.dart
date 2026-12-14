import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/docker_exception.dart';
import '../../models/resources.dart';
import '../../state/resources_cubit.dart';
import '../theme.dart';
import 'image_field.dart';

/// Pulls an image, showing progress. Returns the reference that was pulled.
Future<String?> showPullDialog(
  BuildContext context,
  ResourcesCubit resources, {
  String initial = '',
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _PullDialog(resources: resources, initial: initial),
);

class _PullDialog extends StatefulWidget {
  const _PullDialog({required this.resources, required this.initial});
  final ResourcesCubit resources;
  final String initial;

  @override
  State<_PullDialog> createState() => _PullDialogState();
}

class _PullDialogState extends State<_PullDialog> {
  late final _ref = TextEditingController(text: widget.initial);
  StreamSubscription<PullUpdate>? _sub;
  PullUpdate? _last;
  bool _pulling = false;
  String? _error;
  String? _fieldError;

  @override
  void dispose() {
    _sub?.cancel();
    _ref.dispose();
    super.dispose();
  }

  void _pull() {
    final ref = _ref.text.trim();
    if (ref.isEmpty) {
      setState(() => _fieldError = 'Enter an image such as nginx:latest.');
      return;
    }
    setState(() {
      _pulling = true;
      _error = null;
      _fieldError = null;
      _last = null;
    });
    _sub = widget.resources
        .pullImage(ref)
        .listen(
          (u) => setState(() => _last = u),
          onError: (Object e) => setState(() {
            _pulling = false;
            _error = e is DockerException ? e.message : '$e';
          }),
          onDone: () {
            if (!mounted || _error != null) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Pulled $ref')));
            Navigator.pop(context, ref);
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 480),
      title: const Text('Pull image'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ImageField(
                controller: _ref,
                local: [for (final i in widget.resources.images) ...i.tags],
                search: widget.resources.searchHub,
                enabled: !_pulling,
                errorText: _fieldError,
                onSubmitted: _pull,
              ),
              if (_pulling) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _last?.status ?? 'Starting…',
                    style: context.text.bodySmall,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _last?.fraction),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: context.text.bodySmall?.copyWith(color: c.bad),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_pulling ? 'Cancel' : 'Close'),
        ),
        FilledButton(
          onPressed: _pulling ? null : _pull,
          child: const Text('Pull'),
        ),
      ],
    );
  }
}
