import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/ui/theme.dart';
import 'package:systems/ui/widgets/skeleton.dart';

void main() {
  Widget host(Widget child, {bool reduce = false}) => MaterialApp(
    theme: buildTheme(Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(375, 800),
        disableAnimations: reduce,
      ),
      child: Scaffold(body: child),
    ),
  );

  for (final w in [375.0, 768.0, 1440.0]) {
    testWidgets('list skeleton fits $w px', (t) async {
      t.view.physicalSize = Size(w, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(const ListSkeleton()));
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      expect(find.byType(Skeleton), findsWidgets);
      await t.pumpWidget(host(const DashboardSkeleton()));
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('placeholders announce that content is loading', (t) async {
    final h = t.ensureSemantics();
    await t.pumpWidget(host(const ListSkeleton()));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets('reduced motion stops the shimmer and the row lift', (t) async {
    await t.pumpWidget(
      host(const Column(children: [Reveal(child: Text('row'))]), reduce: true),
    );
    // Already fully visible, nothing animating.
    expect(
      t
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(Reveal),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value,
      1,
    );
    await t.pumpWidget(host(const ListSkeleton(), reduce: true));
    // A looping animation would never settle.
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('rows fade in, staggered', (t) async {
    await t.pumpWidget(
      host(
        const Column(
          children: [
            Reveal(index: 0, child: Text('a')),
            Reveal(index: 6, child: Text('b')),
          ],
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    double o(String s) => t
        .widget<FadeTransition>(
          find
              .ancestor(of: find.text(s), matching: find.byType(FadeTransition))
              .first,
        )
        .opacity
        .value;
    expect(o('a'), greaterThan(o('b')));
    await t.pump(const Duration(seconds: 1));
    expect(o('b'), 1);
  });
}
