import 'dart:convert';
import 'dart:typed_data';

import '../models/docker_models.dart';

final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');
final _timestamp = RegExp(r'^(\d{4}-\d{2}-\d{2}T[\d:.]+Z)\s');

/// Decodes the body of `GET /containers/{id}/logs`.
///
/// Containers without a TTY return a multiplexed stream: repeated frames of
/// an 8-byte header (stream id, 3 zero bytes, big-endian length) and payload.
/// TTY containers return the raw text.
List<LogLine> parseLogs(Uint8List bytes, {required bool tty}) {
  final lines = <LogLine>[];

  void addText(LogStream stream, String text) {
    for (final raw in const LineSplitter().convert(text)) {
      var line = raw.replaceAll(_ansi, '');
      DateTime? at;
      final m = _timestamp.firstMatch(line);
      if (m != null) {
        at = DateTime.tryParse(m.group(1)!)?.toLocal();
        line = line.substring(m.end);
      }
      lines.add(LogLine(stream, line, timestamp: at));
    }
  }

  if (tty) {
    addText(LogStream.stdout, utf8.decode(bytes, allowMalformed: true));
    return lines;
  }

  final view = ByteData.sublistView(bytes);
  var offset = 0;
  while (offset + 8 <= bytes.length) {
    final streamId = bytes[offset];
    final length = view.getUint32(offset + 4, Endian.big);
    final start = offset + 8;
    final end = (start + length).clamp(start, bytes.length);
    addText(
      streamId == 2 ? LogStream.stderr : LogStream.stdout,
      utf8.decode(
        Uint8List.sublistView(bytes, start, end),
        allowMalformed: true,
      ),
    );
    offset = end;
  }
  return lines;
}

/// Incremental version of [parseLogs] for `follow=1`, where network chunks
/// can split a frame, or a line, anywhere.
class LogStreamDecoder {
  LogStreamDecoder({required this.tty});

  final bool tty;
  final _buffer = BytesBuilder(copy: false);
  var _carry = '';

  /// Feeds a chunk and returns every line completed by it.
  List<LogLine> add(Uint8List chunk) {
    if (tty) {
      return _lines(LogStream.stdout, utf8.decode(chunk, allowMalformed: true));
    }

    _buffer.add(chunk);
    final data = _buffer.takeBytes();
    final view = ByteData.sublistView(data);
    final out = <LogLine>[];
    var offset = 0;
    while (offset + 8 <= data.length) {
      final length = view.getUint32(offset + 4, Endian.big);
      if (offset + 8 + length > data.length) break; // wait for the rest
      final id = data[offset];
      out.addAll(
        parseLogs(
          Uint8List.sublistView(data, offset, offset + 8 + length),
          tty: false,
        ).map(
          (l) => LogLine(
            id == 2 ? LogStream.stderr : LogStream.stdout,
            l.text,
            timestamp: l.timestamp,
          ),
        ),
      );
      offset += 8 + length;
    }
    if (offset < data.length) _buffer.add(Uint8List.sublistView(data, offset));
    return out;
  }

  /// TTY output has no frames, so hold back an unfinished last line.
  List<LogLine> _lines(LogStream stream, String text) {
    final all = (_carry + text).split('\n');
    _carry = all.removeLast();
    return all.isEmpty
        ? const []
        : parseLogs(
            Uint8List.fromList(utf8.encode('${all.join('\n')}\n')),
            tty: true,
          );
  }
}
