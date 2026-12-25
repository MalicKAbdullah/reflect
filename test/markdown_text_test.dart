import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/features/entries/services/markdown_text.dart';

void main() {
  test('previews keep the words and drop the marks', () {
    expect(
      MarkdownText.plain('# Morning\n\nA **good** _day_ with [Sam](http://x).'),
      'Morning A good day with Sam.',
    );
    expect(MarkdownText.plain('- [x] walk\n- [ ] read\n\n> calm'),
        'walk read calm');
    expect(MarkdownText.plain('1. one\n2. `two`\n\n---\n'), 'one two');
    expect(MarkdownText.plain('fish &amp; chips  \n2 * 3 < 7'),
        'fish & chips 2 * 3 < 7');
    expect(MarkdownText.plain(''), '');
  });
}
