import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'blocs_builder.dart';
import 'package:flutter/scheduler.dart';

import '../theme.dart';

/// One line (or area) on a [TimeSeriesChart].
class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.values,
    required this.color,
    this.width = 1.5,
    this.area = false,
  });
  final String label;

  /// Oldest first, evenly spaced in time; the last value is "now".
  final List<double> values;
  final Color color;
  final double width;

  /// Fill under the line.
  final bool area;
}

/// A horizontal reference line, e.g. a temperature limit.
class ChartThreshold {
  const ChartThreshold(this.value, this.color, this.label);
  final double value;
  final Color color;
  final String label;
}

/// A live time-series chart that slides: the time grid stays put and the
/// curves glide left as samples arrive, the way a system monitor does. The
/// newest point is interpolated between the last two samples, so the head
/// moves continuously and the picture runs one sample behind real time.
/// Hovering or touching shows a crosshair listing every line at that moment.
class TimeSeriesChart extends StatefulWidget {
  const TimeSeriesChart({
    super.key,
    required this.series,
    required this.minY,
    required this.maxY,
    required this.format,
    this.thresholds = const [],
    this.interval = const Duration(seconds: 2),
    this.windowSeconds = 60,
    this.gridSeconds = 10,
    this.height = 200,
    this.semanticLabel,
    this.ticks = 4,
    this.stamp,
  });

  final List<ChartSeries> series;
  final double minY;
  final double maxY;

  /// Formats a value for axis labels and the tooltip ("45%", "74 °C").
  final String Function(double) format;
  final List<ChartThreshold> thresholds;

  /// Time between samples.
  final Duration interval;

  /// How much time the plot shows, and the spacing of the vertical grid.
  final int windowSeconds;
  final int gridSeconds;
  final double height;
  final String? semanticLabel;
  final int ticks;

  /// Changes whenever a new sample arrives. Without it the chart compares
  /// the newest values, which misses a flat line.
  final Object? stamp;

  @override
  State<TimeSeriesChart> createState() => _TimeSeriesChartState();
}

class _TimeSeriesChartState extends State<TimeSeriesChart>
    with SingleTickerProviderStateMixin {
  static const _left = 14.0;
  static const _right = 46.0;
  static const _bottom = 20.0;

  late final Ticker _ticker;

  /// 0 just after a sample arrived, 1 once the head has reached it.
  final ValueNotifier<double> _phase = ValueNotifier(1);
  DateTime _arrived = DateTime.now();
  double _gap = 2;
  double? _hoverDx;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _gap = widget.interval.inMilliseconds / 1000;
  }

  @override
  void didUpdateWidget(TimeSeriesChart old) {
    super.didUpdateWidget(old);
    if (_fresh(old)) {
      final now = DateTime.now();
      final secs = now.difference(_arrived).inMilliseconds / 1000;
      final base = widget.interval.inMilliseconds / 1000;
      // Follow the real cadence, within reason.
      _gap = (secs.clamp(base * 0.5, base * 3) + _gap) / 2;
      _arrived = now;
      if (_length(widget.series) >= 2) {
        _phase.value = 0;
        if (_ticker.isActive) _ticker.stop();
        _ticker.start();
      }
    }
  }

  bool _fresh(TimeSeriesChart old) {
    if (widget.stamp != null) return widget.stamp != old.stamp;
    if (widget.series.length != old.series.length) return true;
    for (var i = 0; i < widget.series.length; i++) {
      final a = widget.series[i].values;
      final b = old.series[i].values;
      if (a.length != b.length) return true;
      if (a.isNotEmpty && a.last != b.last) return true;
    }
    return false;
  }

  void _onTick(Duration elapsed) {
    final p = (elapsed.inMicroseconds / 1e6 / _gap).clamp(0.0, 1.0);
    _phase.value = p;
    if (p >= 1) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _phase.dispose();
    super.dispose();
  }

  static int _length(List<ChartSeries> s) =>
      s.fold<int>(0, (m, e) => math.max(m, e.values.length));

  /// The sample under the pointer, or null.
  int? _hoverIndex(double width) {
    final dx = _hoverDx;
    final n = _length(widget.series);
    if (dx == null || n < 2) return null;
    final plot = width - _left - _right;
    final age =
        ((width - _right - dx) / plot).clamp(0.0, 1.0) * widget.windowSeconds;
    final idx =
        (n - 2) + _phase.value - age / (widget.interval.inMilliseconds / 1000);
    final i = idx.round();
    return i < 0 ? null : math.min(i, n - 1);
  }

  void _point(Offset local) => setState(() => _hoverDx = local.dx);
  void _clear() => setState(() => _hoverDx = null);

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Semantics(
      container: true,
      label: widget.semanticLabel ?? 'Live chart',
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            return MouseRegion(
              onHover: (e) => _point(e.localPosition),
              onExit: (_) => _clear(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanDown: (d) => _point(d.localPosition),
                onPanUpdate: (d) => _point(d.localPosition),
                onPanEnd: (_) => _clear(),
                onPanCancel: _clear,
                onTapUp: (_) => _clear(),
                child: SizedBox(
                  height: widget.height,
                  child: BlocsBuilder(
                    listenables: [_phase],
                    builder: (context) {
                      final hover = _hoverIndex(w);
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _ChartPainter(
                                series: widget.series,
                                minY: widget.minY,
                                maxY: widget.maxY,
                                thresholds: widget.thresholds,
                                format: widget.format,
                                grid: context.status.hairline,
                                text: muted,
                                ticks: widget.ticks,
                                interval: widget.interval.inMilliseconds / 1000,
                                windowSeconds: widget.windowSeconds,
                                gridSeconds: widget.gridSeconds,
                                phase: _phase.value,
                                hover: hover,
                                labelStyle:
                                    context.text.labelSmall ??
                                    const TextStyle(),
                              ),
                            ),
                          ),
                          if (hover != null)
                            Positioned(
                              left: _tipLeft(w, hover),
                              top: 6,
                              child: IgnorePointer(child: _tooltip(hover)),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  double _tipLeft(double w, int index) {
    final n = _length(widget.series);
    final x = _xFor(w, n, index);
    const tipW = 170.0;
    return x + 12 + tipW > w - _right ? math.max(_left, x - 12 - tipW) : x + 12;
  }

  double _xFor(double w, int n, int index) {
    final plot = w - _left - _right;
    final secs = widget.interval.inMilliseconds / 1000;
    final age = math.max(0.0, ((n - 2) + _phase.value - index) * secs);
    return w - _right - plot * age / widget.windowSeconds;
  }

  Widget _tooltip(int index) {
    final rows = <(ChartSeries, double)>[];
    for (final s in widget.series) {
      if (index >= 0 && index < s.values.length) {
        rows.add((s, s.values[index]));
      }
    }
    rows.sort((a, b) => b.$2.compareTo(a.$2));
    final n = _length(widget.series);
    final secs = ((n - 1 - index) * widget.interval.inMilliseconds / 1000)
        .round();
    return Container(
      width: 170,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: context.scheme.surface.withValues(alpha: 0.96),
        border: Border.all(color: context.status.hairline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            secs == 0 ? 'Now' : '${_ago(secs)} ago',
            style: context.text.labelSmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          for (final r in rows.take(8))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: r.$1.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      r.$1.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall,
                    ),
                  ),
                  Text(
                    widget.format(r.$2),
                    style: context.text.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ),
            ),
          if (rows.length > 8)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '+${rows.length - 8} more',
                style: context.text.labelSmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _ago(int secs) => secs < 60
    ? '$secs secs'
    : secs % 60 == 0
    ? '${secs ~/ 60} min'
    : '${secs ~/ 60} min ${secs % 60} secs';

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.series,
    required this.minY,
    required this.maxY,
    required this.thresholds,
    required this.format,
    required this.grid,
    required this.text,
    required this.ticks,
    required this.interval,
    required this.windowSeconds,
    required this.gridSeconds,
    required this.phase,
    required this.hover,
    required this.labelStyle,
  });
  final List<ChartSeries> series;
  final double minY;
  final double maxY;
  final List<ChartThreshold> thresholds;
  final String Function(double) format;
  final Color grid;
  final Color text;
  final int ticks;
  final double interval;
  final int windowSeconds;
  final int gridSeconds;
  final double phase;
  final int? hover;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    const left = _TimeSeriesChartState._left;
    const right = _TimeSeriesChartState._right;
    const bottom = _TimeSeriesChartState._bottom;
    final plot = Rect.fromLTRB(
      left,
      6,
      size.width - right,
      size.height - bottom,
    );
    final span = maxY - minY <= 0 ? 1.0 : maxY - minY;
    double yOf(double v) =>
        plot.bottom - ((v.clamp(minY, maxY) - minY) / span) * plot.height;
    double xOfAge(double age) => plot.right - plot.width * age / windowSeconds;

    void label(
      String t,
      Offset at, {
      bool rightAlign = false,
      bool center = false,
      Color? color,
    }) {
      final tp = TextPainter(
        text: TextSpan(
          text: t,
          style: labelStyle.copyWith(color: color ?? text, fontSize: 10.5),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = rightAlign
          ? -tp.width
          : center
          ? -tp.width / 2
          : 0.0;
      tp.paint(canvas, at.translate(dx, 0));
    }

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas.drawRect(
      plot,
      Paint()
        ..color = grid.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke,
    );
    for (var i = 0; i <= ticks; i++) {
      final v = minY + span * i / ticks;
      final y = yOf(v);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      label(format(v), Offset(plot.right + 6, y - 6));
    }

    // The time grid does not move; the data slides under it.
    // Label every line when there is room, every other one when not.
    final cell = plot.width * gridSeconds / windowSeconds;
    final stride = math.max(1, (86 / cell).ceil());
    var k = 0;
    for (var s = gridSeconds; s <= windowSeconds; s += gridSeconds) {
      k++;
      final x = xOfAge(s.toDouble());
      if (x < plot.left - 1) break;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), gridPaint);
      if (k % stride != 0) continue;
      final atEdge = x <= plot.left + 1;
      label(_ago(s), Offset(x, plot.bottom + 5), center: !atEdge);
    }

    for (final t in thresholds) {
      if (t.value < minY || t.value > maxY) continue;
      final y = yOf(t.value);
      final p = Paint()
        ..color = t.color.withValues(alpha: 0.7)
        ..strokeWidth = 1;
      for (var x = plot.left; x < plot.right; x += 8) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 4, plot.right), y),
          p,
        );
      }
      label(t.label, Offset(plot.left + 4, y - 13), color: t.color);
    }

    canvas.save();
    canvas.clipRect(plot.inflate(1));
    for (final s in series) {
      final pts = _points(s.values, xOfAge, yOf);
      if (pts.length < 2) continue;
      final path = _smooth(pts);
      if (s.area) {
        final area = Path.from(path)
          ..lineTo(pts.last.dx, plot.bottom)
          ..lineTo(pts.first.dx, plot.bottom)
          ..close();
        canvas.drawPath(
          area,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                s.color.withValues(alpha: 0.28),
                s.color.withValues(alpha: 0.02),
              ],
            ).createShader(plot),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = s.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();

    final h = hover;
    if (h != null) {
      final n = series.fold<int>(0, (m, s) => math.max(m, s.values.length));
      final age = math.max(0.0, ((n - 2) + phase - h) * interval);
      final x = xOfAge(age);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        Paint()
          ..color = text.withValues(alpha: 0.6)
          ..strokeWidth = 1,
      );
      for (final s in series) {
        if (h < 0 || h >= s.values.length) continue;
        canvas.drawCircle(
          Offset(x, yOf(s.values[h])),
          3.2,
          Paint()..color = s.color,
        );
      }
    }
  }

  /// Points from the oldest still on screen to the head. The head sits at
  /// the right edge, [phase] of the way from the second-last sample to the
  /// last one; every older sample is one interval further left.
  List<Offset> _points(
    List<double> v,
    double Function(double) xOfAge,
    double Function(double) yOf,
  ) {
    final m = v.length;
    if (m < 2) return const [];
    final out = <Offset>[];
    for (var i = 0; i <= m - 2; i++) {
      final age = ((m - 2) + phase - i) * interval;
      if (age > windowSeconds + interval * 2) continue;
      out.add(Offset(xOfAge(age), yOf(v[i])));
    }
    final head = v[m - 2] + (v[m - 1] - v[m - 2]) * phase;
    out.add(Offset(xOfAge(0), yOf(head)));
    return out;
  }

  /// A smooth curve through [p] that never overshoots between neighbours,
  /// so a load of 0% does not dip below the axis.
  Path _smooth(List<Offset> p) {
    final path = Path()..moveTo(p.first.dx, p.first.dy);
    for (var i = 0; i < p.length - 1; i++) {
      final p0 = i == 0 ? p[i] : p[i - 1];
      final p1 = p[i];
      final p2 = p[i + 1];
      final p3 = i + 2 < p.length ? p[i + 2] : p[i + 1];
      final lo = math.min(p1.dy, p2.dy);
      final hi = math.max(p1.dy, p2.dy);
      final c1 = Offset(
        p1.dx + (p2.dx - p0.dx) / 6,
        (p1.dy + (p2.dy - p0.dy) / 6).clamp(lo, hi),
      );
      final c2 = Offset(
        p2.dx - (p3.dx - p1.dx) / 6,
        (p2.dy - (p3.dy - p1.dy) / 6).clamp(lo, hi),
      );
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  @override
  bool shouldRepaint(_ChartPainter old) => true;
}

/// Evenly spaced, distinguishable line colours that read on both themes.
List<Color> chartColors(BuildContext context, int n) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return [
    for (var i = 0; i < n; i++)
      HSLColor.fromAHSL(
        1,
        (210 + i * 360 / math.max(n, 1)) % 360,
        dark ? 0.72 : 0.62,
        dark ? 0.64 : 0.42,
      ).toColor(),
  ];
}

/// A key for a chart: a swatch, a name and the current value, laid out in
/// equal columns so the numbers line up.
class ChartLegend extends StatelessWidget {
  const ChartLegend({super.key, required this.items, this.minWidth = 130});
  final List<(Color, String, String)> items;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final cols = math.max(
          1,
          ((box.maxWidth + gap) / (minWidth + gap)).floor(),
        );
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: 6,
          children: [
            for (final (color, name, value) in items)
              SizedBox(
                width: w,
                child: Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium?.copyWith(color: muted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      value,
                      style: context.text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: tabular,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
