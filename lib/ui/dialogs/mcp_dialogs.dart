import 'package:flutter/material.dart';

/// One text box in [showFieldsDialog].
class DialogField {
  const DialogField(
    this.label, {
    this.hint,
    this.obscure = false,
    this.required = true,
    this.help,
  });
  final String label;
  final String? hint;

  /// Hides the text until the eye button is pressed (secret values).
  final bool obscure;
  final bool required;
  final String? help;
}

/// A small form. Returns the entered values in field order, or null when
/// cancelled.
Future<List<String>?> showFieldsDialog(
  BuildContext context, {
  required String title,
  required String action,
  required List<DialogField> fields,
  String? body,
}) => showDialog<List<String>>(
  context: context,
  builder: (_) =>
      _FieldsDialog(title: title, action: action, fields: fields, body: body),
);

class _FieldsDialog extends StatefulWidget {
  const _FieldsDialog({
    required this.title,
    required this.action,
    required this.fields,
    this.body,
  });
  final String title, action;
  final String? body;
  final List<DialogField> fields;

  @override
  State<_FieldsDialog> createState() => _FieldsDialogState();
}

class _FieldsDialogState extends State<_FieldsDialog> {
  late final _controllers = [
    for (final _ in widget.fields) TextEditingController(),
  ];
  late final _shown = List<bool>.filled(widget.fields.length, false);
  late final List<String?> _errors = List<String?>.filled(
    widget.fields.length,
    null,
  );

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    var ok = true;
    setState(() {
      for (var i = 0; i < widget.fields.length; i++) {
        final empty = _controllers[i].text.trim().isEmpty;
        _errors[i] = widget.fields[i].required && empty
            ? 'Enter ${widget.fields[i].label.toLowerCase()}.'
            : null;
        if (_errors[i] != null) ok = false;
      }
    });
    if (!ok) return;
    Navigator.pop(context, [
      for (var i = 0; i < _controllers.length; i++)
        // Secret values keep their exact text; names are trimmed.
        widget.fields[i].obscure
            ? _controllers[i].text
            : _controllers[i].text.trim(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[
              Text(widget.body!),
              const SizedBox(height: 12),
            ],
            for (var i = 0; i < widget.fields.length; i++) ...[
              TextField(
                controller: _controllers[i],
                autofocus: i == 0,
                obscureText: widget.fields[i].obscure && !_shown[i],
                enableSuggestions: !widget.fields[i].obscure,
                autocorrect: !widget.fields[i].obscure,
                textInputAction: i == widget.fields.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
                onSubmitted: (_) =>
                    i == widget.fields.length - 1 ? _submit() : null,
                decoration: InputDecoration(
                  labelText: widget.fields[i].label,
                  hintText: widget.fields[i].hint,
                  helperText: widget.fields[i].help,
                  errorText: _errors[i],
                  suffixIcon: widget.fields[i].obscure
                      ? IconButton(
                          tooltip: _shown[i] ? 'Hide value' : 'Show value',
                          icon: Icon(
                            _shown[i]
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                          onPressed: () =>
                              setState(() => _shown[i] = !_shown[i]),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ),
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

/// Pick one of [options]. Returns the chosen option's `value`, which may be
/// null (for a "default" choice); use [cancelled] to tell it from Cancel.
class ChoiceOption {
  const ChoiceOption(this.label, this.value, {this.subtitle});
  final String label;
  final String? value;
  final String? subtitle;
}

/// Wraps the picked value so a null choice differs from a cancelled dialog.
class Picked {
  const Picked(this.value);
  final String? value;
}

Future<Picked?> showChoiceDialog(
  BuildContext context, {
  required String title,
  required String action,
  required List<ChoiceOption> options,
  String? body,
}) => showDialog<Picked>(
  context: context,
  builder: (_) =>
      _ChoiceDialog(title: title, action: action, options: options, body: body),
);

class _ChoiceDialog extends StatefulWidget {
  const _ChoiceDialog({
    required this.title,
    required this.action,
    required this.options,
    this.body,
  });
  final String title, action;
  final String? body;
  final List<ChoiceOption> options;

  @override
  State<_ChoiceDialog> createState() => _ChoiceDialogState();
}

class _ChoiceDialogState extends State<_ChoiceDialog> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[
              Text(widget.body!),
              const SizedBox(height: 8),
            ],
            RadioGroup<int>(
              groupValue: _index,
              onChanged: (v) => setState(() => _index = v ?? 0),
              child: Column(
                children: [
                  for (var i = 0; i < widget.options.length; i++)
                    RadioListTile<int>(
                      value: i,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(widget.options[i].label),
                      subtitle: widget.options[i].subtitle == null
                          ? null
                          : Text(widget.options[i].subtitle!),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, Picked(widget.options[_index].value)),
          child: Text(widget.action),
        ),
      ],
    );
  }
}
