import 'package:flutter/material.dart';

/// A tiny trend line. [maxY] fixes the scale (e.g. memory limit); otherwise
/// it scales to the data with a floor of [minMax] so idle noise stays flat.
class Sparkline extends StatelessWidget {
  const Sparkline({
    super.key,
    required this.values,
    required this.color,
    this.maxY,
    this.minMax = 5,
    this.width,
    this.height = 28,
    this.strokeWidth = 1.5,
    this.fill = false,
  });

  final List<double> values;
  final Color color;
  final double? maxY;
  final double minMax;
  final double? width;
  final double height;
  final double strokeWidth;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: width ?? double.infinity,
        height: height,
        child: CustomPaint(
          painter: _SparklinePainter(
            values: values,
            color: color,
            maxY: maxY,
            minMax: minMax,
            strokeWidth: strokeWidth,
            fill: fill,
            baseline: Theme.of(context).dividerColor,
          ),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({
    required this.values,
    required this.color,
    required this.maxY,
    required this.minMax,
    required this.strokeWidth,
    required this.fill,
    required this.baseline,
  });

  final List<double> values;
  final Color color;
  final double? maxY;
  final double minMax;
  final double strokeWidth;
  final bool fill;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    final base = Paint()
      ..color = baseline
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      base,
    );
    if (values.length < 2) return;

    var top = maxY ?? minMax;
    if (maxY == null) {
      for (final v in values) {
        if (v > top) top = v;
      }
    }
    if (top <= 0) top = 1;

    final pad = strokeWidth;
    final h = size.height - pad * 2;
    final dx = size.width / (values.length - 1);
    Offset at(int i) =>
        Offset(i * dx, pad + h - (values[i].clamp(0, top) / top * h));

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }

    if (fill) {
      final area = Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.10));
    }

    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(
      at(values.length - 1),
      strokeWidth + 0.8,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_SparklinePainter old) => true;
}
