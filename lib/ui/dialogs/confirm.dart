import 'package:flutter/material.dart';

import '../../data/docker_exception.dart';
import '../theme.dart';

class ConfirmResult {
  const ConfirmResult(this.checked);
  final bool checked;
}

/// Confirmation for destructive changes. Returns null when cancelled.
/// [checkbox] adds an optional extra choice, reported in the result.
Future<ConfirmResult?> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool destructive = true,
  String? checkbox,
  bool checkboxInitial = false,
}) {
  return showDialog<ConfirmResult>(
    context: context,
    builder: (_) => _ConfirmDialog(
      title: title,
      body: body,
      action: action,
      destructive: destructive,
      checkbox: checkbox,
      checkboxInitial: checkboxInitial,
    ),
  );
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.action,
    required this.destructive,
    required this.checkbox,
    required this.checkboxInitial,
  });
  final String title, body, action;
  final bool destructive;
  final String? checkbox;
  final bool checkboxInitial;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  late bool _checked = widget.checkboxInitial;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.body),
          if (widget.checkbox != null) ...[
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _checked,
              onChanged: (v) => setState(() => _checked = v ?? false),
              title: Text(widget.checkbox!),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: widget.destructive
              ? FilledButton.styleFrom(
                  backgroundColor: context.status.bad,
                  foregroundColor: dark
                      ? const Color(0xFF1A0505)
                      : Colors.white,
                )
              : null,
          onPressed: () => Navigator.pop(context, ConfirmResult(_checked)),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Single text field dialog (rename, create volume/network). Returns the
/// trimmed text, or null when cancelled.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  String? hint,
  String? Function(String)? validate,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PromptDialog(
      title: title,
      label: label,
      action: action,
      initial: initial,
      hint: hint,
      validate: validate,
    ),
  );
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.action,
    required this.initial,
    required this.hint,
    required this.validate,
  });
  final String title, label, action, initial;
  final String? hint;
  final String? Function(String)? validate;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _c.text.trim();
    final err = v.isEmpty ? 'Enter a name.' : widget.validate?.call(v);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 420),
      title: Text(widget.title),
      content: TextField(
        controller: _c,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.action)),
      ],
    );
  }
}

/// Runs [task], reporting the outcome in a snackbar. Returns whether it
/// succeeded.
Future<bool> report(
  BuildContext context,
  Future<void> Function() task, {
  required String success,
  required String failure,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await task();
    messenger.showSnackBar(SnackBar(content: Text(success)));
    return true;
  } on DockerException catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$failure: ${e.message}${e.hint != null ? ' ${e.hint}' : ''}',
        ),
        duration: const Duration(seconds: 6),
      ),
    );
    return false;
  }
}
