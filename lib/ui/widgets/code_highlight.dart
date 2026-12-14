import 'package:flutter/material.dart';

/// Colours for code. Light and dark palettes in the spirit of GitHub's.
class CodePalette {
  const CodePalette({
    required this.keyword,
    required this.string,
    required this.comment,
    required this.number,
    required this.flag,
    required this.variable,
    required this.prompt,
    required this.plain,
  });
  final Color keyword;
  final Color string;
  final Color comment;
  final Color number;
  final Color flag;
  final Color variable;
  final Color prompt;
  final Color plain;

  static const dark = CodePalette(
    keyword: Color(0xFFFF7B72),
    string: Color(0xFFA5D6FF),
    comment: Color(0xFF8B949E),
    number: Color(0xFF79C0FF),
    flag: Color(0xFFD2A8FF),
    variable: Color(0xFFFFA657),
    prompt: Color(0xFF6E7681),
    plain: Color(0xFFE6EDF3),
  );

  static const light = CodePalette(
    keyword: Color(0xFFCF222E),
    string: Color(0xFF0A3069),
    comment: Color(0xFF6E7781),
    number: Color(0xFF0550AE),
    flag: Color(0xFF8250DF),
    variable: Color(0xFF953800),
    prompt: Color(0xFF8C959F),
    plain: Color(0xFF1F2328),
  );

  static CodePalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

const _dockerfile = {
  'FROM', 'RUN', 'CMD', 'COPY', 'ADD', 'ENV', 'WORKDIR', 'EXPOSE', //
  'ENTRYPOINT', 'ARG', 'USER', 'VOLUME', 'LABEL', 'HEALTHCHECK', 'SHELL',
  'STOPSIGNAL', 'ONBUILD', 'MAINTAINER', 'AS',
};

const _shell = {
  'docker', 'compose', 'sudo', 'cd', 'export', 'echo', 'if', 'then', 'else', //
  'fi', 'for', 'do', 'done', 'while', 'case', 'esac', 'in', 'exit', 'git',
  'curl', 'wget', 'apt', 'apt-get', 'pip', 'npm', 'make', 'chmod', 'mkdir',
  'cat', 'ls', 'rm', 'cp', 'mv', 'tar', 'ssh', 'source',
};

const _python = {
  'def', 'class', 'import', 'from', 'return', 'if', 'elif', 'else', 'for', //
  'while', 'in', 'not', 'and', 'or', 'as', 'with', 'try', 'except', 'finally',
  'raise', 'lambda', 'None', 'True', 'False', 'pass', 'print', 'yield',
};

const _generic = {
  'function', 'const', 'let', 'var', 'return', 'import', 'export', 'class', //
  'new', 'true', 'false', 'null', 'if', 'else', 'for', 'while', 'async',
  'await', 'func', 'package', 'type', 'struct', 'public', 'private', 'static',
  'void', 'int', 'string',
};

Set<String> _keywords(String lang) {
  switch (lang) {
    case 'dockerfile' || 'docker':
      return _dockerfile;
    case 'python' || 'py':
      return _python;
    case 'sh' || 'bash' || 'shell' || 'console' || 'zsh' || 'terminal':
      return _shell;
    case 'yaml' || 'yml' || 'json' || 'toml' || 'ini':
      return const {'true', 'false', 'null', 'yes', 'no'};
    case '':
      // Unlabelled blocks on Hub are mostly Dockerfiles and shell lines.
      return {..._dockerfile, ..._shell};
    default:
      return _generic;
  }
}

final _token = RegExp(
  r'(?<comment>#.*|//.*)'
  r'|(?<string>"(?:[^"\\\n]|\\.)*"?|'
  r"'(?:[^'\\\n]|\\.)*'?)"
  r'|(?<variable>\$\{[^}\n]*\}?|\$[A-Za-z_][A-Za-z0-9_]*)'
  r'|(?<flag>(?<![\w-])--?[A-Za-z][\w-]*)'
  r'|(?<number>(?<![\w.])\d+(?:\.\d+)*(?![\w.]))'
  r'|(?<word>[A-Za-z_][\w-]*)',
);

/// Splits [code] into coloured spans. A light, forgiving tokenizer: it
/// never fails on odd input, it just leaves what it does not know plain.
List<TextSpan> highlight(String code, String lang, CodePalette p) {
  final kw = _keywords(lang.toLowerCase());
  final isDockerfile = lang.toLowerCase().startsWith('docker');
  final out = <TextSpan>[];
  final lines = code.split('\n');
  for (var li = 0; li < lines.length; li++) {
    var line = lines[li];
    if (li > 0) out.add(const TextSpan(text: '\n'));
    // A leading `$ ` or `> ` is the prompt, not part of the command.
    final prompt = RegExp(r'^(\s*)([$>] )').firstMatch(line);
    if (prompt != null) {
      out.add(TextSpan(text: prompt[1]));
      out.add(
        TextSpan(
          text: prompt[2],
          style: TextStyle(color: p.prompt),
        ),
      );
      line = line.substring(prompt.end);
    }
    var at = 0;
    // YAML/JSON keys: colour the name before a colon.
    for (final m in _token.allMatches(line)) {
      if (m.start > at) out.add(TextSpan(text: line.substring(at, m.start)));
      final text = m[0]!;
      Color? color;
      FontWeight? weight;
      if (m.namedGroup('comment') != null) {
        // `#` inside a word or URL is not a comment.
        if (text.startsWith('#') &&
            m.start > 0 &&
            !RegExp(r'\s').hasMatch(line[m.start - 1])) {
          color = null;
        } else {
          color = p.comment;
        }
      } else if (m.namedGroup('string') != null) {
        color = p.string;
      } else if (m.namedGroup('variable') != null) {
        color = p.variable;
      } else if (m.namedGroup('flag') != null) {
        color = p.flag;
      } else if (m.namedGroup('number') != null) {
        color = p.number;
      } else {
        final w = m.namedGroup('word')!;
        final isKey = isDockerfile ? kw.contains(w) : kw.contains(w);
        final followedByColon =
            m.end < line.length &&
            line[m.end] == ':' &&
            (lang == 'yaml' || lang == 'yml');
        if (isKey) {
          color = p.keyword;
          weight = FontWeight.w600;
        } else if (followedByColon) {
          color = p.number;
        }
      }
      out.add(
        TextSpan(
          text: text,
          style: color == null
              ? null
              : TextStyle(color: color, fontWeight: weight),
        ),
      );
      at = m.end;
    }
    if (at < line.length) out.add(TextSpan(text: line.substring(at)));
  }
  return out;
}
