import 'package:flutter/material.dart';

import '../../state/resources_cubit.dart';
import 'output_dialog.dart';

/// Build an image from a folder on this machine. Streams `docker build`.
Future<void> showBuildDialog(
  BuildContext context,
  ResourcesCubit resources,
) async {
  final spec = await showDialog<(String, String)>(
    context: context,
    builder: (_) => const _BuildDialog(),
  );
  if (spec == null || !context.mounted) return;
  await showOutputDialog(
    context,
    title: 'Building ${spec.$2}',
    output: resources.buildImage(spec.$1, spec.$2),
  );
}

class _BuildDialog extends StatefulWidget {
  const _BuildDialog();

  @override
  State<_BuildDialog> createState() => _BuildDialogState();
}

class _BuildDialogState extends State<_BuildDialog> {
  final _dir = TextEditingController();
  final _tag = TextEditingController();
  String? _dirError, _tagError;

  @override
  void dispose() {
    _dir.dispose();
    _tag.dispose();
    super.dispose();
  }

  void _submit() {
    final dir = _dir.text.trim();
    final tag = _tag.text.trim();
    setState(() {
      _dirError = dir.isEmpty
          ? 'Enter the folder that holds the Dockerfile.'
          : null;
      _tagError = tag.isEmpty
          ? 'Give the image a name, such as myapp:latest.'
          : RegExp(r'\s').hasMatch(tag)
          ? 'Names cannot contain spaces.'
          : null;
    });
    if (_dirError == null && _tagError == null) {
      Navigator.pop(context, (dir, tag));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 480),
      title: const Text('Build image'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _dir,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Build folder',
                hintText: '/home/me/project',
                helperText: 'Must contain a Dockerfile.',
                errorText: _dirError,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _tag,
              decoration: InputDecoration(
                labelText: 'Image name',
                hintText: 'myapp:latest',
                errorText: _tagError,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Build')),
      ],
    );
  }
}
