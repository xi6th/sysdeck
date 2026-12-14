import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../open_url.dart';
import '../theme.dart';
import 'code_highlight.dart';

/// A small Markdown reader for repository overviews. It handles headings,
/// paragraphs, nested and numbered lists, quotes, tables, rules and fenced
/// code (with colour). Images and raw HTML are dropped; links open in the
/// browser only when they are http(s). Nothing is fetched or executed.
class MarkdownLite extends StatefulWidget {
  const MarkdownLite(this.source, {super.key});
  final String source;

  @override
  State<MarkdownLite> createState() => _MarkdownLiteState();
}

class _MarkdownLiteState extends State<MarkdownLite> {
  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  static final _inlineToken = RegExp(
    r'`([^`\n]+)`'
    r'|\*\*([^*\n]+)\*\*'
    r'|__([^_\n]+)__'
    r'|(?<![\w*])\*([^*\s][^*\n]*?)\*(?![\w*])'
    r'|\[([^\]\n]*)\]\(\s*([^)\s]+)[^)]*\)'
    r'|(https?://[^\s<>)\]]*[^\s<>)\].,;:!?])',
  );
  static final _image = RegExp(r'!\[[^\]]*\]\([^)]*\)');
  static final _html = RegExp(r'<[^>]+>');

  List<InlineSpan> _inline(String raw, TextStyle base, {TextStyle? mono}) {
    final text = raw
        .replaceAll(_image, '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
        .replaceAll(_html, '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
    final accent = context.accentText;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _inlineToken.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      if (m[1] != null) {
        spans.add(
          TextSpan(
            text: ' ${m[1]} ',
            style: (mono ?? base).copyWith(
              backgroundColor: context.scheme.onSurface.withValues(alpha: 0.07),
              fontSize: (base.fontSize ?? 14) - 1,
            ),
          ),
        );
      } else if (m[2] != null || m[3] != null) {
        spans.add(
          TextSpan(
            text: m[2] ?? m[3],
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (m[4] != null) {
        spans.add(
          TextSpan(
            text: m[4],
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      } else if (m[6] != null) {
        spans.add(_link(m[5]!.isEmpty ? m[6]! : m[5]!, m[6]!, accent));
      } else if (m[7] != null) {
        spans.add(_link(m[7]!, m[7]!, accent));
      }
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return spans;
  }

  InlineSpan _link(String label, String url, Color color) {
    final web = RegExp(r'^https?://', caseSensitive: false).hasMatch(url);
    if (!web) return TextSpan(text: label);
    final tap = TapGestureRecognizer()
      ..onTap = () => openInBrowser(context, url);
    _taps.add(tap);
    final parts = label.split('`');
    return TextSpan(
      recognizer: tap,
      children: [
        for (var k = 0; k < parts.length; k++)
          if (parts[k].isNotEmpty)
            TextSpan(
              text: parts[k],
              recognizer: tap,
              style: k.isOdd
                  ? const TextStyle(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    )
                  : null,
            ),
      ],
      mouseCursor: SystemMouseCursors.click,
      style: TextStyle(
        color: color,
        decoration: TextDecoration.underline,
        decorationColor: color.withValues(alpha: 0.4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final body = (context.text.bodyMedium ?? const TextStyle()).copyWith(
      height: 1.65,
      fontSize: 14.5,
    );
    final mono = body.copyWith(
      fontFamily: monoFont,
      fontFamilyFallback: monoFamilies,
      fontSize: 13,
      height: 1.55,
    );
    final blocks = <Widget>[];
    final para = <String>[];

    Widget rich(List<InlineSpan> spans, TextStyle style) =>
        SelectableText.rich(TextSpan(style: style, children: spans));

    void flushPara() {
      if (para.isEmpty) return;
      final spans = _inline(para.join(' '), body, mono: mono);
      if (spans.isNotEmpty) {
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: rich(spans, body),
          ),
        );
      }
      para.clear();
    }

    final lines = widget.source.replaceAll('\r', '').split('\n');
    var i = 0;
    while (i < lines.length) {
      final raw = lines[i];
      final line = raw.trimRight();
      final trimmed = line.trimLeft();

      // Fenced code.
      final fence = RegExp(r'^(```+|~~~+)\s*([\w+.-]*)').firstMatch(trimmed);
      if (fence != null) {
        flushPara();
        final marker = fence[1]!.substring(0, 3);
        final lang = fence[2] ?? '';
        final code = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith(marker)) {
          code.add(lines[i].trimRight());
          i++;
        }
        i++; // closing fence
        blocks.add(_CodeBlock(code: code.join('\n'), lang: lang, mono: mono));
        continue;
      }

      // Lines that are only HTML (logos, badges, <details>) add nothing.
      final bare = trimmed.replaceAll(_image, '').replaceAll(_html, '').trim();
      if (trimmed.isNotEmpty && bare.isEmpty) {
        flushPara();
        i++;
        continue;
      }

      final h = RegExp(r'^(#{1,6})\s+(.*?)\s*#*$').firstMatch(line);
      if (h != null) {
        flushPara();
        final level = h[1]!.length;
        final style = switch (level) {
          1 => context.text.headlineSmall,
          2 => context.text.titleLarge,
          3 => context.text.titleMedium,
          _ => context.text.titleSmall,
        }?.copyWith(fontWeight: FontWeight.w600);
        final spans = _inline(h[2]!, style ?? body, mono: mono);
        if (spans.isNotEmpty) {
          blocks.add(
            Padding(
              padding: EdgeInsets.only(
                top: blocks.isEmpty ? 0 : (level <= 2 ? 22 : 14),
                bottom: 10,
              ),
              child: Semantics(
                header: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    rich(spans, style ?? body),
                    if (level <= 2) ...[
                      const SizedBox(height: 8),
                      Divider(height: 1, color: context.scheme.outlineVariant),
                    ],
                  ],
                ),
              ),
            ),
          );
        }
        i++;
        continue;
      }

      if (RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$').hasMatch(line)) {
        flushPara();
        blocks.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: context.scheme.outlineVariant),
          ),
        );
        i++;
        continue;
      }

      // Quote: consecutive `>` lines.
      if (trimmed.startsWith('>')) {
        flushPara();
        final q = <String>[];
        while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
          q.add(lines[i].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        final spans = _inline(q.join(' '), body, mono: mono);
        if (spans.isNotEmpty) {
          blocks.add(
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
              decoration: BoxDecoration(
                color: context.accentText.withValues(alpha: 0.05),
                border: Border(
                  left: BorderSide(color: context.accentText, width: 3),
                ),
              ),
              child: rich(
                spans,
                body.copyWith(color: context.scheme.onSurfaceVariant),
              ),
            ),
          );
        }
        continue;
      }

      // Table: a header row followed by a `|---|` separator.
      if (trimmed.contains('|') &&
          i + 1 < lines.length &&
          RegExp(
            r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$',
          ).hasMatch(lines[i + 1])) {
        flushPara();
        List<String> cells(String l) {
          var t = l.trim();
          if (t.startsWith('|')) t = t.substring(1);
          if (t.endsWith('|')) t = t.substring(0, t.length - 1);
          return t.split('|').map((c) => c.trim()).toList();
        }

        final head = cells(lines[i]);
        i += 2;
        final rows = <List<String>>[];
        while (i < lines.length && lines[i].contains('|')) {
          rows.add(cells(lines[i]));
          i++;
        }
        blocks.add(_table(head, rows, body, mono));
        continue;
      }

      // Lists, nested by indent, numbered keep their number.
      final b = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(line);
      if (b != null) {
        flushPara();
        final depth = (b[1]!.replaceAll('\t', '    ').length ~/ 2).clamp(0, 6);
        final marker = b[2]!;
        final numbered = RegExp(r'\d').hasMatch(marker);
        var text = b[3]!;
        // Soft-wrapped continuation lines belong to this item.
        while (i + 1 < lines.length) {
          var j = i + 1;
          while (j + 1 < lines.length &&
              lines[j].trim().isEmpty &&
              lines[j + 1].startsWith('  ')) {
            j++;
          }
          if (j != i + 1 &&
              !RegExp(r'^\s*([-*+]|\d+[.)])\s').hasMatch(lines[j])) {
            i = j - 1;
          }
          final n = lines[i + 1];
          if (n.trim().isEmpty ||
              RegExp(r'^\s*([-*+]|\d+[.)])\s').hasMatch(n) ||
              n.trimLeft().startsWith('```') ||
              n.trimLeft().startsWith('#') ||
              n.trimLeft().startsWith('>') ||
              !n.startsWith(' ')) {
            break;
          }
          text += ' ${n.trim()}';
          i++;
        }
        final spans = _inline(text, body, mono: mono);
        blocks.add(
          Padding(
            padding: EdgeInsets.only(left: 6.0 + depth * 18, bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: numbered ? 28 : 18,
                  child: Text(
                    numbered ? marker : (depth.isEven ? '•' : '–'),
                    style: body.copyWith(
                      color: context.scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(child: rich(spans, body)),
              ],
            ),
          ),
        );
        i++;
        continue;
      }

      if (line.trim().isEmpty) {
        flushPara();
      } else {
        para.add(line.trim());
      }
      i++;
    }
    flushPara();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: blocks,
    );
  }

  Widget _table(
    List<String> head,
    List<List<String>> rows,
    TextStyle body,
    TextStyle mono,
  ) {
    final small = body.copyWith(fontSize: 13.5, height: 1.45);
    Widget cell(String t, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: SelectableText.rich(
        TextSpan(
          style: bold ? small.copyWith(fontWeight: FontWeight.w600) : small,
          children: _inline(t, small, mono: mono),
        ),
      ),
    );
    final edge = BorderSide(color: context.scheme.outlineVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.fromBorderSide(edge),
            borderRadius: BorderRadius.circular(controlRadius),
          ),
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(horizontalInside: edge, verticalInside: edge),
            children: [
              TableRow(
                decoration: BoxDecoration(
                  color: context.scheme.onSurface.withValues(alpha: 0.04),
                ),
                children: [for (final h in head) cell(h, bold: true)],
              ),
              for (final r in rows)
                TableRow(
                  children: [
                    for (var c = 0; c < head.length; c++)
                      cell(c < r.length ? r[c] : ''),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A coloured code block with a language label and a copy button.
class _CodeBlock extends StatelessWidget {
  const _CodeBlock({
    required this.code,
    required this.lang,
    required this.mono,
  });
  final String code;
  final String lang;
  final TextStyle mono;

  @override
  Widget build(BuildContext context) {
    final p = CodePalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF0D1117) : const Color(0xFFF6F8FA);
    final edge = dark ? const Color(0xFF30363D) : const Color(0xFFD0D7DE);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(controlRadius),
        border: Border.all(color: edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 14, right: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    lang.isEmpty ? 'code' : lang,
                    style: mono.copyWith(fontSize: 11, color: p.prompt),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy code',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  color: p.prompt,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Copied to clipboard')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: SelectableText.rich(
              TextSpan(
                style: mono.copyWith(color: p.plain),
                children: highlight(code, lang, p),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
