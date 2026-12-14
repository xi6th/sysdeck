import 'package:flutter/material.dart';

import '../theme.dart';

/// How worried to be about a reading. One scale for every monitor so a
/// colour means the same thing on each page.
enum Level { ok, warn, bad }

Level usageLevel(double fraction) => fraction >= 0.85
    ? Level.bad
    : fraction >= 0.6
    ? Level.warn
    : Level.ok;

/// Temperatures: relative to the chip's own limits when it reports them.
Level tempLevel(double c, {double? high, double? critical}) {
  final warn = high != null ? high - 10 : 70;
  final bad = critical != null ? critical - 5 : (high ?? 85);
  return c >= bad
      ? Level.bad
      : c >= warn
      ? Level.warn
      : Level.ok;
}

Level batteryLevel(int percent, {required bool charging}) => charging
    ? Level.ok
    : percent <= 10
    ? Level.bad
    : percent <= 25
    ? Level.warn
    : Level.ok;

extension LevelColor on Level {
  Color color(BuildContext context) => switch (this) {
    Level.ok => context.status.ok,
    Level.warn => context.status.warn,
    Level.bad => context.status.bad,
  };

  String get word => switch (this) {
    Level.ok => 'Healthy',
    Level.warn => 'Busy',
    Level.bad => 'Critical',
  };
}

Color usageColor(BuildContext context, double fraction) =>
    usageLevel(fraction).color(context);
