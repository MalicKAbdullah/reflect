import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The layout of a `.rfbackup` file of format 3.
///
/// The file is one JSON document, written so that it can be read a line at a
/// time:
///
/// ```
/// {"formatVersion":3,…,"salt":"…","nonce":"…","ciphertext":"…",
/// "attachments":[
/// {"id":"…","data":"…"},
/// {"id":"…","data":"…"},
/// {}]}
/// ```
///
/// Each attachment is encrypted by itself and takes as many consecutive lines
/// as its size needs; `{}` ends the list. A version of Reflect that knows only
/// formats 1 and 2, one JSON object on one line, reads the version here and
/// says that the backup needs a newer one.
///
/// Everything here blocks: for a background isolate.
abstract final class BackupFile {
  /// How much of an attachment one line carries.
  static const int _lineBytes = 256 * 1024;

  static const int _newline = 0x0A;

  static void writeHead(File file, Map<String, dynamic> head) {
    final json = jsonEncode(head);
    file.writeAsStringSync(
      '${json.substring(0, json.length - 1)},\n"attachments":[\n',
    );
  }

  static void addBytes(File file, String id, Uint8List data) =>
      _append(file, (out) => _writeLine(out, id, data));

  static void addFile(File file, String id, File data) => _append(file, (out) {
        final source = data.openSync();
        try {
          while (true) {
            final bytes = source.readSync(_lineBytes);
            if (bytes.isEmpty) return;
            _writeLine(out, id, bytes);
          }
        } finally {
          source.closeSync();
        }
      });

  static void writeEnd(File file) =>
      _append(file, (out) => out.writeStringSync('{}]}'));

  static void _writeLine(RandomAccessFile out, String id, Uint8List data) =>
      out.writeStringSync(
        '${jsonEncode({'id': id, 'data': base64Encode(data)})},\n',
      );

  static void _append(File file, void Function(RandomAccessFile out) write) {
    final out = file.openSync(mode: FileMode.writeOnlyAppend);
    try {
      write(out);
    } finally {
      out.closeSync();
    }
  }

  /// Everything before the attachments; for formats 1 and 2, the whole file.
  /// Throws a [FormatException] when the file is something else.
  static Map<String, dynamic> readHead(File file) {
    final line = utf8.decode(_lines(file).first);
    return jsonDecode(
      line.endsWith(',') ? '${line.substring(0, line.length - 1)}}' : line,
    ) as Map<String, dynamic>;
  }

  /// Calls [use] with each piece of each attachment, in the order written. A
  /// line that cannot be read is left out: the attachment it belongs to then
  /// fails its own check, and the others are still good.
  static void readAttachments(
    File file,
    void Function(String id, Uint8List data) use,
  ) {
    for (final line in _lines(file).skip(2)) {
      final String id;
      final Uint8List data;
      try {
        final text = utf8.decode(line);
        if (text == '{}]}') return;
        final piece = jsonDecode(text.substring(0, text.length - 1));
        if (piece case {'id': final String i, 'data': final String d}) {
          id = i;
          data = base64Decode(d);
        } else {
          continue;
        }
      } on FormatException {
        continue;
      }
      use(id, data);
    }
  }

  static Iterable<Uint8List> _lines(File file) sync* {
    final source = file.openSync();
    try {
      final line = BytesBuilder(copy: false);
      while (true) {
        final block = source.readSync(_lineBytes);
        if (block.isEmpty) break;
        var start = 0;
        while (true) {
          final end = block.indexOf(_newline, start);
          if (end < 0) break;
          line.add(Uint8List.sublistView(block, start, end));
          yield line.takeBytes();
          start = end + 1;
        }
        line.add(Uint8List.sublistView(block, start));
      }
      yield line.takeBytes();
    } finally {
      source.closeSync();
    }
  }
}
