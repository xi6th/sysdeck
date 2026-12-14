import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// A coloured stretch of an [ArcGauge]'s dial, from [from] up to the next
/// zone (or the end of the dial).
class GaugeZone {
  const GaugeZone(this.from, this.color);
  final double from;
  final Color color;
}

/// A dial for one reading against a range: right for "how close to the
/// limit is this right now" (a temperature, a fan speed). The faint band
/// behind the needle shows the safe, hot and critical stretches, and the
/// value eases to each new reading instead of jumping.
class ArcGauge extends StatelessWidget {
  const ArcGauge({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.zones,
    required this.display,
    this.caption,
    this.size = 132,
    this.color,
  });

  final double value;
  final double min;
  final double max;
  final List<GaugeZone> zones;

  /// Big text in the middle ("74 °C").
  final String display;
  final String? caption;
  final double size;

  /// Colour of the value; by default taken from the zone it falls in.
  final Color? color;

  Color _colorAt(double v) {
    var c = zones.first.color;
    for (final z in zones) {
      if (v >= z.from) c = z.color;
    }
    return c;
  }

  @override
  Widget build(BuildContext context) {
    final track = context.status.hairline;
    return SizedBox(
      width: size,
      height: size * 0.82,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: value.clamp(min, max)),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) {
          final color = this.color ?? _colorAt(v);
          return CustomPaint(
            painter: _GaugePainter(
              fraction: (v - min) / (max - min),
              min: min,
              max: max,
              zones: zones,
              color: color,
              track: track,
            ),
            child: Align(
              alignment: const Alignment(0, 0.15),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    display,
                    style: context.text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: color,
                      fontFeatures: tabular,
                    ),
                  ),
                  if (caption != null)
                    Text(
                      caption!,
                      style: context.text.labelSmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({
    required this.fraction,
    required this.min,
    required this.max,
    required this.zones,
    required this.color,
    required this.track,
  });
  final double fraction;
  final double min;
  final double max;
  final List<GaugeZone> zones;
  final Color color;
  final Color track;

  static const _start = 135 * math.pi / 180;
  static const _sweep = 270 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 9.0;
    final d = math.min(size.width, size.height / 0.82);
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, d / 2),
      width: d - stroke,
      height: d - stroke,
    );
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;
    // The zones, faint, behind the value.
    for (var i = 0; i < zones.length; i++) {
      final a = ((zones[i].from - min) / (max - min)).clamp(0.0, 1.0);
      final b = i + 1 < zones.length
          ? ((zones[i + 1].from - min) / (max - min)).clamp(0.0, 1.0)
          : 1.0;
      if (b <= a) continue;
      canvas.drawArc(
        rect,
        _start + _sweep * a,
        _sweep * (b - a),
        false,
        base..color = zones[i].color.withValues(alpha: 0.22),
      );
    }
    // Make an empty dial still read as a dial.
    final f = fraction.clamp(0.0, 1.0);
    if (f > 0) {
      canvas.drawArc(
        rect,
        _start,
        _sweep * f,
        false,
        base
          ..color = color
          ..strokeCap = StrokeCap.round,
      );
    }
    final a = _start + _sweep * f;
    final r = rect.width / 2;
    final c = rect.center;
    canvas.drawCircle(
      Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a)),
      stroke * 0.62,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
}

/// One bar per item, tall when high, easing to each new reading: the way to
/// see at a glance whether load is spread out or piled on a few.
class LiveBars extends StatelessWidget {
  const LiveBars({
    super.key,
    required this.values,
    required this.labels,
    required this.colorFor,
    this.max = 100,
    this.format,
    this.height = 120,
    this.semanticLabel,
  });

  final List<double> values;
  final List<String> labels;
  final double max;
  final Color Function(int index, double value) colorFor;
  final String Function(double)? format;
  final double height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    final fmt = format ?? (v) => v.round().toString();
    return Semantics(
      container: true,
      label:
          semanticLabel ??
          [
            for (var i = 0; i < values.length; i++)
              '${labels[i]} ${fmt(values[i])}',
          ].join(', '),
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final n = values.length;
            final narrow = box.maxWidth / math.max(n, 1) < 44;
            return SizedBox(
              height: height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < n; i++) ...[
                    if (i > 0) SizedBox(width: narrow ? 4 : 8),
                    Expanded(
                      child: Tooltip(
                        message: '${labels[i]}: ${fmt(values[i])}',
                        child: Column(
                          children: [
                            Expanded(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(
                                  end: (values[i] / max).clamp(0.0, 1.0),
                                ),
                                duration: const Duration(milliseconds: 700),
                                curve: Curves.easeOutCubic,
                                builder: (context, f, _) => Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (!narrow)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 3,
                                        ),
                                        child: Text(
                                          fmt(values[i]),
                                          maxLines: 1,
                                          style: context.text.labelSmall
                                              ?.copyWith(
                                                fontSize: 10,
                                                color: muted,
                                                fontFeatures: tabular,
                                              ),
                                        ),
                                      ),
                                    Flexible(
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 48,
                                        ),
                                        child: FractionallySizedBox(
                                          heightFactor: math.max(f, 0.02),
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              color: colorFor(i, values[i]),
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                    top: Radius.circular(3),
                                                  ),
                                            ),
                                            child: const SizedBox.expand(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              labels[i],
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: context.text.labelSmall?.copyWith(
                                color: muted,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A whole split into parts on one bar (memory: used, cached, free), with
/// each part named underneath.
class PartsBar extends StatelessWidget {
  const PartsBar({super.key, required this.parts, this.height = 18});
  final List<(String, double, Color, String)>
  parts; // label, value, colour, shown
  final double height;

  @override
  Widget build(BuildContext context) {
    final total = parts.fold<double>(0, (a, p) => a + p.$2);
    final muted = context.scheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(controlRadius),
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                for (final p in parts)
                  if (p.$2 > 0)
                    Expanded(
                      flex: math.max(
                        1,
                        (p.$2 / math.max(total, 1) * 1000).round(),
                      ),
                      child: Tooltip(
                        message: '${p.$1}: ${p.$4}',
                        child: Container(
                          margin: const EdgeInsets.only(right: 2),
                          color: p.$3,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 18,
          runSpacing: 4,
          children: [
            for (final p in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: p.$3,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    p.$1,
                    style: context.text.labelMedium?.copyWith(color: muted),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    p.$4,
                    style: context.text.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// A battery drawn as ten cells: the filled ones are the charge.
class CellBattery extends StatelessWidget {
  const CellBattery({
    super.key,
    required this.percent,
    required this.color,
    this.height = 26,
  });
  final int percent;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final lit = (percent / 10).ceil().clamp(0, 10);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 10; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Container(
            width: 14,
            height: height,
            decoration: BoxDecoration(
              color: i < lit ? color : context.status.hairline,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ],
    );
  }
}
