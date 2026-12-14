import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/ui/theme.dart';
import 'package:systems/ui/widgets/code_highlight.dart';
import 'package:systems/ui/widgets/markdown_lite.dart';

const _doc = '''
# Quick reference

![logo](https://example.com/logo.png)

> wikipedia.org/wiki/Python

Use **bold**, `inline` and [the docs](https://docs.python.org).

1. First
2. Second
   - nested

| Tag | Size |
|-----|------|
| slim | 40MB |

```dockerfile
FROM python:3
WORKDIR /usr/src/app
# comment
CMD ["python", "app.py"]
```

```console
\$ docker run -it --rm python:3
```
''';

Future<void> _show(WidgetTester t, {Brightness b = Brightness.light}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(b),
      home: const Scaffold(
        body: SingleChildScrollView(child: MarkdownLite(_doc)),
      ),
    ),
  );
}

List<TextSpan> _flat(InlineSpan s) {
  final out = <TextSpan>[];
  s.visitChildren((c) {
    if (c is TextSpan) out.add(c);
    return true;
  });
  return out;
}

void main() {
  testWidgets('renders structure and drops images', (t) async {
    t.view.physicalSize = const Size(900, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await _show(t);
    expect(find.text('Quick reference'), findsOneWidget);
    expect(find.textContaining('logo'), findsNothing);
    expect(
      find.textContaining('wikipedia.org', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('>', findRichText: true), findsNothing);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('slim', findRichText: true), findsOneWidget);
    expect(find.byTooltip('Copy code'), findsNWidgets(2));
  });

  testWidgets('code blocks are monospace and coloured', (t) async {
    t.view.physicalSize = const Size(900, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await _show(t);
    final rich = t
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.textSpan)
        .whereType<TextSpan>()
        .firstWhere((s) => s.toPlainText().contains('FROM python'));
    expect(rich.style?.fontFamily, monoFont);
    final spans = _flat(rich);
    final from = spans.firstWhere((s) => s.text == 'FROM');
    expect(from.style?.color, CodePalette.light.keyword);
    final comment = spans.firstWhere(
      (s) => (s.text ?? '').startsWith('# comment'),
    );
    expect(comment.style?.color, CodePalette.light.comment);
  });

  testWidgets('text spans the full width and joins loose list lines', (
    t,
  ) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: MarkdownLite(
              '- **Maintained by**:\n\n  [the `Docker` team](https://x.dev)\n\nBody text\n',
            ),
          ),
        ),
      ),
    );
    expect(t.getSize(find.byType(MarkdownLite)).width, 1400);
    expect(find.textContaining('`', findRichText: true), findsNothing);
    // The link stays in the same list item as its label.
    expect(find.byType(Row).evaluate().length, 1);
  });

  test('highlight handles prompts, flags and strings', () {
    final s = highlight(
      '\$ docker run --rm -e A="x" 8080',
      'console',
      CodePalette.dark,
    );
    Color? colorOf(String t) => s.firstWhere((e) => e.text == t).style?.color;
    expect(colorOf('docker'), CodePalette.dark.keyword);
    expect(colorOf('--rm'), CodePalette.dark.flag);
    expect(colorOf('"x"'), CodePalette.dark.string);
    expect(colorOf('8080'), CodePalette.dark.number);
    expect(s.map((e) => e.text).join(), '\$ docker run --rm -e A="x" 8080');
  });
}
