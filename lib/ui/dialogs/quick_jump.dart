import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// One place the quick-jump palette can take you.
class JumpTarget {
  const JumpTarget({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onSelect,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onSelect;
}

/// Search pages and containers by name; arrows move, Enter goes, Esc closes.
Future<void> showQuickJump(
  BuildContext context, {
  required List<JumpTarget> targets,
}) => showDialog<void>(
  context: context,
  builder: (_) => _QuickJump(targets: targets),
);

class _QuickJump extends StatefulWidget {
  const _QuickJump({required this.targets});
  final List<JumpTarget> targets;

  @override
  State<_QuickJump> createState() => _QuickJumpState();
}

class _QuickJumpState extends State<_QuickJump> {
  final _query = TextEditingController();
  int _index = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<JumpTarget> get _matches {
    final q = _query.text.trim().toLowerCase();
    final all = q.isEmpty
        ? widget.targets
        : widget.targets.where(
            (t) =>
                t.title.toLowerCase().contains(q) ||
                t.subtitle.toLowerCase().contains(q),
          );
    return all.take(40).toList();
  }

  void _go(JumpTarget t) {
    Navigator.of(context).pop();
    t.onSelect();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final n = _matches.length;
    if (e.logicalKey == LogicalKeyboardKey.arrowDown && n > 0) {
      setState(() => _index = (_index + 1) % n);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp && n > 0) {
      setState(() => _index = (_index - 1 + n) % n);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    final index = matches.isEmpty ? 0 : _index.clamp(0, matches.length - 1);
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(16, 72, 16, 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              onKeyEvent: _key,
              child: TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.go,
                onChanged: (_) => setState(() => _index = 0),
                onSubmitted: (_) {
                  if (matches.isNotEmpty) _go(matches[index]);
                },
                decoration: InputDecoration(
                  hintText: 'Jump to a page or container',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 18),
                ),
              ),
            ),
            Divider(height: 1, color: context.status.hairline),
            Flexible(
              child: matches.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'Nothing matches "${_query.text.trim()}"',
                        textAlign: TextAlign.center,
                        style: context.text.bodyMedium?.copyWith(
                          color: context.scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: matches.length,
                      itemBuilder: (context, i) {
                        final t = matches[i];
                        return ListTile(
                          dense: true,
                          selected: i == index,
                          selectedTileColor: context.scheme.primary.withValues(
                            alpha: 0.08,
                          ),
                          leading: Icon(t.icon, size: 18),
                          title: Text(t.title, maxLines: 1),
                          subtitle: Text(
                            t.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _go(t),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
