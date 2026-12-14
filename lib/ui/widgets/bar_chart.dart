import 'package:flutter/material.dart';

import '../theme.dart';

/// Bars over time. The selected bar (latest by default, or whichever the
/// pointer is on) is drawn in the accent colour with a value tooltip.
class BarChart extends StatefulWidget {
  const BarChart({
    super.key,
    required this.values,
    required this.formatValue,
    required this.labelFor,
    this.height = 220,
    this.emptyLabel = 'Collecting data…',
  });

  final List<double> values;
  final String Function(double value) formatValue;

  /// Text for a bar's time, shown in the tooltip and semantics.
  final String Function(int index) labelFor;
  final double height;
  final String emptyLabel;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? _hover;

  static const _gutter = 48.0;
  static const _bottom = 8.0;

  int _indexAt(double dx, double width) {
    final n = widget.values.length;
    final plot = width - _gutter;
    final i = ((dx - _gutter) / plot * n).floor();
    return i.clamp(0, n - 1);
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    if (values.length < 2) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Text(
            widget.emptyLabel,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final selected = (_hover ?? values.length - 1).clamp(0, values.length - 1);
    final top = _niceTop(values);

    return Semantics(
      label:
          'Bar chart, ${values.length} samples. '
          'Selected ${widget.labelFor(selected)}: '
          '${widget.formatValue(values[selected])}.',
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, box) {
            final plotW = box.maxWidth - _gutter;
            final slot = plotW / values.length;
            final plotH = box.maxHeight - _bottom;
            final barH = values[selected] / top * plotH;
            final cx = _gutter + slot * (selected + 0.5);
            const tipW = 112.0;
            final tipLeft = (cx - tipW / 2).clamp(_gutter, box.maxWidth - tipW);

            return MouseRegion(
              onHover: (e) => setState(
                () => _hover = _indexAt(e.localPosition.dx, box.maxWidth),
              ),
              onExit: (_) => setState(() => _hover = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => setState(
                  () => _hover = _indexAt(d.localPosition.dx, box.maxWidth),
                ),
                onHorizontalDragUpdate: (d) => setState(
                  () => _hover = _indexAt(d.localPosition.dx, box.maxWidth),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _BarPainter(
                          values: values,
                          top: top,
                          selected: selected,
                          accent: context.scheme.primary,
                          bar: context.scheme.onSurface.withValues(alpha: 0.10),
                          grid: context.status.hairline,
                          labelStyle: context.text.labelSmall!.copyWith(
                            color: context.scheme.onSurfaceVariant,
                          ),
                          format: widget.formatValue,
                          gutter: _gutter,
                          bottom: _bottom,
                        ),
                      ),
                    ),
                    Positioned(
                      left: tipLeft,
                      top: (plotH - barH - 40).clamp(0, plotH),
                      width: tipW,
                      child: ExcludeSemantics(
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: context.status.surfaceRaised,
                                border: Border.all(
                                  color: context.status.hairline,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                widget.formatValue(values[selected]),
                                style: context.text.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: tabular,
                                ),
                              ),
                            ),
                            Text(
                              widget.labelFor(selected),
                              style: context.text.labelSmall?.copyWith(
                                color: context.scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// A round upper bound so gridline labels are tidy.
  static double _niceTop(List<double> v) {
    var max = 0.0;
    for (final x in v) {
      if (x > max) max = x;
    }
    if (max <= 0) return 1;
    var step = 1.0;
    while (step * 10 < max) {
      step *= 10;
    }
    for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if (m * step >= max) return m * step;
    }
    return max;
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.values,
    required this.top,
    required this.selected,
    required this.accent,
    required this.bar,
    required this.grid,
    required this.labelStyle,
    required this.format,
    required this.gutter,
    required this.bottom,
  });

  final List<double> values;
  final double top;
  final int selected;
  final Color accent;
  final Color bar;
  final Color grid;
  final TextStyle labelStyle;
  final String Function(double) format;
  final double gutter;
  final double bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final plotW = size.width - gutter;
    final plotH = size.height - bottom;

    // Gridlines at 0, 50%, 100% of the scale, with labels.
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = plotH - plotH * f;
      canvas.drawLine(
        Offset(gutter, y),
        Offset(size.width, y),
        Paint()
          ..color = grid
          ..strokeWidth = 1,
      );
      final tp = TextPainter(
        text: TextSpan(text: format(top * f), style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: gutter - 8);
      tp.paint(canvas, Offset(0, (y - tp.height / 2).clamp(0, plotH)));
    }

    final slot = plotW / values.length;
    final w = slot * 0.62;
    for (var i = 0; i < values.length; i++) {
      final h = (values[i] / top * plotH).clamp(2.0, plotH);
      final x = gutter + slot * i + (slot - w) / 2;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, plotH - h, w, h),
        topLeft: const Radius.circular(4),
        topRight: const Radius.circular(4),
      );
      final paint = Paint();
      if (i == selected) {
        paint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent, accent.withValues(alpha: 0.08)],
        ).createShader(rect.outerRect);
      } else {
        paint.color = bar;
      }
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => true;
}
