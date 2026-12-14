import 'package:flutter/material.dart';

import '../data/docker_exception.dart';
import '../models/docker_models.dart';
import '../models/endpoint.dart';
import 'theme.dart';
import 'widgets/callout.dart';

typedef EndpointTester = Future<HostInfo> Function(DockerEndpoint endpoint);

/// Choose which Docker daemon to watch, and check it answers before saving.
class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({
    super.key,
    required this.current,
    required this.test,
  });

  final DockerEndpoint? current;
  final EndpointTester test;

  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

enum _TestState { idle, running, ok, failed }

class _ConnectionDialogState extends State<ConnectionDialog> {
  final _form = GlobalKey<FormState>();
  late EndpointKind _kind;
  late final TextEditingController _socket;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late bool _tls;

  _TestState _testState = _TestState.idle;
  String? _testMessage;
  String? _testHint;

  @override
  void initState() {
    super.initState();
    final e = widget.current;
    _kind =
        e?.kind ??
        (DockerEndpoint.socketSupported
            ? EndpointKind.socket
            : EndpointKind.tcp);
    if (_kind == EndpointKind.socket && !DockerEndpoint.socketSupported) {
      _kind = EndpointKind.tcp;
    }
    _socket = TextEditingController(
      text: e?.kind == EndpointKind.socket
          ? e!.socketPath
          : DockerEndpoint.defaultSocketPath,
    );
    _host = TextEditingController(
      text: e?.kind == EndpointKind.tcp ? e!.host : '',
    );
    _port = TextEditingController(
      text: e?.kind == EndpointKind.tcp ? '${e!.port}' : '2375',
    );
    _tls = e?.tls ?? false;
  }

  @override
  void dispose() {
    _socket.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  DockerEndpoint _build() => _kind == EndpointKind.socket
      ? DockerEndpoint.socket(_socket.text.trim())
      : DockerEndpoint.tcp(
          host: _host.text.trim(),
          port: int.parse(_port.text.trim()),
          tls: _tls,
        );

  Future<void> _runTest() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _testState = _TestState.running;
      _testMessage = null;
      _testHint = null;
    });
    try {
      final info = await widget.test(_build());
      if (!mounted) return;
      setState(() {
        _testState = _TestState.ok;
        _testMessage =
            'Connected to ${info.name} · Docker ${info.serverVersion}';
      });
    } on DockerException catch (e) {
      if (!mounted) return;
      setState(() {
        _testState = _TestState.failed;
        _testMessage = e.message;
        _testHint = e.hint;
      });
    }
  }

  void _save() {
    if (_form.currentState!.validate()) Navigator.pop(context, _build());
  }

  void _invalidateTest() {
    if (_testState != _TestState.idle) {
      setState(() => _testState = _TestState.idle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: c.hairline),
      ),
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Docker host',
                  style: context.text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Where the Docker Engine API is reachable. Sysdeck will list '
                  'and manage the containers, images and volumes on this host.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                if (DockerEndpoint.socketSupported) ...[
                  SegmentedButton<EndpointKind>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: EndpointKind.socket,
                        label: Text('This machine'),
                        icon: Icon(Icons.computer, size: 18),
                      ),
                      ButtonSegment(
                        value: EndpointKind.tcp,
                        label: Text('Remote host'),
                        icon: Icon(Icons.lan_outlined, size: 18),
                      ),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => setState(() {
                      _kind = s.first;
                      _testState = _TestState.idle;
                    }),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_kind == EndpointKind.socket)
                  TextFormField(
                    controller: _socket,
                    onChanged: (_) => _invalidateTest(),
                    decoration: const InputDecoration(
                      labelText: 'Socket path',
                      helperText: 'Usually /var/run/docker.sock',
                    ),
                    style: const TextStyle(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Enter the socket path'
                        : null,
                  )
                else ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _host,
                          onChanged: (_) => _invalidateTest(),
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'Host',
                            hintText: 'docker.internal or 192.168.1.20',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter a host name or IP'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 96,
                        child: TextFormField(
                          controller: _port,
                          onChanged: (_) => _invalidateTest(),
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port'),
                          validator: (v) {
                            final n = int.tryParse(v?.trim() ?? '');
                            return (n == null || n < 1 || n > 65535)
                                ? '1–65535'
                                : null;
                          },
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Use HTTPS'),
                    subtitle: const Text('Server certificate is verified'),
                    value: _tls,
                    onChanged: (v) => setState(() {
                      _tls = v;
                      _testState = _TestState.idle;
                      if (v && _port.text == '2375') _port.text = '2376';
                      if (!v && _port.text == '2376') _port.text = '2375';
                    }),
                  ),
                  Callout(
                    color: c.warn,
                    icon: Icons.warning_amber,
                    radius: 6,
                    text:
                        'Docker\'s plain TCP port has no authentication. '
                        'Prefer an SSH tunnel or VPN, and never expose it '
                        'to the internet.',
                  ),
                ],
                const SizedBox(height: 16),
                _TestResult(
                  state: _testState,
                  message: _testMessage,
                  hint: _testHint,
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _testState == _TestState.running ? null : _runTest,
                  child: const Text('Test connection'),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _save,
                      child: const Text('Connect'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TestResult extends StatelessWidget {
  const _TestResult({required this.state, this.message, this.hint});

  final _TestState state;
  final String? message;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    return Semantics(
      liveRegion: true,
      child: switch (state) {
        _TestState.idle => const SizedBox.shrink(),
        _TestState.running => const Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Testing…'),
          ],
        ),
        _TestState.ok => Row(
          children: [
            Icon(Icons.check_circle_outline, size: 18, color: c.ok),
            const SizedBox(width: 8),
            Expanded(child: Text(message ?? '')),
          ],
        ),
        _TestState.failed => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 18, color: c.bad),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message ?? '', style: TextStyle(color: c.bad)),
                  if (hint != null)
                    Text(
                      hint!,
                      style: context.text.bodySmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      },
    );
  }
}
