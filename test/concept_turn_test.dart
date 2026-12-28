// 개념책·글 개념: 손으로 밀어 넘기기, 한 쪽/두 쪽 보기, "풀어 보기" 자리와 돌아오기. (내용은 모두 지어낸 것)
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/concept_book_screen.dart';
import 'package:study_app/screens/concept_screen.dart';
import 'package:study_app/screens/solve_screen.dart';

const _tablet = Size(1480, 924), _tabletTall = Size(924, 1480);
const _foldWide = Size(823, 707), _foldTall = Size(707, 823);
const _phoneTall = Size(369, 905), _phoneWide = Size(905, 369);
const _all = [_tablet, _tabletTall, _foldWide, _foldTall, _phoneTall, _phoneWide];

class _Raster implements PdfRasterizer {
  final pages = <int>[];
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt) async {
    pages.add(page);
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint()..color = const Color(0xFFCCCCCC));
    return rec.endRecording().toImageSync(8, 8);
  }
}

/// 필기를 느리게 읽는 저장소.
class _Slow extends MemoryStorage {
  Duration wait = Duration.zero;
  @override
  Future<String?> read(String path) async {
    if (wait > Duration.zero && path.startsWith('concept_notes/')) await Future<void>.delayed(wait);
    return super.read(path);
  }
}

const _doc = {
  'pages': [1, 2, 3, 4, 5, 6, 7],
  'examples': [
    {'page': 1, 'rect': [53, 200, 542, 300], 'problem': 'q1'},
    {'page': 1, 'rect': [53, 420, 542, 500], 'problem': 'q2'},
    {'page': 4, 'rect': [53, 200, 542, 300], 'problem': 'q1'},
  ],
};

final _book = [
  Concept.fromJson({
    'id': 'c',
    'title': '개념',
    'body': '',
    'pdf': {'doc': 'd', ..._doc, 'sizes': [for (var i = 0; i < 7; i++) [595.28, 841.89]]},
  }),
];

final _texts = [
  for (var i = 0; i < 3; i++) Concept.fromJson({'id': 't$i', 'title': '글 개념 $i', 'body': '본문 $i. ' * 30}),
];

/// 쪽마다 획 하나(id = p쪽)를 미리 써 둔 상태.
Future<AppState> _state([Storage? box]) async {
  final s = AppState(
      storage: box ?? MemoryStorage(),
      baseBank: ProblemBank(const [
        Subject(id: 'm', name: '수학', color: 0xFF2B59C3, problems: [
          Problem(id: 'q1', subjectId: 'm', subjectName: '수학', type: ProblemType.short, stem: '1+1', answer: '2'),
          Problem(id: 'q2', subjectId: 'm', subjectName: '수학', type: ProblemType.short, stem: '1+2', answer: '3'),
        ]),
      ]),
      enableLive: false,
      autoSyncBooks: false);
  await s.init();
  InkDocument one(String id) => InkDocument(strokes: [
        InkStroke(id: id, tool: InkTool.pen, pen: PenKind.ballpoint, color: 0xFF111111, width: 3, startedAt: 1, points: [
          for (var i = 0; i < 5; i++) InkPoint(300.0 + i * 20, 400, .5, i * 10),
        ]),
      ]);
  for (var p = 1; p <= 7; p++) {
    await s.notes.put(s.conceptPageNotePath('c', p), one('p$p'));
  }
  for (var i = 0; i < 3; i++) {
    await s.notes.put(s.conceptNotePath('t$i'), one('t$i'));
  }
  return s;
}

Future<void> _settle(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<AppState> _show(WidgetTester t, Size size, Widget home, {Storage? box, void Function(AppState s)? setup}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final s = (await t.runAsync(() => _state(box)))!;
  setup?.call(s);
  await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: AppTheme.light(), home: home)));
  await _settle(t);
  return s;
}

Future<void> _close(WidgetTester t) async {
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

InkCanvas _canvas(WidgetTester t) => t.widget<InkCanvas>(find.byType(InkCanvas));
InkCanvasState _at(WidgetTester t) => t.state<InkCanvasState>(find.byType(InkCanvas));
Set<String> _ids(WidgetTester t) => {for (final s in _canvas(t).controller.strokes) s.id};

/// 종이 위를 손가락으로 민다. [each] 는 프레임마다.
Future<void> _swipe(WidgetTester t, int dir, {Offset? from, double part = .6, void Function()? each}) async {
  final paper = t.getRect(find.byType(InkCanvas));
  final g = await t.startGesture(from ?? paper.center);
  final by = Offset(-dir * paper.width * part / 8, 1);
  for (var i = 0; i < 8; i++) {
    await g.moveBy(by);
    await t.pump(const Duration(milliseconds: 16));
    each?.call();
  }
  await g.up();
}

/// 넘어가는 동안 프레임마다 본다.
Future<void> _watch(WidgetTester t, void Function() each, {int frames = 60}) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
    if (i % 8 == 0) await t.runAsync(() => Future<void>.delayed(Duration.zero));
    each();
  }
}

Finder _pages(int a, [int? b]) => find.text(b == null ? '$a쪽' : '$a–$b쪽');
Finder _chip(String id) => find.descendant(of: find.byType(InkCanvas), matching: find.byKey(Key('solve-$id')));

void main() {
  late _Raster raster;
  setUp(() => PdfRasterizer.current = raster = _Raster());
  tearDown(() => PdfRasterizer.current = PdfiumRasterizer());

  group('개념책 밀어 넘기기', () {
    for (final size in _all) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: 다음·이전, 처음에서는 안 넘어간다', (t) async {
        await _show(t, size, ConceptBookScreen(concepts: _book));
        final spread = size == _tablet;
        Finder first() => spread ? _pages(1, 2) : _pages(1);
        Finder second() => spread ? _pages(3, 4) : _pages(2);
        expect(first(), findsOneWidget);
        await _swipe(t, -1);
        await _settle(t);
        expect(first(), findsOneWidget, reason: '첫 쪽');
        await _swipe(t, 1);
        await _settle(t);
        expect(second(), findsOneWidget);
        expect(_ids(t), spread ? {'p3', 'p4'} : {'p2'});
        expect(_canvas(t).spine, spread);
        await _swipe(t, -1);
        await _settle(t);
        expect(first(), findsOneWidget);
        expect(_ids(t), spread ? {'p1', 'p2'} : {'p1'});
        await _close(t);
      });
    }

    testWidgets('마지막 쪽에서는 안 넘어간다 (홀수 쪽 펼침)', (t) async {
      await _show(t, _tablet, ConceptBookScreen(concepts: _book));
      for (var i = 0; i < 5; i++) {
        await _swipe(t, 1);
        await _settle(t);
      }
      expect(_pages(7), findsOneWidget);
      expect(_ids(t), {'p7'});
      await _close(t);
    });

    testWidgets('쓰자마자 밀어도 필기가 남고, 헌 쪽이 다시 보이지 않고, 필기까지 한 번에 바뀐다', (t) async {
      final s = await _show(t, _foldTall, ConceptBookScreen(concepts: _book));
      _canvas(t).controller
        ..pointerDown(const Offset(620, 410), .5)
        ..pointerMove(const Offset(700, 450), .5)
        ..pointerUp();
      final id = _ids(t).singleWhere((x) => x != 'p1');
      var turned = false;
      void look() {
        final ids = _ids(t);
        if (ids.contains('p2')) turned = true;
        expect(ids, turned ? {'p2'} : {'p1', id});
        // 종이 그림과 필기는 늘 같은 쪽
        expect(
            find.descendant(
                of: find.byWidget(_canvas(t).underlay!), matching: find.byKey(ValueKey('page-d-${turned ? 2 : 1}'))),
            findsWidgets);
      }

      await _swipe(t, 1, each: look);
      await _watch(t, look);
      expect(turned, isTrue);
      final saved = await t.runAsync(() => s.notes.read(s.conceptPageNotePath('c', 1)));
      expect({for (final x in saved!.strokes) x.id}, {'p1', id});
      await _swipe(t, -1);
      await _settle(t);
      expect(_ids(t), {'p1', id});
      await _close(t);
    });

    testWidgets('빨리 연달아 밀거나 단추를 섞어도 쪽과 필기가 짝이 맞는다', (t) async {
      await _show(t, _phoneTall, ConceptBookScreen(concepts: _book));
      int shown() => int.parse(_ids(t).single.substring(1));
      void same() => expect(_pages(shown()), findsOneWidget);
      for (final dir in [1, 1, 1, -1, 1, 1]) {
        await _swipe(t, dir);
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 16));
          same();
        }
      }
      await t.tap(find.byTooltip('다음 쪽'));
      await t.tap(find.byTooltip('다음 쪽'));
      await _swipe(t, -1);
      await _settle(t, 12);
      same();
      expect(shown(), inInclusiveRange(2, 7));
      await _close(t);
    });

    testWidgets('필기를 읽는 데 오래 걸려도 끝내 맞는 쪽이 뜬다', (t) async {
      final box = _Slow();
      await _show(t, _foldTall, ConceptBookScreen(concepts: _book), box: box);
      box.wait = const Duration(milliseconds: 1200);
      await _swipe(t, 1); // 미리 연 쪽이라 바로
      await _watch(t, () {}, frames: 30);
      expect(_ids(t), {'p2'});
      await _swipe(t, 1); // 아직 못 연 쪽
      for (var i = 0; i < 40; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(_ids(t), {'p3'});
      expect(_pages(3), findsOneWidget);
      await _close(t);
    });

    testWidgets('확대해서 읽다가 넘기면 새 쪽은 처음 자리·배율이다', (t) async {
      await _show(t, _foldTall, ConceptBookScreen(concepts: _book));
      _at(t).setZoom(2);
      await t.pump();
      await t.tap(find.byTooltip('다음 쪽'));
      await _settle(t);
      expect(_ids(t), {'p2'});
      expect(_at(t).zoom, 1);
      expect(_at(t).toPage(Offset.zero).dy, closeTo(0, .01));
      await _close(t);
    });

    testWidgets('이웃 쪽은 그림과 필기를 미리 준비해 두고, 없는 쪽은 비운다', (t) async {
      await _show(t, _tablet, ConceptBookScreen(concepts: _book));
      expect(raster.pages.toSet(), {1, 2, 3, 4}, reason: '지금 펼침과 한 번 넘김 분만');
      expect(raster.pages, hasLength(4), reason: '같은 쪽을 두 번 그리지 않는다');
      final peek = _canvas(t).peek!, context = t.element(find.byType(InkCanvas));
      expect(peek(context, -1), isNull);
      expect(peek(context, 1), isNotNull);
      await _swipe(t, 1);
      await _settle(t);
      expect(raster.pages.toSet(), {1, 2, 3, 4, 5, 6});
      expect(raster.pages, hasLength(6), reason: '넘긴 쪽은 준비한 그림을 쓴다');
      expect(peek(t.element(find.byType(InkCanvas)), -1), isNotNull);
      await _close(t);
    });

    testWidgets('쪽 막대로 옮겨도 그 쪽이 뜬다', (t) async {
      await _show(t, _foldWide, ConceptBookScreen(concepts: _book));
      final bar = t.getRect(find.byKey(const Key('book-slider')));
      await t.tapAt(Offset(bar.center.dx, bar.center.dy));
      await _settle(t);
      expect(_pages(4), findsOneWidget);
      expect(_ids(t), {'p4'});
      await _close(t);
    });
  });

  group('한 쪽씩 보기', () {
    final view = find.byKey(const Key('book-view'));

    testWidgets('바꿔도 읽던 쪽과 필기 자리가 그대로고, 다음에도 기억한다', (t) async {
      final s = await _show(t, _tablet, ConceptBookScreen(concepts: _book));
      await _swipe(t, 1);
      await _settle(t);
      expect(_pages(3, 4), findsOneWidget);
      _canvas(t).controller
        ..pointerDown(const Offset(620, 410), .5)
        ..pointerMove(const Offset(700, 450), .5)
        ..pointerUp();
      final id = _ids(t).singleWhere((x) => !x.startsWith('p'));
      await t.tap(view);
      await _settle(t);
      expect(_pages(3), findsOneWidget);
      expect(_ids(t), {'p3'});
      expect(_canvas(t).spine, isFalse);
      await _swipe(t, 1);
      await _settle(t);
      expect(_pages(4), findsOneWidget);
      expect(_ids(t), {'p4', id});
      // 펼침 오른쪽 쪽(504~1000)의 자리 → 한 쪽(0~1000)의 자리
      final p = _canvas(t).controller.strokes.firstWhere((x) => x.id == id).points.first;
      expect(p.x, closeTo((620 - 504) / .496, .1));
      expect(p.y, closeTo(410 / .496, .1));
      await t.tap(view);
      await _settle(t);
      expect(_pages(3, 4), findsOneWidget);
      final q = _canvas(t).controller.strokes.firstWhere((x) => x.id == id).points.first;
      expect(q.x, closeTo(620, .1));
      await t.tap(view);
      await _settle(t);
      expect(_pages(4), findsOneWidget, reason: '보던 쪽으로');
      expect(AppSettings.fromJson(s.settings.toJson()).bookSpread, isFalse);
      expect(AppSettings.fromJson({}).bookSpread, isTrue, reason: '기본은 두 쪽');
      await _close(t);
    });

    testWidgets('두 쪽을 펼 수 없는 화면에는 고르는 글자가 없다', (t) async {
      await _show(t, _tablet, ConceptBookScreen(concepts: _book));
      expect(view, findsOneWidget);
      for (final size in _all.skip(1)) {
        t.view.physicalSize = size;
        await _settle(t);
        expect(view, findsNothing, reason: '$size');
        expect(_canvas(t).spine, isFalse);
        expect(t.takeException(), isNull, reason: '$size');
      }
      await _close(t);
    });

    testWidgets('세로로 든 태블릿에서는 한 쪽이 통째로 들어온다', (t) async {
      await _show(t, _tabletTall, ConceptBookScreen(concepts: _book));
      final paper = t.getRect(find.byType(InkCanvas));
      expect(paper.width * 841.89 / 595.28, lessThan(paper.height));
      await _close(t);
    });
  });

  group('풀어 보기', () {
    for (final size in _all) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: 예제를 가리지 않고 44 이상으로 눌린다', (t) async {
        await _show(t, size, ConceptBookScreen(concepts: _book));
        if (size == _phoneWide) {
          final g = await t.startGesture(t.getCenter(find.byType(InkCanvas)));
          await g.moveBy(const Offset(0, -140));
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80))); // 튕겨 나가지 않게 멈췄다 뗀다
          await g.up();
          await _settle(t);
        }
        final paper = t.getRect(find.byType(InkCanvas)), chip = t.getRect(_chip('q1'));
        final page = t.getRect(find.byKey(const ValueKey('page-d-1')).first);
        final k = page.width / 595.28;
        final example = Rect.fromLTRB(page.left + 53 * k, page.top + 200 * k, page.left + 542 * k, page.top + 300 * k);
        expect(chip.overlaps(example), isFalse);
        expect(chip.right, lessThanOrEqualTo(page.right + .01));
        expect(chip.width, inInclusiveRange(20, 30.01));
        expect(chip.height, lessThan(40));
        // 가장자리에서 44 안쪽이면 눌린다
        final at = Offset((chip.left + 40).clamp(0, paper.right - 2), chip.center.dy + 20);
        await t.tapAt(at);
        await _settle(t);
        final solve = t.widget<SolveScreen>(find.byType(SolveScreen));
        expect([for (final p in solve.problems) p.id], ['q1']);
        expect(solve.backLabel, '개념으로');
        expect(solve.solutionAfterGrade, isTrue);
        Navigator.of(t.element(find.byType(SolveScreen))).pop();
        await _settle(t, 10);
        await _close(t);
      });
    }

    testWidgets('단추 위에서 밀면 넘어가기만 하고 풀이가 열리지 않는다', (t) async {
      for (final size in [_phoneTall, _foldTall]) {
        await _show(t, size, ConceptBookScreen(concepts: _book));
        final from = t.getCenter(_chip('q1'));
        // 조금 흔들린 채 뗀 것도 탭이 아니다
        final g = await t.startGesture(from);
        await g.moveBy(const Offset(-16, 0));
        await g.up();
        await _settle(t);
        expect(find.byType(SolveScreen), findsNothing);
        await _swipe(t, 1, from: from);
        await _settle(t);
        expect(find.byType(SolveScreen), findsNothing);
        expect(_pages(2), findsOneWidget);
        await _close(t);
      }
    });

    testWidgets('풀다 돌아오면 보던 쪽·확대·자리·필기가 그대로다', (t) async {
      await _show(t, _foldTall, ConceptBookScreen(concepts: _book, index: 0));
      for (var i = 0; i < 3; i++) {
        await _swipe(t, 1);
        await _settle(t, 9); // 덮어 둔 종이까지 걷히게
      }
      expect(_pages(4), findsOneWidget);
      _canvas(t).controller
        ..pointerDown(const Offset(620, 410), .5)
        ..pointerMove(const Offset(700, 450), .5)
        ..pointerUp();
      final chip = t.getCenter(_chip('q1'));
      _at(t).setZoom(1.6);
      await t.pump();
      // 단추가 보이는 곳으로 끌고 온다
      await t.dragFrom(t.getCenter(find.byType(InkCanvas)), const Offset(-300, 200));
      await _settle(t);
      final ids = _ids(t), zoom = _at(t).zoom, at = _at(t).toPage(Offset.zero);
      expect(zoom, 1.6);
      expect(t.getCenter(_chip('q1')), isNot(chip));
      await t.tapAt(t.getCenter(_chip('q1')));
      await _settle(t);
      expect(find.byType(SolveScreen), findsOneWidget);
      Navigator.of(t.element(find.byType(SolveScreen))).pop();
      await _settle(t, 10);
      expect(find.byType(SolveScreen), findsNothing);
      expect(_pages(4), findsOneWidget);
      expect(_ids(t), ids);
      expect(ids, hasLength(2));
      expect(_at(t).zoom, zoom);
      expect(_at(t).toPage(Offset.zero), at);
      await _close(t);
    });

    testWidgets('푼 예제에는 맞음·틀림 표시가 붙고 그래도 예제를 가리지 않는다', (t) async {
      final s = await _show(t, _phoneTall, ConceptBookScreen(concepts: _book));
      final before = t.getRect(_chip('q1'));
      for (final (id, ok) in [('q1', true), ('q2', false)]) {
        final p = s.problem(id)!;
        await t.runAsync(() => s.record(p, answer: '0', expected: p.answer, correct: ok, timeMs: 1000, mode: 'practice'));
      }
      await _settle(t);
      Finder icon(String id, IconData i) => find.descendant(of: _chip(id), matching: find.byIcon(i));
      expect(icon('q1', Icons.check_rounded), findsOneWidget);
      expect(icon('q2', Icons.close_rounded), findsOneWidget);
      final after = t.getRect(_chip('q1'));
      expect(after.left, before.left);
      expect(after.width, before.width);
      expect(after.overlaps(t.getRect(_chip('q2'))), isFalse);
      await _close(t);
    });

    test('여백이 없으면 왼쪽 여백, 그것도 없으면 예제 바로 위 한 줄', () {
      BookPage page() => bookPages(_book).first;
      const k = 1000 / 595.28; // 한 쪽 보기
      for (final fit in [.369, .643, 1.416]) {
        SolveSpot at(double x0, double x1) => SolveSpot.of(page(), PdfBox(x0, 200, x1, 300), k, 1 / fit);
        expect(at(53, 542).side, 1);
        expect(at(50, 290).side, -1, reason: '왼쪽 단: 오른쪽은 옆 단의 글');
        expect(at(5, 590).side, 0);
        for (final (x0, x1) in [(53.0, 542.0), (50.0, 290.0), (5.0, 590.0), (300.0, 590.0)]) {
          final s = at(x0, x1), box = Rect.fromLTRB(x0 * k, 200 * k, x1 * k, 300 * k);
          expect(s.rect.overlaps(box), isFalse, reason: '$fit $x0');
          expect(s.rect.left, greaterThanOrEqualTo(0));
          expect(s.rect.right, lessThanOrEqualTo(1000));
          final touch = s.touch(44 / fit);
          expect(touch.width * fit, greaterThanOrEqualTo(43.9));
          expect(touch.height * fit, greaterThanOrEqualTo(43.9));
          expect(touch.right, lessThanOrEqualTo(1000.01));
        }
      }
    });
  });

  group('글 개념 밀어 넘기기', () {
    for (final size in _all) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: 필기와 함께 앞뒤로', (t) async {
        final s = await _show(t, size, ConceptScreen(concepts: _texts, index: 0));
        await _swipe(t, -1);
        await _settle(t);
        expect(_ids(t), {'t0'});
        _canvas(t).controller
          ..pointerDown(const Offset(620, 410), .5)
          ..pointerMove(const Offset(700, 450), .5)
          ..pointerUp();
        final id = _ids(t).singleWhere((x) => x != 't0');
        expect(_canvas(t).peek!(t.element(find.byType(InkCanvas)), 1), isNotNull);
        await _swipe(t, 1);
        await _settle(t);
        expect(_ids(t), {'t1'});
        expect(find.text('2 / 3'), findsOneWidget);
        expect(s.isConceptRead('t1'), isTrue);
        await _swipe(t, 1);
        await _settle(t);
        await _swipe(t, 1); // 마지막
        await _settle(t);
        expect(_ids(t), {'t2'});
        for (var i = 0; i < 2; i++) {
          await _swipe(t, -1);
          await _settle(t);
        }
        expect(_ids(t), {'t0', id});
        expect(_at(t).toPage(Offset.zero).dy, closeTo(0, .01));
        await _close(t);
      });
    }
  });
}
