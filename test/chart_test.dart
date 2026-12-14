import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/ui/theme.dart';
import 'package:systems/ui/widgets/time_series_chart.dart';

Widget host(List<double> values, Object stamp) => MaterialApp(
  theme: buildTheme(Brightness.light),
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: TimeSeriesChart(
        stamp: stamp,
        minY: 0,
        maxY: 100,
        format: (v) => '${v.round()} %',
        series: [
          ChartSeries(label: 'Core 0', values: values, color: Colors.teal),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('slides after each sample, then comes to rest', (t) async {
    await t.pumpWidget(host([10, 20], 1));
    await t.pumpWidget(host([10, 20, 60], 2));
    // The head glides for about one interval, and then it stops asking for
    // frames, so a settled page does not keep repainting.
    await t.pump(const Duration(milliseconds: 500));
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('a flat line still slides when the stamp changes', (t) async {
    await t.pumpWidget(host([5, 5, 5], 1));
    await t.pumpWidget(host([5, 5, 5], 2));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pumpAndSettle();
  });

  testWidgets('hover shows the values at that moment', (t) async {
    await t.pumpWidget(host([10, 20, 30, 40, 50], 1));
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    final box = t.getRect(find.byType(TimeSeriesChart));
    await g.moveTo(Offset(box.right - 80, box.center.dy));
    await t.pump();
    expect(find.text('Core 0'), findsOneWidget);
    expect(find.textContaining('%'), findsWidgets);
  });
}
