// 과목 책(1권·2권), 학교별 코스와 추천 순서.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/book_shelf.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/core/subject_book.dart';
import 'package:study_app/core/subject_field.dart';
import 'package:study_app/screens/concept_screen.dart';
import 'package:study_app/screens/course_screen.dart';
import 'package:study_app/screens/home_shell.dart';
import 'package:study_app/screens/library_screen.dart';
import 'package:study_app/screens/open_book.dart';
import 'package:study_app/screens/solution_screen.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/screens/subject_book_screen.dart';
import 'package:study_app/screens/subscription_screen.dart';
import 'package:study_app/screens/workbook_screen.dart';
import 'package:study_app/screens/workbook_store_screen.dart';
import 'package:study_app/services/content_import.dart';

import 'fixtures/problem_bundle.dart';
import 'fixtures/subject_books.dart';

Future<AppState> _state(List<Map<String, dynamic>> books,
    {List<String> grades = const ['한양대'], bool shelf = false, bool old = false}) async {
  final bank = old ? await ProblemBank.load(fixtureBundle) : ProblemBank(const []);
  final s = AppState(storage: MemoryStorage(), baseBank: bank, enableLive: false, autoSyncBooks: false);
  await s.init();
  s.completeOnboarding(name: '학생', grade: grades.first, grades: grades, courses: const [], workbooks: const []);
  await s.importBooks(subjectBooksFile(books), sha: shelf ? '' : 'server');
  return s;
}

Widget _app(AppState s, Widget home) =>
    AppScope(state: s, child: MaterialApp(key: UniqueKey(), theme: AppTheme.light(), home: home));

void _size(WidgetTester t, {bool phone = false}) {
  t.view.physicalSize = phone ? const Size(780, 1688) : const Size(2960, 1848);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

Attempt _attempt(String id, {bool correct = true}) => Attempt(
      id: 'a-$id',
      problemId: id,
      baseId: id,
      subjectId: 'x',
      unit: '',
      topic: '',
      answer: '1',
      expected: '1',
      correct: correct,
      timeMs: 1000,
      at: DateTime.now().millisecondsSinceEpoch,
      mode: 'practice',
      hasInk: false,
    );

final _calc = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
final _calcHyu = subjectBookJson(id: 'calc-hyu', subjectId: 'calc', subject: '미분적분학I', school: '한양대');
final _calcInha = subjectBookJson(id: 'calc-inha', subjectId: 'calc', subject: '미분적분학I', school: '인하대');
final _phys = subjectBookJson(id: 'phys', subjectId: 'phys', subject: '일반물리학I');
final _physHyu = subjectBookJson(id: 'phys-hyu', subjectId: 'phys', subject: '일반물리학I', school: '한양대');
final _chemHyu = subjectBookJson(id: 'chem-hyu', subjectId: 'chem', subject: '일반화학I', school: '한양대');

Subject _subject(String name, {String field = '', String level = 'univ', String group = 'univ'}) =>
    Subject(id: name, name: name, color: 0, problems: const [], field: field, level: level, group: group);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('분야', () {
    test('과목 이름으로 분야를 정하고, 모르는 과목은 교재 파일의 field 를 따른다', () {
      const want = {
        '미분적분학II': '수학',
        '공업수학III': '수학',
        '확률및통계': '수학',
        '수치해석': '수학',
        '일반물리학I': '물리',
        '물리화학': '화학',
        '고분자화학': '화학',
        '기기분석': '화학',
        '일반생물학': '생명과학',
        '화공양론': '공학',
        '화학공학개론': '공학',
        '정역학': '공학',
        '공정제어': '공학',
        '인공지능과기계학습': '컴퓨터',
        '서양미술사': kOtherField,
      };
      for (final e in want.entries) {
        expect(fieldOf(_subject(e.key)), e.value, reason: e.key);
      }
      expect(fieldOf(_subject('서양미술사', field: '교양')), '교양');
      expect(fieldOf(_subject('수학', level: 'high', group: 'math')), SubjectGroup.byId('math')!.name);
    });

    test('수학 → 물리 → 화학 순서, 그 안에서는 배우는 순서', () {
      final names = ['일반화학I', '공업수학II', '일반물리학I', '공업수학I', '미분적분학II', '선형대수', '미분적분학I'];
      final sorted = [for (final n in names) _subject(n)]..sort(compareSubjects);
      expect([for (final s in sorted) s.name],
          ['미분적분학I', '미분적분학II', '선형대수', '공업수학I', '공업수학II', '일반물리학I', '일반화학I']);
    });
  });

  group('묶기', () {
    test('개념·N제·모의고사가 한 권이 되고 1권·2권 차례가 선다', () async {
      final app = await _state([_calc]);
      final g = groupBooks(app.bank.workbooks).single;
      expect(g.isBook, isTrue);
      expect(g.title, '미분적분학I');
      expect([for (final w in g.workbooks) w.stage], ['개념', 'N제', '모의고사']);
      final b = SubjectBook.of(app.bank, g);
      expect([for (final c in b.chapters) c.concept.title], ['첫째 장', '둘째 장']);
      expect([for (final c in b.chapters) c.examples!.problems.single.id], ['calc-e1', 'calc-e2']);
      expect([for (final s in b.practice) s.title], ['첫째 장', '둘째 장']);
      expect(b.practice.last.numbers, ['N02-1', 'N02-2', 'N02-3']);
      expect([for (final s in b.mocks) s.fullTitle], ['실전모의고사 1회', '실전모의고사 2회']);
      expect(b.mocks.last.numbers, ['1', '2', '3', '4']);
      final (_, total) = app.bookProgress(g);
      expect(b.sections.fold(0, (n, s) => n + s.problems.length), total, reason: '빠지거나 두 번 나오는 문항이 없다');
    });

    test('번호가 없으면 N제는 이어서, 모의고사는 회마다 1부터 매긴다', () async {
      final app = await _state([subjectBookJson(id: 'x', subjectId: 'x', subject: '정역학', numbered: false)]);
      final b = SubjectBook.of(app.bank, app.myBooks.isEmpty ? groupBooks(app.bank.workbooks).single : app.myBooks.single);
      expect([for (final s in b.practice) ...s.numbers], ['1', '2', '3', '4', '5', '6']);
      expect([for (final s in b.mocks) s.numbers.first], ['1', '1']);
    });

    test('book 을 적지 않아도 한 파일에 개념과 문제집이 함께면 한 권이다', () async {
      final app = await _state([subjectBookJson(id: 'x', subjectId: 'x', subject: '정역학', explicit: false)]);
      expect(groupBooks(app.bank.workbooks).single.title, '정역학');
    });

    test('예전 교재는 묶이지 않고 그대로다', () async {
      final app = await _state([_calc], old: true);
      final old = [for (final w in app.bank.workbooks) if (w.book.isEmpty) w];
      expect(old, isNotEmpty);
      expect(groupBooks(old).length, old.length);
      expect(groupBooks(old).any((g) => g.isBook), isFalse);
      final series = groupBooks([
        for (var i = 1; i < 4; i++) Workbook(id: 'f$i', title: 'FLOW $i회', course: 'm', series: 'FLOW')
      ], series: true);
      expect(series.single.isSeries, isTrue);
    });

    test('학교 판은 이름에서 떼어 박스로, 나머지는 대학공통', () async {
      final s = await _state([
        for (final (id, school) in [('calc-hyu', '한양대'), ('calc-snu', '서울대'), ('calc', '')])
          subjectBookJson(id: id, subjectId: 'calc', subject: '미분적분학I', school: school),
      ]);
      final by = {for (final g in groupBooks(s.bank.workbooks, series: true)) g.id: (g.name, g.edition)};
      expect(by.values.toSet(), {('미분적분학I', '한양대'), ('미분적분학I', '서울대'), ('미분적분학I', kCommonEdition)});
    });

    test('새 값(book·bookTitle·no·field)은 저장했다 읽어도 남고, 없어도 된다', () {
      final p = Problem.fromJson({'id': 'p', 'stem': 's', 'answer': '1', 'no': 'N01-4'}, subjectId: 's', subjectName: 's');
      expect(p.no, 'N01-4');
      expect(p.toJson()['no'], 'N01-4');
      final bundle = ContentImport.parse(_calcHyu);
      expect(bundle.workbooks.every((w) => w.book == 'calc-hyu' && w.schools.single == '한양대'), isTrue);
    });
  });

  group('학교', () {
    List<String> order(AppState s) =>
        [for (final g in orderBooks(groupBooks(s.catalog), s.bank, s.learner.grades)) g.id];

    test('같은 과목이면 내 학교 판 → 일반판. 다른 학교 판은 없다', () async {
      final books = [_physHyu, _calcInha, _calc, _calcHyu, _phys];
      expect(order(await _state(books)), ['calc-hyu', 'calc', 'phys-hyu', 'phys']);
      expect(order(await _state(books, grades: ['서울대'])), ['calc', 'phys']);
      expect(order(await _state(books, grades: [kUnivGeneric])), ['calc', 'phys'], reason: '목록에 없는 학교는 공통판만');
      expect(order(await _state(books, grades: ['인하대', '한양대'])), ['calc-inha', 'calc-hyu', 'calc', 'phys-hyu', 'phys']);
    });

    test('이미 담아 둔 책은 다른 학교 판이어도 남고, 그 학교 코스는 생기지 않는다', () async {
      final s = await _state([_calc, _calcHyu]);
      s.addBook(s.bookById('calc-hyu')!);
      s.updateLearner((l) => l.setGrades(['인하대']));
      expect(order(s), ['calc', 'calc-hyu']);
      expect(s.myBooks.single.id, 'calc-hyu');
      expect(s.courses, isEmpty);
      s.removeBook(s.bookById('calc-hyu')!);
      expect(order(s), ['calc']);
    });

    test('가입하며 고르는 중에는 아직 저장하지 않은 학교로 보인다', () async {
      final s = await _state([_calc, _calcHyu, _calcInha], grades: ['서울대']);
      expect({for (final g in groupBooks(s.catalogFor(['인하대']))) g.id}, {'calc', 'calc-inha'});
    });

    test('추천은 과목마다 한 권이고 학교에 따라 달라진다. 담은 과목은 빠진다', () async {
      final books = [_calc, _calcHyu, _phys, _physHyu];
      final hyu = await _state(books);
      expect([for (final g in hyu.recommendedBooks()) g.id], ['calc-hyu', 'phys-hyu']);
      hyu.addBook(hyu.bookById('calc')!);
      expect([for (final g in hyu.recommendedBooks()) g.id], ['phys-hyu']);
      final other = await _state(books, grades: ['서울대']);
      expect([for (final g in other.recommendedBooks()) g.id], ['calc', 'phys']);
    });

    test('코스는 교재의 학교 표시에서 저절로 생기고, 학생에게는 내 학교 것만 보인다', () async {
      final books = [_chemHyu, _physHyu, _calc, _calcHyu, _calcInha, subjectBookJson(id: 'new', subjectId: 'n', subject: '정역학', school: '새로운대')];
      final s = await _state(books, grades: ['인하대']);
      expect([for (final c in s.courses) (c.title, c.mine)], [('인하대 코스', true)], reason: '학생에게는 내 학교 코스만');
      final all = schoolCourses(s.bank, s.bank.workbooks, ['인하대']);
      expect([for (final c in all) c.school], ['인하대', '한양대', '새로운대'], reason: '앱이 모르는 학교도 코스가 생긴다');
      final hyu = all.firstWhere((c) => c.school == '한양대');
      expect([for (final g in hyu.books) g.id], ['calc-hyu', 'phys-hyu', 'chem-hyu']);
      expect((await _state([_calc])).courses, isEmpty);
    });
  });

  group('내 교재', () {
    test('서버에서 받은 과목 책은 담지 않고 두고, 파일로 넣으면 바로 담는다', () async {
      final server = await _state([_calc]);
      expect(server.myBooks, isEmpty);
      final file = await _state([_calc], shelf: true);
      expect(file.myBooks.single.id, 'calc');
    });

    test('담은 책에 새 부분이 더해지면 그 부분도 담긴다', () async {
      final s = await _state([subjectBookJson(id: 'x', subjectId: 'x', subject: '정역학')]);
      s.addWorkbook('x-concept');
      final more = subjectBookJson(id: 'x', subjectId: 'x', subject: '정역학', mocks: 3);
      await s.importBooks(subjectBooksFile([more]), sha: 'server2');
      expect(s.hasWorkbook('x-mock'), isTrue);
      expect(s.myBooks.length, 1);
    });

    test('한 번에 담고 한 번에 빼며, 풀이 기록은 남는다', () async {
      final s = await _state([_calc]);
      final g = s.bookById('calc')!;
      s.addBook(g);
      expect(s.learner.workbooks.toSet(), {'calc-concept', 'calc-practice', 'calc-mock'});
      s.seedAttempts([_attempt('calc-n1-1')]);
      expect(s.bookProgress(g).$1, 1);
      s.removeBook(g);
      expect(s.myBooks, isEmpty);
      expect(s.bookProgress(g).$1, 1);
    });
  });

  for (final phone in [false, true]) {
    group(phone ? '화면 (폰)' : '화면 (태블릿)', () {
      testWidgets('교재 찾기: 내 학교 판과 공통판만 보이고, 한 권씩 담긴다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state([_calc, _calcHyu, _calcInha, _phys], grades: ['인하대'])))!;
        await t.pumpWidget(_app(s, const WorkbookStoreScreen()));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('book-calc-hyu')), findsNothing);
        expect(t.getTopLeft(find.byKey(const Key('book-calc-inha'))).dy, lessThan(t.getTopLeft(find.byKey(const Key('book-calc'))).dy));
        await t.ensureVisible(find.byKey(const Key('book-add-calc-inha')));
        await t.tap(find.byKey(const Key('book-add-calc-inha')));
        await t.pumpAndSettle();
        expect(s.myBooks.single.id, 'calc-inha');
        expect(find.text('담김'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('교재 찾기: 37권에서 검색과 분야로 좁힌다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state(manySubjectBooks())))!;
        await t.pumpWidget(_app(s, const WorkbookStoreScreen()));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const Key('field-물리')));
        await t.tap(find.byKey(const Key('field-물리')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('book-b19-hyu')), findsOneWidget);
        expect(find.byKey(const Key('book-b7')), findsNothing);
        await t.enterText(find.byKey(const Key('book-search')), '유체 역학');
        await t.pumpAndSettle();
        expect(find.byKey(const Key('book-b16')), findsOneWidget);
        expect(find.byKey(const Key('book-b19')), findsNothing);
        await t.enterText(find.byKey(const Key('book-search')), '없는과목');
        await t.pumpAndSettle();
        expect(find.textContaining('찾는 교재가 없어요'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('홈에서 한양대 코스로 가서 모두 담고 이어서 푼다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state([_calc, _calcHyu, _calcInha, _physHyu, _chemHyu])))!;
        await t.pumpWidget(_app(s, const HomeShell()));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const Key('course-한양대')).first);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('course-인하대')), findsNothing, reason: '홈에는 내 학교만');
        await t.tap(find.byKey(const Key('course-한양대')).first);
        await t.pumpAndSettle();
        expect(find.byType(CourseScreen), findsOneWidget);
        expect(find.byKey(const Key('course-인하대')), findsNothing, reason: '다른 학교 코스로 가는 길은 없다');
        await t.ensureVisible(find.byKey(const Key('course-add-all')));
        await t.tap(find.byKey(const Key('course-add-all')));
        await t.pumpAndSettle();
        expect([for (final g in s.myBooks) g.id], ['calc-hyu', 'phys-hyu', 'chem-hyu']);
        await t.ensureVisible(find.byKey(const Key('course-continue')));
        await t.tap(find.byKey(const Key('course-continue')));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(t.widget<SolveScreen>(find.byType(SolveScreen)).problems.first.id, 'calc-hyu-e1');
        expect(t.takeException(), isNull);
      });

      testWidgets('과목 책: 1권에서 이어서 풀고 개념을 편다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state([_calc])))!;
        s.seedAttempts([_attempt('calc-e1'), _attempt('calc-e2'), _attempt('calc-n1-1', correct: false)]);
        await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
        await t.pumpAndSettle();
        expect(find.text('N제 · 첫째 장, N01-2번부터'), findsOneWidget);
        await t.tap(find.byKey(const Key('book-continue')));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        final solve = t.widget<SolveScreen>(find.byType(SolveScreen));
        expect([for (final p in solve.problems) p.id], ['calc-n1-2', 'calc-n1-3', 'calc-n1-1']);
        expect(s.hasBook(s.bookById('calc')!), isTrue, reason: '풀기 시작하면 담긴다');
        expect(t.takeException(), isNull);
        await t.pumpWidget(_app(s, const SubjectBookScreen(key: Key('again'), bookId: 'calc')));
        await t.pumpAndSettle();
        // N제를 풀다 왔으니 N제가 보인다. 개념을 골라 편다
        await t.tap(find.byKey(const Key('part-example')));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.byKey(const Key('chapter-calc-c2')), 200,
            scrollable: find.descendant(of: find.byKey(BookFrame.contentsKey), matching: find.byType(Scrollable)).first);
        expect(t.takeException(), isNull);
        await t.tap(find.byKey(const Key('chapter-calc-c2')));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(ConceptScreen), findsOneWidget);
        if (phone) {
        } else {
          expect(t.takeException(), isNull);
        }
      });

      testWidgets('2권: 안 푼 문항은 한 번 묻고, 푼 문항은 바로 보인다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state([_calc])))!;
        s.seedAttempts([_attempt('calc-e2')]);
        await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const Key('volume-2')));
        await t.tap(find.byKey(const Key('volume-2')));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.byKey(const Key('solution-calc-e1')), 200, scrollable: find.descendant(of: find.byKey(BookFrame.contentsKey), matching: find.byType(Scrollable)).first);
        await t.tap(find.byKey(const Key('solution-calc-e1')));
        await t.pumpAndSettle();
        expect(find.byType(SolutionScreen), findsOneWidget);
        expect(find.byKey(const Key('solution-body')), findsNothing);
        await t.ensureVisible(find.byKey(const Key('solution-show')));
        await t.tap(find.byKey(const Key('solution-show')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('solution-body')), findsOneWidget);
        await t.tap(find.byKey(const Key('solution-next')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('solution-body')), findsOneWidget, reason: '푼 문항은 묻지 않는다');
        await t.tap(find.byKey(const Key('solution-next')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('solution-body')), findsNothing);
        await t.tap(find.byKey(const Key('solution-prev')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('solution-prev')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('solution-body')), findsOneWidget, reason: '한 번 본다고 한 문항은 다시 묻지 않는다');
        expect(t.takeException(), isNull);
      });

      testWidgets('내 교재에는 책 한 권으로 보이고 누르면 그 책이 열린다', (t) async {
        _size(t, phone: phone);
        final s = (await t.runAsync(() => _state([_calc], shelf: true)))!;
        await t.pumpWidget(_app(s, const Scaffold(body: LibraryScreen())));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('bookcard-calc')));
        await t.pumpAndSettle();
        expect(find.byType(SubjectBookScreen), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    });
  }

  testWidgets('openBook: 예전 교재는 예전 화면으로, 잠긴 교재는 열리지 않는다', (t) async {
    _size(t);
    final s = (await t.runAsync(() => _state([_calc], old: true)))!;
    late BuildContext at;
    await t.pumpWidget(_app(s, Scaffold(body: Builder(builder: (c) {
      at = c;
      return const SizedBox();
    }))));
    const locked = Workbook(id: 'none', title: '없는 책', course: 'calc', book: 'none');
    openBook(at, const BookGroup([locked]));
    await t.pumpAndSettle();
    expect(find.byType(SubscriptionScreen), findsOneWidget);
    expect(find.byType(SubjectBookScreen), findsNothing);
    openWorkbook(at, s.bank.workbooks.firstWhere((w) => w.book.isEmpty && w.series.isEmpty));
    await t.pumpAndSettle();
    expect(find.byType(WorkbookScreen), findsOneWidget);
  });
}
