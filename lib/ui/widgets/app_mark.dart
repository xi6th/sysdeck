import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Sysdeck mark: a vortex of rounded squares, each turned a little further
/// than the last, brightening from deep teal toward a green "live" core. Reads as layers
/// (the deck), depth and motion. Matches assets/logo/sysdeck.svg; below 40px it
/// switches to three heavier rings, like assets/logo/sysdeck-small.svg.
class AppMark extends StatelessWidget {
  const AppMark({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter()),
  );
}

class _MarkPainter extends CustomPainter {
  static const _rim = [
    Color(0xFF0A6F8A),
    Color(0xFF0E93B3),
    Color(0xFF2DB9D4),
    Color(0xFF86DCEB),
    Color(0xFFD2F3F9),
    Color(0xFFFFFFFF),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 64;
    final tile = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(tile, Radius.circular(15 * u));
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1B1F27), Color(0xFF0A0C10)],
        ).createShader(tile),
    );
    canvas.drawRRect(
      shape.deflate(.5 * u),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u
        ..color = Colors.white.withValues(alpha: .1),
    );

    final small = size.width < 40;
    final rings = small ? 3 : 6;
    final outer = small ? 38.0 : 37.0;
    final inner = small ? 12.0 : 11.0;
    final turn = small ? 14.0 : 12.0;
    final stroke = small ? 3.6 : 1.7;
    for (var i = 0; i < rings; i++) {
      final t = i / (rings - 1);
      final s = (outer + (inner - outer) * t) * u;
      canvas
        ..save()
        ..translate(32 * u, 32 * u)
        ..rotate(turn * i * math.pi / 180)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: s, height: s),
            Radius.circular(s * .3),
          ),
          Paint()
            ..color = _rim[(t * (_rim.length - 1) + .5).floor()]
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * u,
        )
        ..restore();
    }
    canvas.drawCircle(
      Offset(32 * u, 32 * u),
      3 * u,
      Paint()..color = const Color(0xFF4CE3A0),
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => false;
}
