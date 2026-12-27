// 읽는 화면: 접고 펴도 보던 쪽과 필기가 그대로인지, 필기 도구 자리, 예제만 모아 풀기. (내용은 모두 지어낸 것)
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/book_shelf.dart';
import 'package:study_app/app/layout.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/core/subject_book.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_rail.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/concept_book_screen.dart';
import 'package:study_app/screens/concept_screen.dart';
import 'package:study_app/screens/scratch_screen.dart';
import 'package:study_app/screens/solution_screen.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/screens/subject_book_screen.dart';

import 'fixtures/subject_books.dart';

class _Gray implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt) async {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint()..color = const Color(0xFFCCCCCC));
    return rec.endRecording().toImageSync(8, 8);
  }
}

const _foldedTall = Size(369, 905), _foldedWide = Size(905, 369);
const _openTall = Size(707, 823), _openWide = Size(823, 707), _tablet = Size(1480, 924);

Future<AppState> _state([List<Map<String, dynamic>> books = const [], Storage? box]) async {
  final s =
      AppState(storage: box ?? MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
  await s.init();
  s.completeOnboarding(name: '학생', grade: '한양대', grades: const ['한양대'], courses: const [], workbooks: const []);
  if (books.isNotEmpty) await s.importBooks(subjectBooksFile(books), sha: 'server');
  return s;
}

Widget _app(AppState s, Widget home) =>
    AppScope(state: s, child: MaterialApp(key: UniqueKey(), theme: AppTheme.light(), home: home));

void _size(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Attempt _attempt(String id, {bool correct = true}) => Attempt(
      id: 'a-$id',
      problemId: id,
      baseId: id,
      subjectId: 'calc',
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

final _concepts = [
  for (var c = 0; c < 2; c++)
    Concept.fromJson({
      'id': 'c$c',
      'title': '개념 $c',
      'body': '',
      'pdf': {
        'doc': 'd',
        'pages': [c * 2 + 3, c * 2 + 4],
        'sizes': [
          [595.28, 841.89],
          [595.28, 841.89]
        ],
      },
    }),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('개념책', () {
    setUp(() => PdfRasterizer.current = _Gray());
    tearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    InkController ink(WidgetTester t) => t.widget<InkCanvas>(find.byType(InkCanvas)).controller;

    testWidgets('접고 펴도 보던 쪽과 필기 자리가 그대로다', (t) async {
      _size(t, _foldedTall);
      final s = (await t.runAsync(_state))!;
      await t.pumpWidget(_app(s, ConceptBookScreen(concepts: _concepts)));
      await _settle(t);
      await t.tap(find.byTooltip('다음 쪽'));
      await _settle(t);
      expect(find.text('4쪽'), findsOneWidget);
      ink(t)
        ..pointerDown(const Offset(620, 410), .5)
        ..pointerMove(const Offset(700, 450), .5)
        ..pointerUp();
      final id = ink(t).strokes.single.id;
      List<double> xy() {
        final p = ink(t).strokes.singleWhere((x) => x.id == id).points;
        return [p.first.x, p.first.y, p.last.x, p.last.y];
      }

      final was = xy();
      void same(Size size) {
        for (final (i, v) in xy().indexed) {
          expect(v, closeTo(was[i], .01), reason: '$size');
        }
      }

      // 저장이 되기 전에 바로 접고 펴도 잃지 않는다
      for (final size in const [_openWide, _openTall, _foldedWide, _foldedTall]) {
        t.view.physicalSize = size;
        await _settle(t);
        expect(find.text('4쪽'), findsOneWidget, reason: '$size');
        same(size);
        expect(t.takeException(), isNull, reason: '$size');
      }
      // 두 쪽을 펼치는 태블릿에서는 오른쪽 쪽의 같은 자리에, 돌아오면 보던 4쪽으로
      t.view.physicalSize = _tablet;
      await _settle(t);
      expect(find.text('3–4쪽'), findsOneWidget);
      expect(xy().first, greaterThan(500));
      t.view.physicalSize = _foldedTall;
      await _settle(t);
      expect(find.text('4쪽'), findsOneWidget);
      same(_foldedTall);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('목차 서랍이 좁은 화면을 넘지 않는다', (t) async {
      _size(t, _foldedTall);
      final s = (await t.runAsync(_state))!;
      await t.pumpWidget(_app(s, ConceptBookScreen(concepts: _concepts)));
      await _settle(t);
      await t.tap(find.byKey(const Key('book-toc')));
      await _settle(t);
      expect(t.getSize(find.byType(Drawer)).width, lessThan(_foldedTall.width - 40));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    for (final (name, screen) in [
      ('개념책', () => ConceptBookScreen(concepts: _concepts)),
      ('개념', () => ConceptScreen(concepts: [Concept.fromJson({'id': 'x', 'title': '글 개념', 'body': '본문'})], index: 0)),
      ('연습장', () => const Scaffold(body: ScratchScreen())),
    ]) {
      testWidgets('$name: 도구 바는 풀이 화면과 같은 자리에 있고 종이를 가리지 않는다', (t) async {
        _size(t, _foldedTall);
        final s = (await t.runAsync(_state))!;
        await t.pumpWidget(_app(s, screen()));
        for (final size in const [_foldedTall, _foldedWide, _openTall, _openWide, _tablet]) {
          t.view.physicalSize = size;
          await _settle(t);
          final tools = t.widget<InkSideTools>(find.byType(InkSideTools));
          expect(tools.axis, AppLayout(size).penTools, reason: '$size');
          final paper = t.getRect(find.byType(InkCanvas));
          final pen = t.getRect(find.byKey(const Key('rail-pen')));
          expect(paper.overlaps(pen), isFalse, reason: '$size');
          if (tools.axis == Axis.vertical) expect(pen.right, closeTo(size.width, 1), reason: '$size');
          final next = find.byTooltip('다음 쪽');
          if (next.evaluate().isNotEmpty) {
            expect(t.getRect(next).overlaps(pen), isFalse, reason: '$size');
            expect(t.getRect(next).overlaps(t.getRect(find.byKey(const Key('rail-more')))), isFalse, reason: '$size');
          }
          expect(t.takeException(), isNull, reason: '$size');
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
      });
    }
  });

  group('푼 표시', () {
    final calc = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
    Finder mark(String id, IconData icon, Color color) => find.descendant(
        of: find.byKey(Key('problem-$id')),
        matching: find.byWidgetPredicate((w) => w is Icon && w.icon == icon && w.color == color));
    void check({required bool solved}) {
      final n = solved ? findsOneWidget : findsNothing;
      expect(mark('calc-n1-1', Icons.check_rounded, AppColors.correct), n);
      expect(mark('calc-n1-2', Icons.close_rounded, AppColors.wrong), n);
      expect(find.descendant(of: find.byKey(const Key('problem-calc-n1-3')), matching: find.byType(Icon)), findsNothing);
    }

    Future<void> show(WidgetTester t, String id) async {
      final list = find.descendant(of: find.byKey(BookFrame.contentsKey), matching: find.byType(Scrollable)).first;
      await t.tap(find.byKey(const Key('part-practice')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const Key('section-N제 · 첫째 장')), 200, scrollable: list);
      await t.pumpAndSettle();
      if (find.byKey(Key('problem-$id')).evaluate().isEmpty) {
        await t.tap(find.byKey(const Key('section-N제 · 첫째 장')));
        await t.pumpAndSettle();
      }
      await t.scrollUntilVisible(find.byKey(Key('problem-$id')), 200, scrollable: list);
      await t.pumpAndSettle();
    }

    Future<void> answer(WidgetTester t, AppState s, String id, bool correct) async {
      final p = s.problem(id)!;
      await t.runAsync(() => s.record(p,
          answer: correct ? p.answer : '0', expected: p.answer, correct: correct, timeMs: 1000, mode: 'practice'));
    }

    testWidgets('풀고 돌아오면 다시 열지 않아도 맞음은 초록 체크, 틀림은 빨강 X', (t) async {
      _size(t, _foldedTall);
      final s = (await t.runAsync(() => _state([calc])))!;
      await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      await show(t, 'calc-n1-3');
      check(solved: false);
      // 묶음 이름에서 잰 자리 (머리 부분은 "틀린 문항 다시 풀기" 가 생기면 길어진다)
      Offset at() =>
          t.getTopLeft(find.byKey(const Key('problem-calc-n1-3'))) -
          t.getTopLeft(find.byKey(const Key('section-N제 · 첫째 장')));
      final before = at();
      await t.tap(find.byKey(const Key('problem-calc-n1-1')));
      await _settle(t);
      expect(find.byType(SolveScreen), findsOneWidget);
      // 예제까지 다 풀면 이 묶음이 "지금 풀 묶음" 으로 바뀐다. 그래도 펼친 채로 있어야 한다
      for (final id in ['calc-e1', 'calc-e2', 'calc-n1-1']) {
        await answer(t, s, id, true);
      }
      await answer(t, s, 'calc-n1-2', false);
      Navigator.of(t.element(find.byType(SolveScreen))).pop();
      await _settle(t);
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(SolveScreen), findsNothing);
      check(solved: true);
      expect(at(), before, reason: '표시가 생겨도 줄이 밀리지 않는다');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('앱을 다시 켜도 푼 표시가 남는다', (t) async {
      _size(t, _foldedTall);
      final box = MemoryStorage();
      final s = (await t.runAsync(() async {
        final a = await _state([calc], box);
        for (final (id, ok) in [('calc-n1-1', true), ('calc-n1-2', false)]) {
          final p = a.problem(id)!;
          await a.record(p, answer: '0', expected: p.answer, correct: ok, timeMs: 1000, mode: 'practice');
        }
        await a.saveNow();
        a.dispose();
        final b =
            AppState(storage: box, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
        await b.init();
        return b;
      }))!;
      await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      await show(t, 'calc-n1-3');
      check(solved: true);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });
  });

  group('갈래 고르기', () {
    final calc = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
    Finder part(String name) => find.byKey(Key('part-$name'));

    Future<AppState> open(WidgetTester t, {Map<String, dynamic>? json, Size size = _foldedTall}) async {
      _size(t, size);
      final s = (await t.runAsync(() => _state([json ?? calc])))!;
      await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      return s;
    }

    Map<String, dynamic> without(List<String> parts) {
      final json = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
      (json['workbooks'] as List).removeWhere((w) => parts.contains((w as Map)['id']));
      return json;
    }

    Future<List<String>> solving(WidgetTester t, String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.tap(find.byKey(Key(key)));
      await _settle(t);
      return [for (final p in t.widget<SolveScreen>(find.byType(SolveScreen)).problems) p.id];
    }

    Future<void> back(WidgetTester t) async {
      Navigator.of(t.element(find.byType(SolveScreen))).pop();
      await _settle(t);
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> close(WidgetTester t) async {
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    }

    for (final size in const [_foldedTall, _foldedWide, _openTall, _openWide, _tablet]) {
      testWidgets('고르는 줄이 첫 화면에 보인다 ${size.width.toInt()}x${size.height.toInt()}', (t) async {
        await open(t, size: size);
        for (final p in ['example', 'practice', 'mock']) {
          final r = t.getRect(part(p));
          expect(r.bottom, lessThan(size.height * .8), reason: p);
          expect(r.right, lessThanOrEqualTo(size.width), reason: p);
          expect(r.height, greaterThanOrEqualTo(44), reason: p);
          expect(part(p).hitTestable(), findsOneWidget, reason: p);
        }
        await close(t);
      });
    }

    testWidgets('개념 · N제 · 실전모의고사를 골라 들어가 푼다', (t) async {
      await open(t);
      // 처음이면 개념: 장 목록만
      expect(find.byKey(const Key('chapter-calc-c1')), findsOneWidget);
      expect(find.byKey(const Key('section-N제 · 첫째 장')), findsNothing);
      expect(await solving(t, 'examples-calc-c2'), ['calc-e2']);
      await back(t);

      await t.tap(part('practice'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chapter-calc-c1')), findsNothing);
      expect(find.byKey(const Key('section-N제 · 둘째 장')), findsOneWidget);
      expect(await solving(t, 'practice-all'),
          ['calc-n1-1', 'calc-n1-2', 'calc-n1-3', 'calc-n2-1', 'calc-n2-2', 'calc-n2-3']);
      await back(t);
      expect(await solving(t, 'solve-N제 · 첫째 장'), ['calc-n1-1', 'calc-n1-2', 'calc-n1-3']);
      await back(t);

      await t.tap(part('mock'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('section-N제 · 첫째 장')), findsNothing);
      expect(find.byKey(const Key('section-실전모의고사 2회')), findsOneWidget);
      expect(await solving(t, 'exam-실전모의고사 1회'), hasLength(4));
      expect(t.widget<SolveScreen>(find.byType(SolveScreen)).mode, 'exam');
      await close(t);
    });

    testWidgets('N제 전체 이어서 풀기는 안 푼 문항부터', (t) async {
      final s = await open(t);
      s.seedAttempts([for (var k = 1; k <= 3; k++) _attempt('calc-n1-$k'), _attempt('calc-n2-1')]);
      await t.tap(part('practice'));
      await t.pumpAndSettle();
      expect(find.descendant(of: part('practice'), matching: find.text('4 / 6')), findsOneWidget);
      expect((await solving(t, 'practice-all')).first, 'calc-n2-2');
      await close(t);
    });

    testWidgets('교재에 없는 갈래는 보이지 않고, 하나뿐이면 고르는 줄이 없다', (t) async {
      await open(t, json: without(['calc-mock']));
      expect(part('example'), findsOneWidget);
      expect(part('practice'), findsOneWidget);
      expect(part('mock'), findsNothing);
      await close(t);
      await open(t, json: without(['calc-mock', 'calc-concept']));
      for (final p in ['example', 'practice', 'mock']) {
        expect(part(p), findsNothing, reason: p);
      }
      expect(find.byKey(const Key('section-N제 · 첫째 장')), findsOneWidget);
      await close(t);
    });

    testWidgets('마지막에 고른 갈래를 교재마다 기억한다 (앱을 다시 켜도)', (t) async {
      _size(t, _foldedTall);
      final box = MemoryStorage();
      final phys = subjectBookJson(id: 'phys', subjectId: 'phys', subject: '일반물리학I');
      final a = (await t.runAsync(() => _state([calc, phys], box)))!;
      await t.pumpWidget(_app(a, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      await t.tap(part('mock'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      final b = (await t.runAsync(() async {
        await a.saveNow();
        a.dispose();
        final b = AppState(storage: box, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
        await b.init();
        return b;
      }))!;
      await t.pumpWidget(_app(b, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('section-실전모의고사 1회')), findsOneWidget);
      await t.pumpWidget(_app(b, const SubjectBookScreen(bookId: 'phys')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chapter-phys-c1')), findsOneWidget, reason: '다른 교재는 처음 그대로 개념');
      await close(t);
    });

    testWidgets('해설도 같은 줄에서 고르고, 번호를 누르면 그 해설로 간다', (t) async {
      final s = await open(t);
      s.seedAttempts([_attempt('calc-n1-1'), _attempt('calc-n1-2', correct: false)]);
      await t.tap(find.byKey(const Key('volume-2')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('solution-calc-e1')), findsOneWidget, reason: '처음은 예제 해설');
      await t.tap(part('practice'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('solution-calc-e1')), findsNothing);
      Finder icon(String id, IconData i) =>
          find.descendant(of: find.byKey(Key('solution-calc-$id')), matching: find.byIcon(i));
      expect(icon('n1-1', Icons.check_rounded), findsOneWidget);
      expect(icon('n1-2', Icons.close_rounded), findsOneWidget);
      await t.tap(part('mock'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('solution-calc-m1-3')));
      await t.tap(find.byKey(const Key('solution-calc-m1-3')));
      await t.pumpAndSettle();
      final to = t.widget<SolutionScreen>(find.byType(SolutionScreen));
      expect((to.section.fullTitle, to.index), ('실전모의고사 1회', 2));
      await close(t);
    });

    testWidgets('본책에서 고른 갈래와 단원 · 회차가 해설로 이어진다', (t) async {
      await open(t);
      await t.tap(part('mock'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('section-실전모의고사 2회')));
      await t.tap(find.byKey(const Key('section-실전모의고사 2회')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('volume-2')));
      await t.pumpAndSettle();
      expect(find.text('실전모의고사 해설'), findsOneWidget);
      expect(find.byKey(const Key('solution-calc-m2-1')), findsOneWidget);
      expect(find.byKey(const Key('solution-calc-m1-1')), findsNothing, reason: '보던 회차만 펼친다');
      await t.tap(part('practice'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('volume-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('problem-calc-n1-1')), findsOneWidget, reason: '해설에서 고른 것도 본책으로');
      await close(t);
    });

    testWidgets('해설이 없는 갈래는 해설에서 숨기고, 하나뿐이면 고르는 줄이 없다', (t) async {
      Map<String, dynamic> only(List<String> kinds) {
        final json = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
        for (final p in ((json['courses'] as List).first as Map)['problems'] as List) {
          if (!kinds.any((k) => '${(p as Map)['id']}'.startsWith('calc-$k'))) (p as Map).remove('solution');
        }
        return json;
      }

      await open(t, json: only(['n', 'm']));
      expect(part('example'), findsOneWidget, reason: '본책에는 개념이 있다');
      await t.tap(find.byKey(const Key('volume-2')));
      await t.pumpAndSettle();
      expect(part('example'), findsNothing);
      expect(part('practice'), findsOneWidget);
      expect(part('mock'), findsOneWidget);
      await close(t);
      await open(t, json: only(['m']));
      await t.tap(find.byKey(const Key('volume-2')));
      await t.pumpAndSettle();
      expect(part('mock'), findsNothing);
      expect(find.byKey(const Key('solution-calc-m1-1')), findsOneWidget);
      await close(t);
      await open(t, json: only([]));
      await t.tap(find.byKey(const Key('volume-2')));
      await t.pumpAndSettle();
      expect(find.text('아직 해설이 없는 교재예요'), findsOneWidget);
      await close(t);
    });
  });

  group('예제만 모아 풀기', () {
    final calc = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');

    Future<AppState> open(WidgetTester t, {List<Attempt> done = const [], Map<String, dynamic>? json}) async {
      _size(t, _foldedTall);
      final s = (await t.runAsync(() => _state([json ?? calc])))!;
      s.seedAttempts(done);
      await t.pumpWidget(_app(s, const SubjectBookScreen(bookId: 'calc')));
      await t.pumpAndSettle();
      return s;
    }

    Future<List<String>> solving(WidgetTester t, String key) async {
      await t.tap(find.byKey(const Key('book-examples')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(key)));
      await _settle(t);
      return [for (final p in t.widget<SolveScreen>(find.byType(SolveScreen)).problems) p.id];
    }

    Future<void> close(WidgetTester t) async {
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    }

    test('책에서 예제를 순서대로, 단원마다 모은다', () async {
      final s = await _state([calc]);
      final book = SubjectBook.of(s.bank, s.bookById('calc')!);
      expect([for (final p in book.examples!.problems) p.id], ['calc-e1', 'calc-e2']);
      expect(book.examples!.numbers, hasLength(2));
      expect([for (final u in book.exampleUnits) u.title], ['첫째 장', '둘째 장']);
      expect([for (final u in book.exampleUnits) u.problems.single.id], ['calc-e1', 'calc-e2']);
    });

    testWidgets('처음이면 책 전체의 예제를 처음부터', (t) async {
      final s = await open(t);
      await t.tap(find.byKey(const Key('book-examples')));
      await t.pumpAndSettle();
      expect(find.text('처음부터 풀기'), findsOneWidget);
      expect(find.byKey(const Key('examples-wrong')), findsNothing, reason: '틀린 예제가 없다');
      await t.tapAt(const Offset(180, 20));
      await t.pumpAndSettle();
      expect(await solving(t, 'examples-continue'), ['calc-e1', 'calc-e2']);
      expect(s.hasBook(s.bookById('calc')!), isTrue);
      await close(t);
    });

    testWidgets('안 푼 예제부터 이어 풀기', (t) async {
      await open(t, done: [_attempt('calc-e1')]);
      expect(await solving(t, 'examples-continue'), ['calc-e2']);
      await close(t);
    });

    testWidgets('틀린 예제만 다시 풀기', (t) async {
      await open(t, done: [_attempt('calc-e1', correct: false), _attempt('calc-e2'), _attempt('calc-n1-1', correct: false)]);
      expect(await solving(t, 'examples-wrong'), ['calc-e1']);
      expect(t.widget<SolveScreen>(find.byType(SolveScreen)).mode, 'review');
      await close(t);
    });

    testWidgets('단원을 골라 풀기', (t) async {
      await open(t);
      expect(await solving(t, 'examples-unit-1'), ['calc-e2']);
      await close(t);
    });

    testWidgets('예제가 없는 책에는 버튼이 없다', (t) async {
      final json = subjectBookJson(id: 'calc', subjectId: 'calc', subject: '미분적분학I');
      for (final w in json['workbooks'] as List) {
        if ((w as Map)['id'] == 'calc-concept') w['problems'] = <String>[];
      }
      await open(t, json: json);
      expect(find.byType(SubjectBookScreen), findsOneWidget);
      expect(find.text('첫째 장'), findsWidgets);
      expect(find.byKey(const Key('book-examples')), findsNothing);
      await close(t);
    });
  });
}
