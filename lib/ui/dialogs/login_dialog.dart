import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/blocs_builder.dart';

import '../../data/docker_exception.dart';
import '../../data/web_login.dart';
import '../../models/resources.dart';
import '../../state/monitor_cubit.dart';
import '../open_url.dart';
import '../theme.dart';

/// Registry sign-in. Credentials are checked with the registry and kept in
/// memory for this session only.
Future<bool> showLoginDialog(BuildContext context, MonitorCubit monitor) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _LoginDialog(monitor: monitor),
  );
  return ok == true;
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.monitor});
  final MonitorCubit monitor;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final _registry = TextEditingController(text: 'docker.io');
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _show = false;

  /// Browser sign-in state: idle, then starting, then waiting on the code.
  bool _manual = false;
  bool _starting = false;
  StreamSubscription<WebLoginEvent>? _web;
  WebLoginCode? _code;
  String? _webFailure;

  bool get _browser => widget.monitor.canWebLogin && !_manual;
  bool _busy = false;
  String? _userError, _passError, _failure;

  @override
  void dispose() {
    _web?.cancel();
    _registry.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final user = _user.text.trim();
    setState(() {
      _userError = user.isEmpty ? 'Enter your username.' : null;
      _passError = _pass.text.isEmpty ? 'Enter your password or token.' : null;
      _failure = null;
    });
    if (_userError != null || _passError != null) return;

    final host = registryHost(_registry.text.trim());
    final address = host == 'docker.io' ? RegistryAuth.hubAddress : host;
    setState(() => _busy = true);
    try {
      await widget.monitor.loginRegistry(
        RegistryAuth(
          username: user,
          password: _pass.text,
          serverAddress: address,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Signed in to $host as $user')));
      Navigator.pop(context, true);
    } on DockerException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failure = '${e.message}${e.hint != null ? '\n${e.hint}' : ''}';
      });
    }
  }

  void _startWeb() {
    _web?.cancel();
    setState(() {
      _starting = true;
      _code = null;
      _webFailure = null;
    });
    _web = widget.monitor.startWebLogin().listen((e) {
      if (!mounted) return;
      switch (e) {
        case WebLoginCode():
          setState(() {
            _starting = false;
            _code = e;
          });
          openInBrowser(context, e.url);
        case WebLoginDone(ok: true):
          final who = widget.monitor.registryUser?.username;
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  who == null ? 'Signed in' : 'Signed in to Docker Hub as $who',
                ),
              ),
            );
          Navigator.pop(context, true);
        case WebLoginDone():
          setState(() {
            _starting = false;
            _code = null;
            _webFailure = e.message;
          });
      }
    });
  }

  Widget _browserBody(BuildContext context) {
    final code = _code;
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Sign in on Docker\'s website and this app connects the moment '
          'you finish. Your password never passes through it.',
          style: muted,
        ),
        const SizedBox(height: 20),
        if (code == null) ...[
          FilledButton.icon(
            onPressed: _starting ? null : _startWeb,
            icon: _starting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.open_in_new, size: 18),
            label: Text(
              _starting ? 'Opening the browser…' : 'Continue in browser',
            ),
          ),
        ] else ...[
          Semantics(
            liveRegion: true,
            label: 'Confirmation code ${code.code}',
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
              decoration: BoxDecoration(
                color: context.scheme.primary.withValues(alpha: 0.08),
                border: Border.all(
                  color: context.scheme.primary.withValues(alpha: 0.4),
                ),
                borderRadius: BorderRadius.circular(controlRadius + 2),
              ),
              child: Column(
                children: [
                  Text('Confirm this code in the browser', style: muted),
                  const SizedBox(height: 8),
                  Text(
                    code.code,
                    style: context.text.headlineSmall?.copyWith(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 3,
                      color: context.accentText,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Waiting for you to finish in the browser…',
                  style: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: () => openInBrowser(context, code.url),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open the page again'),
              ),
              TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: code.code)),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy code'),
              ),
            ],
          ),
        ],
        if (_webFailure != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _webFailure!,
              style: context.text.bodySmall?.copyWith(
                color: context.status.bad,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              _web?.cancel();
              setState(() {
                _manual = true;
                _starting = false;
                _code = null;
              });
            },
            child: const Text('Use an access token instead'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_browser) {
      return AlertDialog(
        constraints: const BoxConstraints(maxWidth: 440),
        title: const Text('Sign in to Docker Hub'),
        content: SingleChildScrollView(child: _browserBody(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
        ],
      );
    }
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: const Text('Sign in to a registry'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Docker Hub signs you in on its website, so your password never '
              'passes through this app. Sign in there, create an access token, '
              'then paste it below.',
              style: context.text.bodySmall?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => openInBrowser(context, hubTokenPage),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Open Docker Hub in browser'),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _registry,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Registry',
                helperText: 'docker.io is Docker Hub.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _user,
              enabled: !_busy,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Username',
                errorText: _userError,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _pass,
              enabled: !_busy,
              obscureText: !_show,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Password or access token',
                errorText: _passError,
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide password' : 'Show password',
                  onPressed: () => setState(() => _show = !_show),
                  icon: Icon(
                    _show
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Used to pull private images. Kept in memory until you sign out '
              'or close the app; never saved to disk. An access token is safer '
              'than your password.',
              style: context.text.bodySmall?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_failure != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  _failure!,
                  style: context.text.bodySmall?.copyWith(
                    color: context.status.bad,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('Sign in'),
        ),
      ],
    );
  }
}

/// "Sign in" when signed out; the account name with a Sign out menu when in.
class RegistryButton extends StatelessWidget {
  const RegistryButton({super.key, required this.monitor});
  final MonitorCubit monitor;

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [monitor],
      builder: (context) {
        final u = monitor.registryUser;
        if (u == null) {
          return OutlinedButton.icon(
            onPressed: monitor.api == null
                ? null
                : () => showLoginDialog(context, monitor),
            icon: const Icon(Icons.login, size: 18),
            label: const Text('Sign in'),
          );
        }
        return PopupMenuButton<String>(
          tooltip: 'Registry account',
          onSelected: (_) {
            monitor.logoutRegistry();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Signed out of ${registryHost(u.serverAddress)}'),
              ),
            );
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'out',
              child: Text('Sign out of ${registryHost(u.serverAddress)}'),
            ),
          ],
          child: Chip(
            avatar: Icon(
              Icons.verified_user_outlined,
              size: 18,
              color: context.status.ok,
            ),
            label: Text(u.username),
          ),
        );
      },
    );
  }
}
