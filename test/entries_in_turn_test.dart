import 'package:flutter_test/flutter_test.dart';
import 'package:reflect/src/features/entries/providers/entries_providers.dart';

import 'support/app_harness.dart';

void main() {
  testWidgets('changes made before the last one is on disk are all kept',
      (tester) async {
    final app = AppHarness(tester);
    await app.start(
      entries: [
        entry('a', title: 'First', tags: ['work']),
        entry('b', title: 'Second'),
      ],
    );
    final journal = app.container.read(entriesProvider.notifier);
    var done = false;
    Future.wait([
      journal.addEntry(body: 'one', mood: 3),
      journal.addEntry(body: 'two', mood: 3),
      journal.deleteEntry('b'),
      journal.renameTag('work', 'office'),
    ]).then((_) => done = true).ignore();
    await app.settleUntil(() => done);

    final stored = await app.stored();
    expect(stored.map((e) => e.body), containsAll(['one', 'two']));
    expect(stored.map((e) => e.id), isNot(contains('b')));
    expect(stored.singleWhere((e) => e.id == 'a').tags, ['office']);
    expect(app.entries.length, stored.length);
  });
}
