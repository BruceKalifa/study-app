// 해설 읽기: 문제와 해설의 글자 크기, 긴 해설을 자르는 자리, 옆으로 밀어 넘기기, 해설 창. (내용은 모두 지어낸 것)
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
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
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/solution_screen.dart';
import 'package:study_app/widgets/answer_panel.dart';
import 'package:study_app/widgets/math_text.dart';
import 'package:study_app/widgets/solution_pages.dart';

import 'fixtures/subject_books.dart';
import 'package:study_app/widgets/page_turn.dart';

/// 글줄처럼 생긴 그림: 16pt 마다 검은 줄(높이 10pt).
class _Lines implements PdfRasterizer {
  static const pitch = 16.0, ink = 10.0;
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double k) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(k);
    c.drawColor(Colors.white, BlendMode.src);
    c.translate(-rect.x0, -rect.y0);
    for (var y = (rect.y0 ~/ pitch) * pitch; y < rect.y1; y += pitch) {
      c.drawRect(Rect.fromLTWH(rect.x0 + 2, y + 3, rect.width - 8, ink), Paint()..isAntiAlias = false);
    }
    return rec.endRecording().toImageSync((rect.width * k).round(), (rect.height * k).round());
  }
}

const _tablet = Size(1480, 924), _openWide = Size(823, 707), _openTall = Size(707, 823);
const _phone = Size(369, 905), _phoneWide = Size(905, 369);
const _all = [_tablet, _openWide, _openTall, _phone, _phoneWide];

Map<String, dynamic> _pdf(double w, double h) => {'doc': 'fake', 'page': 1, 'rect': [40, 48, 40 + w, 48 + h]};

/// N제 문항들을 [over] 로 바꾼 책. 모두 푼 것으로 ([solved]).
Future<(AppState, SubjectBook)> _book(WidgetTester t, List<Map<String, dynamic>> over, {bool solved = true}) async {
  final json = subjectBookJson(
      id: 'calc', subjectId: 'calc', subject: '미분적분학I', chapters: const ['적분'], perChapter: over.length, mocks: 1);
  for (final q in ((json['courses'] as List).first as Map)['problems'] as List) {
    final m = RegExp(r'^calc-n1-(\d+)$').firstMatch('${(q as Map)['id']}');
    if (m != null) q.addAll(over[int.parse(m[1]!) - 1].cast<String, Object>());
  }
  final s = (await t.runAsync(() async {
    final s = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
    await s.init();
    s.completeOnboarding(name: '학생', grade: '한양대', grades: const ['한양대'], courses: const [], workbooks: const []);
    await s.importBooks(subjectBooksFile([json]), sha: 'server');
    return s;
  }))!;
  final book = SubjectBook.of(s.bank, s.bookById('calc')!);
  if (solved) {
    s.seedAttempts([
      for (final p in book.practice.first.problems)
        Attempt(
            id: 'a-${p.id}', problemId: p.id, baseId: p.id, subjectId: 'calc', unit: '', topic: '', answer: '1', expected: '1',
            correct: true, timeMs: 1, at: DateTime.now().millisecondsSinceEpoch, mode: 'practice', hasInk: false),
    ]);
  }
  return (s, book);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
    await t.pump(const Duration(milliseconds: 300));
  }
  // 책장이 다 넘어가고, 덮어 둔 종이가 걷힐 때까지
  bool busy() => find.byType(PageTurner).evaluate().any((e) => ((e as StatefulElement).state as PageTurnerState).motion.busy);
  for (var i = 0; i < 200 && busy(); i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

void _size(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
}

Future<void> _open(WidgetTester t, AppState s, SubjectBook b, {int at = 0}) async {
  await t.pumpWidget(AppScope(
      state: s,
      child: MaterialApp(
          key: UniqueKey(), theme: AppTheme.light(), home: SolutionScreen(book: b, section: b.practice.first, index: at))));
  await _settle(t);
}

Future<void> _swipe(WidgetTester t, int dir, {Offset? from}) async {
  await t.flingFrom(from ?? t.getCenter(find.byType(PageTurner)), Offset(-160.0 * dir, 0), 1200);
  await _settle(t);
}

String? _pageLabel(WidgetTester t) {
  final f = find.byKey(const Key('solution-page'));
  return f.evaluate().isEmpty ? null : t.widget<Text>(f).data;
}

/// 지금 보이는 PDF 그림들: (영역, 화면 px/pt).
List<(PdfBox, double)> _views(WidgetTester t) => [
      for (final e in find.byType(PdfRegionView).evaluate())
        ((e.widget as PdfRegionView).rect, (e.renderObject! as RenderBox).size.width / (e.widget as PdfRegionView).rect.width),
    ];

void main() {
  setUp(() {
    PdfRasterizer.current = _Lines();
    PdfGaps.clear();
  });

  group('자를 자리', () {
    // 1픽셀 = 1pt 인 그림: 흰 바탕에 네모들
    List<PdfGap> find(int w, int h, List<Rect> black) {
      final px = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
      for (final r in black) {
        for (var y = r.top.toInt(); y < r.bottom; y++) {
          for (var x = r.left.toInt(); x < r.right; x++) {
            px.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, 0);
          }
        }
      }
      return PdfGaps.find(px, w, h, 1).where((g) => g.safe || g.bottom - g.top != 10 && g.bottom - g.top != 8).toList();
    }

    Rect line(double y, [double w = 180]) => Rect.fromLTWH(4, y, w, 10);

    test('줄 사이의 빈 띠를 찾는다', () {
      final g = find(200, 80, [line(5), line(25), line(50)]);
      expect([for (final x in g) (x.top, x.bottom, x.safe, x.boxed)], [(15, 25, true, false), (35, 50, true, false)]);
    });

    test('긴 상자의 옆선은 지나가도 되고, 행렬 괄호와 그림의 축은 안 된다', () {
      const w = 200.0;
      final box = find(200, 220, [
        const Rect.fromLTWH(2, 5, w - 4, 1), const Rect.fromLTWH(2, 205, w - 4, 1), //
        const Rect.fromLTWH(2, 5, 1, 200), const Rect.fromLTWH(w - 3, 5, 1, 200),
        const Rect.fromLTWH(10, 60, 170, 10), const Rect.fromLTWH(10, 120, 170, 10),
      ]);
      final mid = box.singleWhere((g) => g.top == 70);
      expect((mid.boxed, mid.safe), (true, true));
      expect(box.where((g) => g.top == 6).single.safe, isFalse, reason: '윗선만 앞쪽에 남기지 않는다');
      final matrix = find(200, 80, [
        const Rect.fromLTWH(60, 10, 1, 50), const Rect.fromLTWH(120, 10, 1, 50), //
        const Rect.fromLTWH(70, 14, 40, 8), const Rect.fromLTWH(70, 40, 40, 10), line(66),
      ]);
      expect(matrix.singleWhere((g) => g.top == 22).safe, isFalse);
      final axis = find(200, 260, [line(5), const Rect.fromLTWH(100, 30, 1, 200), const Rect.fromLTWH(80, 60, 60, 10), line(240)]);
      expect(axis.where((g) => g.top == 70).single.safe, isFalse);
    });

    test('분수 막대 옆은 자르지 않는다', () {
      final g = find(200, 90, [line(4), const Rect.fromLTWH(90, 24, 20, 8), const Rect.fromLTWH(86, 37, 28, 1), const Rect.fromLTWH(90, 43, 20, 8), line(64)]);
      expect([for (final x in g) (x.top, x.safe)], [(14, true), (32, false), (38, false), (51, true)]);
    });

    test('쪽 높이 아래쪽의 띠에서 자르고, 조금 넘치면 나누지 않는다', () {
      final gaps = [for (var y = 13.0; y < 1000; y += 16) PdfGap(y, y + 6, align: 2)];
      expect(cutPdf(260, gaps, (_) => 200, 70, 1), [(0, 260)], reason: '35% 까지는 내려 본다');
      final cuts = cutPdf(700, gaps, (_) => 200, 70, 1);
      expect(cuts, hasLength(4));
      expect(cuts.first.$1, 0);
      expect(cuts.last.$2, 700);
      for (final (i, c) in cuts.indexed) {
        if (i > 0) expect(c.$1, cuts[i - 1].$2, reason: '빠지거나 겹치지 않는다');
        if (i < cuts.length - 1) {
          expect(c.$2 - c.$1, inInclusiveRange(150, 200));
          expect((c.$2 - 16) % 16, 0, reason: '띠의 가운데');
        }
      }
      expect(cutPdf(260, gaps, (_) => 200, 70, 2), hasLength(2), reason: '옆 단이 비어 있으면 옆으로');
      final none = cutPdf(500, const [], (_) => 200, 70, 1);
      expect(none[1].$1, lessThan(none[0].$2), reason: '띠가 없으면 겹치게');
    });

    test('글은 상자·나란히·그림·표·수식 줄을 통째로 둔다', () {
      const src = '첫 줄\n둘째 **굵은\n글씨** 줄\n\n[[box]]\n가\n[[box]]\n나\n[[/box]]\n[[/box]]\n'
          r'$$x^2$$' '\n\n'
          r'$$y$$' '\n| a | b |\n|---|---|\n| 1 | 2 |\n[[cols:1:1]]\n왼\n[[col]]\n오\n[[/cols]]\n[[svg]]<svg>\n</svg>[[/svg]]\n끝';
      expect(solutionBlocks(src), [
        '첫 줄', '둘째 **굵은\n글씨** 줄', '', '[[box]]\n가\n[[box]]\n나\n[[/box]]\n[[/box]]', //
        r'$$x^2$$', r'$$y$$', '| a | b |\n|---|---|\n| 1 | 2 |', '[[cols:1:1]]\n왼\n[[col]]\n오\n[[/cols]]',
        '[[svg]]<svg>\n</svg>[[/svg]]', '끝',
      ]);
      expect(packBlocks([20, 20, 20, 20, 20], [false, false, true, false, false], (_) => 45, 10, 1), [(0, 2), (3, 5)]);
      expect(packBlocks([20, 90, 20, 20], List.filled(4, false), (_) => 45, 10, 1), [(0, 1), (1, 2), (2, 4)]);
    });
  });

  testWidgets('화면에 올리지 않고 잰 높이가 실제 높이와 같다', (t) async {
    _size(t, _tablet);
    const style = TextStyle(fontSize: 17, height: 1.75);
    const src = r'값은 $\frac{1}{2}$ 이고, 여러 줄로 넘어가도록 조금 길게 쓴 글이다. 그래서 두 줄이 된다.' '\n둘째 줄\n'
        r'$$\int_0^1 x\,dx=\frac12$$' '\n[[box]]\n상자 안\n[[/box]]\n| a | b |\n|---|---|\n| 1 | 2 |\n끝';
    late double sum;
    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: LayoutBuilder(builder: (context, _) {
      sum = measureHeights(context, [for (final b in solutionBlocks(src)) MathText(b, style: style)], 320).fold(0, (a, b) => a + b);
      return Align(alignment: Alignment.topLeft, child: SizedBox(key: key, width: 320, child: const MathText(src, style: style)));
    }))));
    expect(sum, closeTo(t.getSize(find.byKey(key)).height, 1));
    expect(sum, greaterThan(150));
  });

  for (final size in _all) {
    group('${size.width.toInt()}×${size.height.toInt()}', () {
      testWidgets('문제와 해설이 같은 크기로 보인다', (t) async {
        _size(t, size);
        for (final (pw, sw) in [(496.0, 496.0), (459.0, 465.0), (253.0, 253.0), (496.0, 240.0)]) {
          for (final h in [90.0, 420.0, 1500.0]) {
            final (s, b) = await _book(t, [
              {'pdf': _pdf(pw, 120), 'solutionPdf': _pdf(sw, h)},
              {},
            ]);
            await _open(t, s, b);
            final views = _views(t);
            expect(views.length, greaterThanOrEqualTo(2));
            for (final (_, k) in views) {
              expect(k, closeTo(views.first.$2, .001), reason: '$pw/$sw 높이 $h');
            }
            expect(t.takeException(), isNull);
          }
        }
        // 글끼리도 같다
        final (s, b) = await _book(t, [{}, {}]);
        await _open(t, s, b);
        final sizes = {
          for (final e in find.byType(MathText).evaluate())
            if (!(e.widget as MathText).source.startsWith('정답')) (e.widget as MathText).style!.fontSize
        };
        expect(sizes, hasLength(1));
        await t.pumpWidget(const SizedBox());
      });

      testWidgets('긴 해설은 쪽으로 나뉘고, 밀면 해설 쪽 → 다음 문항 순으로 넘어간다', (t) async {
        _size(t, size);
        final (s, b) = await _book(t, [
          {'pdf': _pdf(496, 60), 'solutionPdf': _pdf(496, 1600)},
          {'pdf': _pdf(496, 60), 'solutionPdf': _pdf(496, 60)},
        ]);
        await _open(t, s, b);
        final title = find.textContaining('N01-1번');
        expect(title, findsOneWidget);
        expect(_pageLabel(t), startsWith('1 / '));
        final n = int.parse(_pageLabel(t)!.split(' ').last);
        expect(n, greaterThanOrEqualTo(2));
        var bottom = 0.0; // 앞쪽이 끝난 자리
        for (var i = 1; i <= n; i++) {
          expect(_pageLabel(t), '$i / $n');
          final part = _views(t).map((v) => v.$1).where((r) => r.height != 60).toList();
          expect(part.first.y0, closeTo(i == 1 ? 48 : bottom, .01), reason: '빠진 데 없이 이어진다');
          bottom = part.last.y1;
          if (i < n) expect(((bottom + 4) % 16), inInclusiveRange(1, 7), reason: '줄 사이에서 자른다');
          // 마지막 쪽이 아니면 한 화면에 다 보인다. 마지막 쪽도 조금만 내려 본다
          final solution = t.renderObject<RenderBox>(find.byType(SolutionPageBody));
          final area = t.getSize(find.byType(PageTurner)).height;
          expect(solution.localToGlobal(Offset(0, solution.size.height)).dy - t.getTopLeft(find.byType(PageTurner)).dy,
              lessThan(area * (i < n ? 1.001 : 1.36)));
          expect(t.takeException(), isNull);
          await _swipe(t, 1);
        }
        expect(bottom, closeTo(1648, .01));
        expect(find.textContaining('N01-2번'), findsOneWidget, reason: '마지막 쪽에서 더 밀면 다음 문항');
        expect(_pageLabel(t), isNull);
        await _swipe(t, -1);
        expect(title, findsOneWidget);
        expect(_pageLabel(t), '$n / $n', reason: '돌아오면 보던 쪽');
        await _swipe(t, -1);
        expect(_pageLabel(t), '${n - 1} / $n');
        await t.tap(find.byKey(const Key('solution-next')));
        await _settle(t);
        expect(find.textContaining('N01-2번'), findsOneWidget, reason: '버튼은 문항 단위');
        await t.tap(find.byKey(const Key('solution-prev')));
        await _settle(t);
        expect(_pageLabel(t), '1 / $n');
        await t.pumpWidget(const SizedBox());
      });

      testWidgets('조금 넘치는 해설은 나누지 않고 내려 본다', (t) async {
        _size(t, size);
        final scale = ReadScale.of(size, size.width, Problem.fromJson(
            {'id': 'x', 'stem': '', 'pdf': _pdf(496, 40), 'solutionPdf': _pdf(496, 40)}, subjectId: 's', subjectName: 's'));
        final area = size.height - (size.width > size.height && size.height < 480 ? 48 : 56 + 57);
        final h = area * 1.02 / (scale.solutionFont / kPdfBody); // 영역보다 조금 길다
        final (s, b) = await _book(t, [
          {'pdf': _pdf(496, 40), 'solutionPdf': _pdf(496, h)},
          {},
        ]);
        await _open(t, s, b);
        expect(_views(t).where((v) => v.$1.height > 40), hasLength(1));
        expect(_pageLabel(t), scale.side ? isNull : anything);
        await t.pumpWidget(const SizedBox());
      });

      testWidgets('글 해설도 덩어리 단위로 나뉘고, 안 푼 문항에서도 밀어 넘긴다', (t) async {
        _size(t, size);
        final long = [
          for (var i = 1; i <= 40; i++) ...['$i번째 문단이다. 여러 줄로 넘어가도록 조금 길게 쓴 글이라서 좁은 화면에서는 두 줄이 된다.', r'$$\int_0^1 x\,dx=\frac12$$'],
        ].join('\n');
        final (s, b) = await _book(t, [
          {'solution': long},
          {},
        ], solved: false);
        await _open(t, s, b);
        expect(find.byKey(const Key('solution-show')), findsOneWidget);
        await _swipe(t, 1);
        expect(find.textContaining('N01-2번'), findsOneWidget);
        expect(find.byKey(const Key('solution-solve-first')), findsOneWidget);
        await _swipe(t, -1);
        await t.ensureVisible(find.byKey(const Key('solution-show')));
        await t.tap(find.byKey(const Key('solution-show')));
        await _settle(t);
        final n = int.parse(_pageLabel(t)!.split(' ').last);
        expect(n, greaterThan(1));
        final seen = <String>[];
        for (var i = 0; i < n; i++) {
          seen.addAll(t.widget<MathText>(find.descendant(of: find.byType(SolutionPageBody), matching: find.byType(MathText))).source.split('\n'));
          await _swipe(t, 1);
        }
        expect(seen.join('\n'), long);
        expect(find.textContaining('N01-2번'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });

      testWidgets('해설 창: 준 글자 크기로 보이고, 넘기고, 닫힌다', (t) async {
        _size(t, size);
        final (s, b) = await _book(t, [
          {'pdf': _pdf(240, 60), 'solutionPdf': _pdf(240, 1600), 'hint': '치환을 떠올려 보세요'},
          {'solutionPdf': _pdf(496, 100)},
        ]);
        final ps = b.practice.first.problems;
        final panel = size.width > size.height;
        Future<void> show(Problem p, double? f) async {
          await t.pumpWidget(AppScope(
              state: s,
              child: MaterialApp(
                  key: UniqueKey(),
                  theme: AppTheme.light(),
                  home: Scaffold(
                      body: Builder(
                          builder: (c) => TextButton(
                              onPressed: () => showSolutionSheet(c, p, const GradedAnswer('3', false, '2'), fontSize: f),
                              child: const Text('열기')))))));
          await t.tap(find.text('열기'));
          await _settle(t);
        }

        await show(ps[0], 11);
        expect(_views(t).single.$2, closeTo(11 / kPdfBody, .001));
        expect(find.textContaining('내 답 3', findRichText: true), findsOneWidget);
        expect(find.byKey(const Key('solution-panel')), panel ? findsOneWidget : findsNothing);
        final n = int.parse(_pageLabel(t)!.split(' ').last);
        expect(n, greaterThan(1));
        for (var i = 1; i < n; i++) {
          expect(find.text('힌트'), findsNothing);
          await _swipe(t, 1);
        }
        expect(_pageLabel(t), '$n / $n');
        expect(find.text('힌트'), findsOneWidget, reason: '힌트는 마지막 쪽 뒤에');
        await _swipe(t, 1);
        expect(_pageLabel(t), '$n / $n');
        for (var i = 1; i < n; i++) {
          await _swipe(t, -1);
        }
        expect(_pageLabel(t), '1 / $n');
        await _swipe(t, -1);
        expect(find.byType(PageTurner), panel ? findsNothing : findsOneWidget, reason: '판은 오른쪽으로 밀면 닫힌다');

        // 창보다 넓으면 폭에 맞춘다
        await show(ps[1], 40);
        expect(t.getSize(find.byType(PdfRegionView)).width, lessThanOrEqualTo(t.getSize(find.byType(PageTurner)).width));
        if (panel) {
          await t.tap(find.byKey(const Key('solution-close')));
          await _settle(t);
          expect(find.byType(PageTurner), findsNothing);
          await show(ps[1], null);
        }
        await t.tapAt(const Offset(12, 40)); // 바깥
        await _settle(t);
        expect(find.byType(PageTurner), findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    });
  }

  testWidgets('손을 따라 움직이고, 조금만 밀면 돌아온다. 마우스로도 된다', (t) async {
    _size(t, _tablet);
    final (s, b) = await _book(t, [
      {'pdf': _pdf(496, 60), 'solutionPdf': _pdf(496, 1600)},
      {},
    ]);
    await _open(t, s, b);
    double x() => t.getTopLeft(find.byKey(const Key('solution-body')).first).dx;
    final home = x();
    final g = await t.startGesture(const Offset(300, 500)); // 문제 쪽을 밀어도 같다
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-120, 0));
    await t.pump();
    final motion = t.state<PageTurnerState>(find.byType(PageTurner)).motion;
    expect(motion.pull, closeTo(120, 40), reason: '책장이 손을 따라 들린다');
    await g.moveBy(const Offset(110, 0));
    await t.pump(const Duration(milliseconds: 400));
    await g.up();
    await _settle(t);
    expect(_pageLabel(t), startsWith('1 / '));
    expect(x(), home);
    final m = await t.startGesture(const Offset(1000, 500), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 6; i++) {
      await m.moveBy(const Offset(-90, 0));
    }
    await m.up();
    await _settle(t);
    expect(_pageLabel(t), startsWith('2 / '));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('서술형 채점 창의 모범 답안도 준 글자 크기로', (t) async {
    _size(t, _tablet);
    final (s, b) = await _book(t, [
      {'type': '서술형', 'solutionPdf': _pdf(240, 100)},
      {},
    ]);
    final p = b.practice.first.problems.first;
    for (final (given, shown) in [(12.0, 12.0), (null, 17.0)]) {
      await t.pumpWidget(AppScope(
          state: s,
          child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.light(),
              home: Scaffold(
                  body: Builder(
                      builder: (c) => TextButton(
                          onPressed: () => showEssaySelfGrade(c, p, fontSize: given), child: const Text('열기')))))));
      await t.tap(find.text('열기'));
      await _settle(t);
      expect(_views(t).single.$2, closeTo(shown / kPdfBody, .001));
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('화면을 돌리거나 접어도 보던 언저리에 있다', (t) async {
    _size(t, _openTall);
    final (s, b) = await _book(t, [
      {'pdf': _pdf(253, 60), 'solutionPdf': _pdf(253, 1600)},
      {},
    ]);
    await _open(t, s, b);
    await _swipe(t, 1);
    await _swipe(t, 1);
    final before = _views(t).last.$1;
    _size(t, _openWide);
    await _settle(t);
    final after = _views(t).last.$1;
    expect(after.y0, lessThan(before.y1));
    expect(after.y1, greaterThan(before.y0 - 200));
    expect(find.textContaining('N01-1번'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
