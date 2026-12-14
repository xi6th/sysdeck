import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../data/docker_exception.dart';
import '../../models/resources.dart';
import '../../state/monitor_cubit.dart';
import '../../state/resources_cubit.dart';
import '../theme.dart';
import 'image_field.dart';

/// Create and start a container. Pulls the image first when the host does
/// not have it. Returns the new container's id.
Future<String?> showRunDialog(
  BuildContext context, {
  required MonitorCubit monitor,
  required ResourcesCubit resources,
  String image = '',
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _RunDialog(monitor: monitor, resources: resources, image: image),
);

/// Result of reading the multi-line fields. Public for tests.
class RunForm {
  RunForm({
    required this.image,
    this.name = '',
    this.ports = '',
    this.env = '',
    this.volumes = '',
    this.command = '',
    this.restart = 'no',
  });
  final String image, name, ports, env, volumes, command, restart;

  /// Either a spec, or a map of field → problem.
  (RunSpec?, Map<String, String>) build() {
    final errors = <String, String>{};
    final img = image.trim();
    if (img.isEmpty) errors['image'] = 'Enter an image such as nginx:latest.';
    if (RegExp(r'\s').hasMatch(img)) {
      errors['image'] = 'Image names cannot contain spaces.';
    }
    final n = name.trim();
    if (n.isNotEmpty && !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(n)) {
      errors['name'] = 'Use letters, digits, "_", "." or "-".';
    }
    Iterable<String> lines(String s) =>
        s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);

    final ps = <PortBinding>[];
    for (final l in lines(ports)) {
      final p = PortBinding.parse(l);
      if (p == null) {
        errors['ports'] = '"$l" is not a port. Use 8080:80 or 80/udp.';
        break;
      }
      ps.add(p);
    }
    final es = <String>[];
    for (final l in lines(env)) {
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]*=').hasMatch(l)) {
        errors['env'] = '"$l" is not KEY=value.';
        break;
      }
      es.add(l);
    }
    final vs = <VolumeBind>[];
    for (final l in lines(volumes)) {
      final v = VolumeBind.parse(l);
      if (v == null) {
        errors['volumes'] = '"$l" is not source:/path or source:/path:ro.';
        break;
      }
      vs.add(v);
    }
    if (errors.isNotEmpty) return (null, errors);
    return (
      RunSpec(
        image: img,
        name: n.isEmpty ? null : n,
        ports: ps,
        env: es,
        binds: vs,
        restartPolicy: restart,
        command: command.trim().isEmpty ? null : command.trim(),
      ),
      errors,
    );
  }
}

class _RunDialog extends StatefulWidget {
  const _RunDialog({
    required this.monitor,
    required this.resources,
    required this.image,
  });
  final MonitorCubit monitor;
  final ResourcesCubit resources;
  final String image;

  @override
  State<_RunDialog> createState() => _RunDialogState();
}

class _RunDialogState extends State<_RunDialog> {
  late final _image = TextEditingController(text: widget.image);
  final _name = TextEditingController();
  final _ports = TextEditingController();
  final _env = TextEditingController();
  final _volumes = TextEditingController();
  final _command = TextEditingController();
  String _restart = 'no';
  Map<String, String> _errors = {};
  bool _running = false;
  PullUpdate? _pull;
  String? _failure;

  @override
  void initState() {
    super.initState();
    // Image list feeds the suggestions; it may not have been opened yet.
    widget.resources.refreshImages();
  }

  @override
  void dispose() {
    for (final c in [_image, _name, _ports, _env, _volumes, _command]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run() async {
    final (spec, errors) = RunForm(
      image: _image.text,
      name: _name.text,
      ports: _ports.text,
      env: _env.text,
      volumes: _volumes.text,
      command: _command.text,
      restart: _restart,
    ).build();
    setState(() {
      _errors = errors;
      _failure = null;
    });
    if (spec == null) return;
    setState(() {
      _running = true;
      _pull = null;
    });
    try {
      final id = await widget.monitor.runContainer(
        spec,
        onPull: (u) {
          if (mounted) setState(() => _pull = u);
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Started ${spec.name ?? spec.image}')),
      );
      Navigator.pop(context, id);
    } on DockerException catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _pull = null;
        _failure = '${e.message}${e.hint != null ? ' ${e.hint}' : ''}';
      });
    }
  }

  Widget _multi(
    TextEditingController c,
    String key,
    String label,
    String hint,
  ) => TextField(
    controller: c,
    enabled: !_running,
    minLines: 2,
    maxLines: 4,
    keyboardType: TextInputType.multiline,
    style: TextStyle(
      fontFamily: monoFont,
      fontFamilyFallback: monoFamilies,
      fontSize: 13,
    ),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: 'One per line.',
      errorText: _errors[key],
      alignLabelWithHint: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 560),
      title: const Text('Run container'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlocsBuilder(
                blocs: [widget.resources],
                builder: (context) => ImageField(
                  controller: _image,
                  local: [for (final i in widget.resources.images) ...i.tags],
                  search: widget.resources.searchHub,
                  enabled: !_running,
                  errorText: _errors['image'],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                enabled: !_running,
                decoration: InputDecoration(
                  labelText: 'Name (optional)',
                  hintText: 'web',
                  errorText: _errors['name'],
                ),
              ),
              const SizedBox(height: 16),
              _multi(_ports, 'ports', 'Ports', '8080:80\n5432:5432/tcp'),
              const SizedBox(height: 16),
              _multi(_env, 'env', 'Environment', 'MODE=production'),
              const SizedBox(height: 16),
              _multi(
                _volumes,
                'volumes',
                'Volumes',
                'pgdata:/var/lib/data\n/srv/site:/usr/share/nginx/html:ro',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _command,
                enabled: !_running,
                decoration: const InputDecoration(
                  labelText: 'Command (optional)',
                  hintText: 'sleep 3600',
                  helperText: 'Replaces the image\'s default command.',
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _restart,
                decoration: const InputDecoration(labelText: 'Restart policy'),
                items: const [
                  DropdownMenuItem(value: 'no', child: Text('Never')),
                  DropdownMenuItem(value: 'always', child: Text('Always')),
                  DropdownMenuItem(
                    value: 'unless-stopped',
                    child: Text('Unless stopped'),
                  ),
                  DropdownMenuItem(
                    value: 'on-failure',
                    child: Text('On failure'),
                  ),
                ],
                onChanged: _running
                    ? null
                    : (v) => setState(() => _restart = v ?? 'no'),
              ),
              if (_running) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _pull == null
                        ? 'Creating container…'
                        : 'Pulling image: ${_pull!.status}',
                    style: context.text.bodySmall,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _pull?.fraction),
              ],
              if (_failure != null) ...[
                const SizedBox(height: 12),
                Text(
                  _failure!,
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
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _running ? null : _run,
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('Run'),
        ),
      ],
    );
  }
}
