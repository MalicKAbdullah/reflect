import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:reflect/src/core/di.dart';
import 'package:reflect/src/core/router/app_router.dart';
import 'package:reflect/src/features/attachments/widgets/photo_thumbnail.dart';
import 'package:reflect/src/features/entries/screens/entry_editor_screen.dart';

import '../support/app_harness.dart';

final _body = find.widgetWithText(TextField, 'What is on your mind?');
final _title = find.widgetWithText(TextField, 'Title (optional)');

void main() {
  Future<AppHarness> openNew(WidgetTester tester) async {
    final app = AppHarness(tester);
    await app.start();
    await app.open(AppRoutes.newEntry);
    return app;
  }

  Future<AppHarness> openSaved(
    WidgetTester tester, {
    List<String> photoIds = const [],
  }) async {
    final app = AppHarness(tester);
    await app.start(
      entries: [
        entry(
          'a',
          title: 'Morning',
          body: 'Walked',
          mood: 4,
          tags: ['walk'],
          photoIds: photoIds,
          at: DateTime(2026, 6, 1, 8, 30),
        ),
      ],
    );
    for (final id in photoIds) {
      await app.photos.write(id, app.journal.bytes!);
    }
    await app.open(AppRoutes.editEntry('a'));
    return app;
  }

  Future<void> save(AppHarness app) => app.tap(find.byTooltip('Save'));

  testWidgets('a new entry is saved with everything that was chosen',
      (tester) async {
    final app = await openNew(tester);
    await tester.enterText(_title, '  Good day  ');
    await tester.enterText(_body, '  Sun out  ');
    await app.tapText('Great');
    await app.tapText('grateful');
    await app.tapText('custom');
    await tester.enterText(find.byType(TextField).last, '  Garden ');
    await app.tapText('Add');
    await save(app);

    final stored = (await app.stored()).single;
    expect(stored.title, 'Good day');
    expect(stored.body, 'Sun out');
    expect(stored.mood, 5);
    expect(stored.tags, ['grateful', 'garden']);
    expect(stored.createdAt, testNow);
    expect(app.container.read(draftsProvider)['new'], isNull);
    expect(find.byType(EntryEditorScreen), findsNothing);
  });

  testWidgets('a date chosen for an entry never written is not kept',
      (tester) async {
    final app = await openNew(tester);
    final today = DateFormat.yMMMEd().format(testNow);
    await app.tapText(today);
    await app.tapText(testNow.day == 1 ? '2' : '1');
    await app.tapText('OK');
    expect(find.text(today), findsNothing);
    await app.tap(find.byTooltip('Back'));

    expect(app.container.read(draftsProvider)['new'], isNull);
    await app.open(AppRoutes.newEntry);
    expect(find.text(today), findsOneWidget);
  });

  testWidgets('an empty entry is not saved', (tester) async {
    final app = await openNew(tester);
    await tester.enterText(_body, '   ');
    await save(app);
    expect(find.text('Write something first'), findsOneWidget);
    expect(app.entries, isEmpty);
  });

  testWidgets('tapping save twice saves once and leaves one screen',
      (tester) async {
    final app = await openSaved(tester);
    await app.go(AppRoutes.timeline);
    await app.open(AppRoutes.viewEntry('a'));
    await app.open(AppRoutes.newEntry);
    await tester.enterText(_body, 'Once');
    final disk = Completer<void>();
    app.journal.hold = disk.future;
    await app.tap(find.byTooltip('Save'));
    await app.tap(find.byTooltip('Save'));
    disk.complete();
    await app.settle();

    expect((await app.stored()).where((e) => e.body == 'Once'), hasLength(1));
    // Back on the entry that was open, not past it.
    expect(find.byTooltip('Edit'), findsOneWidget);
  });

  testWidgets('an edit keeps what it does not change', (tester) async {
    final app = await openSaved(tester, photoIds: ['p1']);
    await tester.enterText(_body, 'Walked far');
    await save(app);

    final stored = (await app.stored()).single;
    expect(stored.body, 'Walked far');
    expect(stored.title, 'Morning');
    expect(stored.mood, 4);
    expect(stored.tags, ['walk']);
    expect(stored.photoIds, ['p1']);
    expect(stored.createdAt, DateTime(2026, 6, 1, 8, 30));
    expect(stored.updatedAt, testNow);
  });

  testWidgets(
      'leaving without saving keeps the entry and a draft, which '
      'survives a lock', (tester) async {
    final app = await openSaved(tester);
    await tester.enterText(_body, 'Half changed');
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(find.text('Draft saved'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await app.settle();
    app.session.lock();
    await app.settle();
    await app.unlock(testPin);

    expect((await app.stored()).single.body, 'Walked');
    await app.open(AppRoutes.editEntry('a'));
    expect(find.text('Half changed'), findsOneWidget);
  });

  testWidgets('undoing a change leaves no draft', (tester) async {
    final app = await openSaved(tester);
    await tester.enterText(_body, 'Walked!');
    await tester.enterText(_body, 'Walked');
    expect(app.container.read(draftsProvider)['a'], isNull);
  });

  testWidgets('delete asks first', (tester) async {
    final app = await openSaved(tester, photoIds: ['p1']);
    await app.tap(find.byTooltip('Delete'));
    await app.tapText('Cancel');
    expect(await app.stored(), hasLength(1));

    await app.tap(find.byTooltip('Delete'));
    await app.tapText('Delete');
    expect(await app.stored(), isEmpty);
    expect(app.photos.files, isEmpty);
    expect(find.byType(EntryEditorScreen), findsNothing);
  });

  testWidgets('a removed photo is deleted only once the edit is saved',
      (tester) async {
    final app = await openSaved(tester, photoIds: ['p1']);
    await app.tap(find.byIcon(Icons.close_rounded));
    expect(app.photos.files, contains('p1'));
    await save(app);
    expect((await app.stored()).single.photoIds, isEmpty);
    expect(app.photos.files, isEmpty);
  });

  testWidgets(
      'a photo from the gallery is saved with the entry, and one '
      'taken off again is deleted at once', (tester) async {
    final app = await openNew(tester);
    Future<void> addPhoto() async {
      // The picker hands over a copy each time, which the import removes.
      app.photoPicker.file = (File('${app.dir.path}/photo.png')
            ..writeAsBytesSync(img.encodePng(img.Image(width: 4, height: 4))))
          .path;
      final had = app.photos.files.length;
      await app.tap(find.byIcon(Icons.add_photo_alternate_outlined));
      await app.tapText('Choose from gallery');
      await app.settleUntil(() => app.photos.files.length > had);
    }

    await addPhoto();
    expect(find.byType(PhotoThumbnail), findsOneWidget);
    await app.tap(find.byIcon(Icons.close_rounded));
    expect(app.photos.files, isEmpty);

    await addPhoto();
    await tester.enterText(_body, 'With a picture');
    await save(app);
    expect((await app.stored()).single.photoIds, app.photos.files.keys);
  });

  testWidgets(
      'the day and time of an entry can be changed, not to a day to '
      'come', (tester) async {
    final app = await openNew(tester);
    await app.tap(find.byTooltip('Change date'));
    final picker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    expect(picker.lastDate, DateUtils.dateOnly(testNow));
    await app.tapText('1');
    await app.tapText('OK');
    await app.tap(find.byTooltip('Change time'));
    await app.tapText('AM');
    await app.tapText('OK');
    await tester.enterText(_body, 'Back then');
    await save(app);
    expect((await app.stored()).single.createdAt, DateTime(2026, 7, 1));
  });

  testWidgets('a chosen day is shown, and cancelling a picker changes nothing',
      (tester) async {
    final app = await openSaved(tester);
    await app.tap(find.byTooltip('Change date'));
    await app.tapText('Cancel');
    await app.tap(find.byTooltip('Change time'));
    await app.tapText('Cancel');
    expect(
      find.text(DateFormat.yMMMEd().format(DateTime(2026, 6, 1))),
      findsOneWidget,
    );
    expect(app.container.read(draftsProvider)['a'], isNull);
  });

  group('formatting', () {
    String text(WidgetTester tester) =>
        tester.widget<TextField>(_body).controller!.text;

    for (final (tooltip, result) in [
      ('Heading', '## '),
      ('Bulleted list', '- '),
      ('Quote', '> '),
      ('Bold', '****'),
      ('Italic', '**'),
    ]) {
      testWidgets('$tooltip works on a body not typed in yet', (tester) async {
        final app = await openNew(tester);
        await app.tap(find.byTooltip(tooltip));
        expect(tester.takeException(), isNull);
        expect(text(tester), result);
      });
    }

    testWidgets('marks the selection, and the line the cursor is on',
        (tester) async {
      final app = await openNew(tester);
      await tester.enterText(_body, 'one\ntwo words');
      final controller = tester.widget<TextField>(_body).controller!;
      controller.selection =
          const TextSelection(baseOffset: 4, extentOffset: 7);
      await app.tap(find.byTooltip('Bold'));
      expect(text(tester), 'one\n**two** words');
      await app.tap(find.byTooltip('Bulleted list'));
      expect(text(tester), 'one\n- **two** words');
      controller.selection = const TextSelection.collapsed(offset: 0);
      await app.tap(find.byTooltip('Heading'));
      expect(text(tester), '## one\n- **two** words');
    });

    testWidgets('the preview shows the Markdown as it will read',
        (tester) async {
      final app = await openNew(tester);
      await app.tap(find.byTooltip('Preview'));
      expect(find.text('Nothing to preview yet.'), findsOneWidget);
      await app.tap(find.byTooltip('Edit'));
      await tester.enterText(_body, '## A heading');
      await app.tap(find.byTooltip('Preview'));
      expect(find.text('A heading', findRichText: true), findsOneWidget);
    });
  });
}
