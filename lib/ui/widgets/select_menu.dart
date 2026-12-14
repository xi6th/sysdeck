import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'skeleton.dart' show reduceMotion;

/// One choice in a [SelectMenu].
class SelectOption<T> {
  const SelectOption(this.value, this.label);
  final T value;
  final String label;
}

/// The app's dropdown: a field-shaped trigger and a floating panel of
/// text-only options. Follows the school-management web app's "LightHair"
/// select: a 16px chevron that turns over when open, a panel 6px under the
/// field with 12px corners and a deep soft shadow, 13px options with a grey
/// hover and the chosen one tinted with the accent. No icons or ticks.
///
/// With [searchable] the panel opens with a search field on top: type to
/// narrow the options, arrows move, Enter picks the highlighted one.
///
/// Keyboard: Enter, Space or the arrows open it; arrows move, Enter picks,
/// Escape closes, Tab leaves. It flips above the field when there is no room
/// below.
class SelectMenu<T> extends StatefulWidget {
  const SelectMenu({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.semanticLabel,
    this.searchable = false,
    this.searchHint = 'Search',
    this.minWidth = 188,
    this.maxWidth = 280,
  });

  final T value;
  final List<SelectOption<T>> options;
  final ValueChanged<T> onChanged;

  /// Names the control for screen readers, e.g. "Filter by category".
  final String? semanticLabel;

  /// Show a search field at the top of the panel.
  final bool searchable;
  final String searchHint;
  final double minWidth;
  final double maxWidth;

  @override
  State<SelectMenu<T>> createState() => _SelectMenuState<T>();
}

class _SelectMenuState<T> extends State<SelectMenu<T>> {
  static const _row = 36.0;
  static const _maxPanelHeight = 288.0; // 18rem, as on the web
  static const _gap = 6.0;

  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _group = Object();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _query = TextEditingController();

  bool _open = false;
  bool _focused = false;
  bool _up = false;
  int _hot = -1;
  double _triggerWidth = 0;

  int get _selected =>
      widget.options.indexWhere((o) => o.value == widget.value);

  /// Indices into [SelectMenu.options] that match the search text.
  List<int> get _visible {
    final q = _query.text.trim().toLowerCase();
    return [
      for (var i = 0; i < widget.options.length; i++)
        if (q.isEmpty || widget.options[i].label.toLowerCase().contains(q)) i,
    ];
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _openMenu() {
    if (_open || widget.options.isEmpty) return;
    final box = context.findRenderObject() as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    final panel = math.min(
      _maxPanelHeight,
      widget.options.length * _row + 2 * 6 + 2 + (widget.searchable ? 42 : 0),
    );
    final below = screen - (top + box.size.height) - _gap - 12;
    _up = below < panel && top - _gap - 12 > below;
    _triggerWidth = box.size.width;
    _query.clear();
    setState(() {
      _open = true;
      _hot = _selected;
    });
    _portal.show();
    // With a search field, it takes focus as it appears.
    if (!widget.searchable) _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(center: true));
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
    _query.clear();
    // Hand focus back to the field so the keyboard carries on from there.
    _focus.requestFocus();
  }

  /// [i] indexes the rows on screen, which are the filtered options.
  void _choose(int i) {
    final shown = _visible;
    if (i < 0 || i >= shown.length) return;
    final value = widget.options[shown[i]].value;
    _close();
    widget.onChanged(value);
  }

  /// Scrolls the highlighted row into view.
  void _reveal({bool center = false}) {
    if (!_scroll.hasClients || _hot < 0) return;
    final top = _hot * _row;
    final view = _scroll.position.viewportDimension;
    final at = _scroll.offset;
    double? to;
    if (center) {
      to = top - (view - _row) / 2;
    } else if (top < at) {
      to = top;
    } else if (top + _row > at + view) {
      to = top + _row - view;
    }
    if (to != null) {
      _scroll.jumpTo(to.clamp(0, _scroll.position.maxScrollExtent));
    }
  }

  void _move(int by) {
    final n = _visible.length;
    if (n == 0) return;
    setState(
      () => _hot = _hot < 0 ? (by > 0 ? 0 : n - 1) : (_hot + by + n) % n,
    );
    _reveal();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    // Space types into the search field once it is open.
    final typing = _open && widget.searchable;
    final activate =
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        (k == LogicalKeyboardKey.space && !typing);
    if (!_open) {
      if (activate ||
          k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowUp) {
        _openMenu();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _move(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if (!typing &&
        (k == LogicalKeyboardKey.home || k == LogicalKeyboardKey.end)) {
      setState(
        () => _hot = k == LogicalKeyboardKey.home ? 0 : _visible.length - 1,
      );
      _reveal();
      return KeyEventResult.handled;
    }
    if (activate) {
      if (_hot >= 0) _choose(_hot);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.tab) {
      _close();
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = context.scheme.primary;
    final i = _selected;
    final label = i < 0 ? '' : widget.options[i].label;
    final keyboard =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final ring = _open || (_focused && keyboard);
    final slow = reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);

    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _panel,
      child: CompositedTransformTarget(
        link: _link,
        child: TapRegion(
          groupId: _group,
          onTapOutside: (_) => _close(),
          child: Semantics(
            button: true,
            expanded: _open,
            label: widget.semanticLabel == null
                ? label
                : '${widget.semanticLabel}, $label',
            excludeSemantics: true,
            onTap: _open ? _close : _openMenu,
            child: Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              onFocusChange: (f) {
                setState(() => _focused = f);
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _open ? _close : _openMenu,
                  child: AnimatedContainer(
                    duration: slow,
                    constraints: BoxConstraints(
                      minWidth: widget.minWidth,
                      maxWidth: widget.maxWidth,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.fromLTRB(12, 0, 10, 0),
                    decoration: BoxDecoration(
                      color: context.status.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: ring
                            ? accent
                            : (dark
                                  ? const Color(0xFF46464D)
                                  : const Color(0xFF8A94A0)),
                      ),
                      // The web focus look: a soft 3px ring, one layer.
                      boxShadow: ring
                          ? [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.2),
                                spreadRadius: 3,
                              ),
                            ]
                          : const [],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodyMedium?.copyWith(
                              fontSize: 13,
                              height: 20 / 13,
                              color: context.scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedRotation(
                          turns: _open ? .5 : 0,
                          duration: slow,
                          child: Icon(
                            Icons.expand_more,
                            size: 16,
                            color: dark
                                ? context.scheme.onSurfaceVariant
                                : const Color(0xFF4C5564),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext overlayContext) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = context.scheme.primary;
    final width = math.min(
      math.max(_triggerWidth, 248.0),
      MediaQuery.sizeOf(context).width - 24,
    );
    final slow = reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);

    return CompositedTransformFollower(
      link: _link,
      showWhenUnlinked: false,
      targetAnchor: _up ? Alignment.topLeft : Alignment.bottomLeft,
      followerAnchor: _up ? Alignment.bottomLeft : Alignment.topLeft,
      offset: Offset(0, _up ? -_gap : _gap),
      child: Align(
        alignment: _up ? Alignment.bottomLeft : Alignment.topLeft,
        child: TapRegion(
          groupId: _group,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: slow,
            curve: Curves.easeOutCubic,
            builder: (context, t, child) => Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (_up ? 4 : -4) * (1 - t)),
                child: child,
              ),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: width,
                maxWidth: width,
                maxHeight: _maxPanelHeight,
              ),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: context.status.floating,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: dark
                        ? const Color(0x24FFFFFF)
                        : const Color(0xFFC2CAD2),
                  ),
                  boxShadow: dark
                      ? const [
                          BoxShadow(
                            color: Color(0x99000000),
                            blurRadius: 40,
                            spreadRadius: -8,
                            offset: Offset(0, 18),
                          ),
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 10,
                            spreadRadius: -2,
                            offset: Offset(0, 4),
                          ),
                        ]
                      : const [
                          BoxShadow(
                            color: Color(0x4712161B),
                            blurRadius: 40,
                            spreadRadius: -8,
                            offset: Offset(0, 18),
                          ),
                          BoxShadow(
                            color: Color(0x1F12161B),
                            blurRadius: 10,
                            spreadRadius: -2,
                            offset: Offset(0, 4),
                          ),
                        ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.searchable) _searchField(dark),
                    Flexible(child: _list(_visible, dark, accent)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchField(bool dark) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Focus(
      onKeyEvent: _onKey,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: dark ? const Color(0x0DFFFFFF) : const Color(0xFFF3F5F7),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              Icons.search,
              size: 16,
              color: dark
                  ? context.scheme.onSurfaceVariant
                  : const Color(0xFF4C5564),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('select-search'),
                controller: _query,
                autofocus: true,
                maxLength: 60,
                style: context.text.bodyMedium?.copyWith(
                  fontSize: 13,
                  height: 20 / 13,
                ),
                cursorColor: context.scheme.primary,
                onChanged: (_) =>
                    setState(() => _hot = _visible.isEmpty ? -1 : 0),
                decoration: InputDecoration(
                  hintText: widget.searchHint,
                  hintStyle: context.text.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: context.scheme.onSurfaceVariant,
                  ),
                  counterText: '',
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _list(List<int> shown, bool dark, Color accent) {
    if (shown.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Text(
          'No matches for "${_query.text.trim()}"',
          style: context.text.bodyMedium?.copyWith(
            fontSize: 13,
            color: context.scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemExtent: _row,
        itemCount: shown.length,
        itemBuilder: (context, i) {
          final o = widget.options[shown[i]];
          final chosen = o.value == widget.value;
          final hot = i == _hot;
          return Semantics(
            button: true,
            selected: chosen,
            label: o.label,
            excludeSemantics: true,
            onTap: () => _choose(i),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hot = i),
              child: GestureDetector(
                key: ValueKey('select-option-${o.label}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _choose(i),
                child: Container(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: chosen
                        ? accent.withValues(alpha: dark ? 0.18 : 0.09)
                        : hot
                        ? (dark
                              ? const Color(0x0FFFFFFF)
                              : const Color(0xFFF3F5F7))
                        : Colors.transparent,
                  ),
                  child: Text(
                    o.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontSize: 13,
                      height: 20 / 13,
                      fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                      color: chosen
                          ? context.accentText
                          : context.scheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
