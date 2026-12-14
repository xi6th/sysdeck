import 'package:flutter/material.dart';
import 'widgets/blocs_builder.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../data/docker_api.dart';
import '../state/container_shell.dart';
import 'theme.dart';
import 'widgets/callout.dart';
import 'widgets/panel.dart';

/// Opens an interactive shell in a running container.
Future<void> openTerminal(
  BuildContext context, {
  required DockerApi api,
  required String containerId,
  required String name,
}) {
  // Inside the app shell the terminal opens in place, under the sidebar
  // and top bar; elsewhere (phones) it is a full-screen route.
  final shell = ShellScope.maybeOf(context);
  if (shell != null) {
    shell.openTerminal(containerId, name);
    return Future.value();
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          TerminalPage(api: api, containerId: containerId, name: name),
    ),
  );
}

/// Lets pages inside the app shell open things in the shell's content area.
class ShellScope extends InheritedWidget {
  const ShellScope({
    super.key,
    required this.openTerminal,
    required super.child,
  });
  final void Function(String containerId, String name) openTerminal;

  static ShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope old) => false;
}

/// A terminal always looks like a terminal, in light mode too: the warm
/// orange accent on near-black, with the standard ANSI colours.
final _theme = TerminalThemes.defaultTheme.let(
  (t) => TerminalTheme(
    cursor: const Color(0xFF2DB9D4),
    selection: const Color(0x662F6FED),
    foreground: const Color(0xFFE8E2DC),
    background: const Color(0xFF0C0C0C),
    black: t.black,
    red: t.red,
    green: t.green,
    yellow: t.yellow,
    blue: t.blue,
    magenta: t.magenta,
    cyan: t.cyan,
    white: t.white,
    brightBlack: t.brightBlack,
    brightRed: t.brightRed,
    brightGreen: t.brightGreen,
    brightYellow: t.brightYellow,
    brightBlue: t.brightBlue,
    brightMagenta: t.brightMagenta,
    brightCyan: t.brightCyan,
    brightWhite: t.brightWhite,
    searchHitBackground: t.searchHitBackground,
    searchHitBackgroundCurrent: t.searchHitBackgroundCurrent,
    searchHitForeground: t.searchHitForeground,
  ),
);

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.api,
    required this.containerId,
    required this.name,
    this.onBack,
    this.pane = false,
  });
  final DockerApi api;
  final String containerId;
  final String name;

  /// Set when shown inside the app shell: no app bar, and this goes back.
  final VoidCallback? onBack;

  /// A card to sit beside other content (the container page's right-hand
  /// panel): a slim toolbar over the terminal, no back button.
  final bool pane;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final ContainerShell _shell = ContainerShell(
    widget.api,
    widget.containerId,
  );
  final _controller = TerminalController();
  final _focus = FocusNode();
  double _font = 13;

  @override
  void initState() {
    super.initState();
    // After the first layout, so the session starts at the real size.
    WidgetsBinding.instance.addPostFrameCallback((_) => _shell.connect());
  }

  @override
  void dispose() {
    _shell.close();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    final sel = _controller.selection;
    if (sel == null) return;
    await Clipboard.setData(
      ClipboardData(text: _shell.terminal.buffer.getText(sel)),
    );
    _controller.clearSelection();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Copied')));
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) _shell.terminal.paste(text);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [_shell],
      builder: (context) {
        final c = context.status;
        final (label, color) = switch (_shell.phase) {
          ShellPhase.connecting => ('Connecting…', c.warn),
          ShellPhase.connected => ('Connected', c.ok),
          ShellPhase.ended => (
            _shell.exitCode == null || _shell.exitCode == 0
                ? 'Session ended'
                : 'Exited with code ${_shell.exitCode}',
            c.idle,
          ),
          ShellPhase.failed => ('Disconnected', c.bad),
        };
        final narrow = MediaQuery.sizeOf(context).width < 700;
        final done =
            _shell.phase == ShellPhase.ended ||
            _shell.phase == ShellPhase.failed;
        final titleRow = Row(
          children: [
            Flexible(
              child: Text(
                widget.name,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleMedium?.copyWith(
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Semantics(liveRegion: true, child: PillBadge(label, color: color)),
          ],
        );
        final actionList = <Widget>[
          if (done && narrow)
            IconButton(
              tooltip: 'Reconnect',
              onPressed: _shell.connect,
              icon: const Icon(Icons.refresh),
            ),
          if (done && !narrow)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton.icon(
                onPressed: _shell.connect,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Reconnect'),
              ),
            ),
          if (!narrow) ...[
            IconButton(
              tooltip: 'Copy selection',
              onPressed: _copy,
              icon: const Icon(Icons.copy_outlined),
            ),
            IconButton(
              tooltip: 'Paste',
              onPressed: _shell.live ? _paste : null,
              icon: const Icon(Icons.paste_outlined),
            ),
            IconButton(
              tooltip: 'Smaller text',
              onPressed: _font > 9 ? () => setState(() => _font--) : null,
              icon: const Icon(Icons.text_decrease),
            ),
            IconButton(
              tooltip: 'Larger text',
              onPressed: _font < 24 ? () => setState(() => _font++) : null,
              icon: const Icon(Icons.text_increase),
            ),
          ] else
            PopupMenuButton<String>(
              tooltip: 'Terminal options',
              onSelected: (v) {
                switch (v) {
                  case 'copy':
                    _copy();
                  case 'paste':
                    _paste();
                  case 'smaller':
                    setState(() => _font = (_font - 1).clamp(9, 24));
                  case 'larger':
                    setState(() => _font = (_font + 1).clamp(9, 24));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'copy',
                  child: Text('Copy selection'),
                ),
                PopupMenuItem(
                  value: 'paste',
                  enabled: _shell.live,
                  child: const Text('Paste'),
                ),
                const PopupMenuItem(
                  value: 'smaller',
                  child: Text('Smaller text'),
                ),
                const PopupMenuItem(
                  value: 'larger',
                  child: Text('Larger text'),
                ),
              ],
            ),
        ];
        final content = Column(
          children: [
            if (_shell.error != null)
              _ErrorStrip(
                message: _shell.error!.message,
                hint: _shell.error!.hint,
              ),
            Expanded(
              child: ColoredBox(
                color: _theme.background,
                child: TerminalView(
                  _shell.terminal,
                  controller: _controller,
                  focusNode: _focus,
                  autofocus: true,
                  theme: _theme,
                  padding: const EdgeInsets.all(8),
                  textStyle: TerminalStyle(
                    fontSize: _font,
                    fontFamily: monoFont,
                    fontFamilyFallback: monoFamilies,
                  ),
                ),
              ),
            ),
            // Phones have no Esc, Tab or Ctrl on the soft keyboard.
            if (MediaQuery.sizeOf(context).width < 700)
              _TouchKeys(
                enabled: _shell.live,
                terminal: _shell.terminal,
                send: _shell.send,
              ),
          ],
        );
        if (widget.pane) {
          return Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: _theme.background,
              border: Border.all(color: c.hairline),
              borderRadius: BorderRadius.circular(cardRadius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: c.surfaceRaised,
                  padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                  child: Row(
                    children: [
                      Expanded(child: titleRow),
                      ...actionList,
                    ],
                  ),
                ),
                Divider(height: 1, color: c.hairline),
                Expanded(child: content),
              ],
            ),
          );
        }
        if (widget.onBack != null) {
          // Inside the app shell: the shell supplies the top bar, so the
          // page keeps only its own title row.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
                    Expanded(child: titleRow),
                    ...actionList,
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(cardRadius),
                    child: content,
                  ),
                ),
              ),
            ],
          );
        }
        return Scaffold(
          appBar: AppBar(titleSpacing: 0, title: titleRow, actions: actionList),
          body: SafeArea(child: content),
        );
      },
    );
  }
}

class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({required this.message, this.hint});
  final String message;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Callout.bar(
        color: context.status.bad,
        icon: Icons.error_outline,
        text: hint == null ? message : '$message $hint',
      ),
    );
  }
}

class _TouchKeys extends StatelessWidget {
  const _TouchKeys({
    required this.enabled,
    required this.terminal,
    required this.send,
  });
  final bool enabled;
  final Terminal terminal;
  final void Function(String) send;

  @override
  Widget build(BuildContext context) {
    Widget key(
      String label,
      VoidCallback onTap, {
      String? semantic,
      IconData? icon,
    }) => Semantics(
      label: semantic ?? label,
      button: true,
      excludeSemantics: true,
      child: OutlinedButton(
        onPressed: enabled ? onTap : null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        child: icon == null ? Text(label) : Icon(icon, size: 20),
      ),
    );
    return Container(
      color: context.scheme.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          key('Esc', () => terminal.keyInput(TerminalKey.escape)),
          key('Tab', () => terminal.keyInput(TerminalKey.tab)),
          key('Ctrl+C', () => send('\x03'), semantic: 'Control C, interrupt'),
          key('Ctrl+D', () => send('\x04'), semantic: 'Control D, end input'),
          key(
            '',
            () => terminal.keyInput(TerminalKey.arrowUp),
            semantic: 'Up arrow',
            icon: Icons.keyboard_arrow_up,
          ),
          key(
            '',
            () => terminal.keyInput(TerminalKey.arrowDown),
            semantic: 'Down arrow',
            icon: Icons.keyboard_arrow_down,
          ),
          key(
            '',
            () => terminal.keyInput(TerminalKey.arrowLeft),
            semantic: 'Left arrow',
            icon: Icons.keyboard_arrow_left,
          ),
          key(
            '',
            () => terminal.keyInput(TerminalKey.arrowRight),
            semantic: 'Right arrow',
            icon: Icons.keyboard_arrow_right,
          ),
        ],
      ),
    );
  }
}
