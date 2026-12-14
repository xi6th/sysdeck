import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/docker_exception.dart';
import '../theme.dart';

/// Shows a command's output as it streams in. Used for compose up/down and
/// image builds. Closing while it runs cancels it.
Future<void> showOutputDialog(
  BuildContext context, {
  required String title,
  required Stream<String> output,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OutputDialog(title: title, output: output),
  );
}

class _OutputDialog extends StatefulWidget {
  const _OutputDialog({required this.title, required this.output});
  final String title;
  final Stream<String> output;

  @override
  State<_OutputDialog> createState() => _OutputDialogState();
}

enum _Phase { running, done, failed }

class _OutputDialogState extends State<_OutputDialog> {
  final _lines = <String>[];
  final _scroll = ScrollController();
  StreamSubscription<String>? _sub;
  _Phase _phase = _Phase.running;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = widget.output.listen(
      (l) => setState(() {
        _lines.add(l);
        if (_lines.length > 1500) _lines.removeAt(0);
      }),
      onError: (Object e) => setState(() {
        _phase = _Phase.failed;
        _error = e is DockerException ? e.message : '$e';
      }),
      onDone: () => setState(() {
        if (_phase == _Phase.running) _phase = _Phase.done;
      }),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final scheme = context.scheme;
    final mono = TextStyle(
      fontFamily: monoFont,
      fontFamilyFallback: monoFamilies,
      fontSize: 12,
      height: 1.4,
      color: scheme.onSurface,
    );
    final (icon, color, label) = switch (_phase) {
      _Phase.running => (Icons.sync, c.warn, 'Running…'),
      _Phase.done => (Icons.check_circle_outline, c.ok, 'Finished'),
      _Phase.failed => (Icons.error_outline, c.bad, 'Failed'),
    };
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 640),
      title: Text(widget.title),
      content: SizedBox(
        width: 600,
        height: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 8),
                  Text(label, style: context.text.labelLarge),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.surfaceRaised,
                  border: Border.all(color: c.hairline),
                  borderRadius: BorderRadius.circular(controlRadius),
                ),
                child: _lines.isEmpty
                    ? Text(
                        _phase == _Phase.running
                            ? 'Waiting for output…'
                            : 'No output.',
                        style: mono.copyWith(color: scheme.onSurfaceVariant),
                      )
                    : SelectionArea(
                        child: ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          itemCount: _lines.length,
                          itemBuilder: (_, i) =>
                              Text(_lines[_lines.length - 1 - i], style: mono),
                        ),
                      ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: context.text.bodySmall?.copyWith(color: c.bad),
              ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_phase == _Phase.running ? 'Cancel' : 'Close'),
        ),
      ],
    );
  }
}
