import 'dart:convert';

import 'package:markdown/markdown.dart' as md;
import 'package:reflect/src/features/entries/models/journal_entry.dart';

/// The words of an entry without its Markdown marks, on one line, for
/// previews that have no room for formatting.
abstract final class MarkdownText {
  /// Entries never change once made, and lists ask again on every rebuild.
  static final Expando<String> _previews = Expando();

  static String preview(JournalEntry entry) =>
      _previews[entry] ??= plain(entry.body);

  static String plain(String source) {
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parseLines(const LineSplitter().convert(source));
    final words = StringBuffer();
    _write(nodes, words);
    return words.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static void _write(List<md.Node> nodes, StringBuffer out) {
    for (final node in nodes) {
      switch (node) {
        case md.Element(tag: 'br'):
          out.write(' ');
        case md.Element(tag: 'img', :final attributes):
          out.write(attributes['alt'] ?? '');
        case md.Element(:final tag, :final children):
          if (children != null) _write(children, out);
          if (!_inline.contains(tag)) out.write(' ');
        default:
          out.write(unescape(node.textContent));
      }
    }
  }

  static const Set<String> _inline = {'a', 'code', 'del', 'em', 'strong'};

  /// The parser leaves the entities a writer typed as they are.
  static String unescape(String text) {
    if (!text.contains('&')) return text;
    return text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");
  }
}
