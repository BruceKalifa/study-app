// 코스·과목 책 화면 그림: SHOTS=1 flutter test test/subject_book_shots_test.dart → ci-out/shots/
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/book_shelf.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/core/subject_book.dart';
import 'package:study_app/screens/course_screen.dart';
import 'package:study_app/screens/home_shell.dart';
import 'package:study_app/screens/library_screen.dart';
import 'package:study_app/screens/solution_screen.dart';
import 'package:study_app/screens/subject_book_screen.dart';
import 'package:study_app/screens/workbook_store_screen.dart';

import 'fixtures/subject_books.dart';

final _boundary = GlobalKey();

Future<void> _fonts() async {
  for (final f in json.decode(await rootBundle.loadString('FontManifest.json')) as List) {
    final loader = FontLoader((f as Map)['family'] as String);
    for (final font in f['fonts'] as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

Future<AppState> _state(List<String> grades) async {
  final s = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
  await s.init();
  await s.renameProfile('선주');
  s.completeOnboarding(name: '선주', grade: grades.first, grades: grades, courses: const [], workbooks: const []);
  await s.importBooks(subjectBooksFile(manySubjectBooks()), sha: 'server');
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('코스·과목 책 화면 그림', (t) async {
    await t.runAsync(_fonts);
    final s = (await t.runAsync(() => _state(['한양대'])))!;
    final other = (await t.runAsync(() => _state(['서울대'])))!;
    const calc = 'b7-hyu';
    for (final id in [calc, 'b19-hyu', 'b15']) {
      s.addBook(s.bookById(id)!);
    }
    for (final c in ['$calc-c1', '$calc-c2', '$calc-c3']) {
      s.setConceptRead(c, true);
    }
    final book = SubjectBook.of(s.bank, s.bookById(calc)!);
    final done = [
      for (final c in book.chapters) ...c.examples!.problems,
      for (final x in book.practice.take(3)) ...x.problems,
      ...book.practice[3].problems.take(2),
    ];
    s.seedAttempts([
      for (final (i, p) in done.indexed)
        Attempt(
          id: 'a$i', problemId: p.id, baseId: p.id, subjectId: p.subjectId, unit: p.unit, topic: p.topic,
          answer: p.answer, expected: p.answer, correct: i % 5 != 3, timeMs: 60000,
          at: DateTime.now().millisecondsSinceEpoch - i * 900000, mode: 'practice', hasInk: false),
    ]);

    Future<void> shot(String name, AppState st, Widget home, {Future<void> Function()? then}) async {
      for (final (suffix, size) in [('태블릿', const Size(2960, 1848)), ('폰', const Size(780, 1688))]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 2;
        await t.pumpWidget(RepaintBoundary(
          key: _boundary,
          child: AppScope(
              state: st,
              child: MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: home)),
        ));
        await t.pumpAndSettle();
        await then?.call();
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$name $suffix 넘침');
        await t.runAsync(() async {
          final img = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory('ci-out/shots')..createSync(recursive: true);
          File('${dir.path}/${name}_$suffix.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }

    Future<void> tap(String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(key)));
    }

    addTearDown(t.view.reset);
    await shot('01_홈', s, const HomeShell());
    await shot('02_교재찾기_한양대', s, const WorkbookStoreScreen());
    await shot('03_교재찾기_다른학교', other, const WorkbookStoreScreen());
    await shot('04_교재찾기_분야', s, const WorkbookStoreScreen(), then: () => tap('field-물리'));
    await shot('05_한양대코스', s, const CourseScreen(school: '한양대'));
    await shot('06_과목책_1권', s, const SubjectBookScreen(bookId: calc));
    await shot('07_과목책_1권_N제', s, const SubjectBookScreen(bookId: calc), then: () async {
      await t.drag(find.descendant(of: find.byKey(BookFrame.contentsKey), matching: find.byType(Scrollable)).first, const Offset(0, -620));
    });
    await shot('08_과목책_2권', s, const SubjectBookScreen(bookId: calc), then: () => tap('volume-2'));
    await shot('09_해설', s, SolutionScreen(book: book, section: book.practice.first, index: 1));
    await shot('10_해설_안푼문항', s, SolutionScreen(book: book, section: book.mocks.first, index: 0));
    await shot('11_내교재', s, const Scaffold(body: LibraryScreen()));
  }, skip: Platform.environment['SHOTS'] != '1');
}
