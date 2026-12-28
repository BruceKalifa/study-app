// 풀이 화면: 손가락으로 밀어 넘기기, 개념으로 돌아가기, 채점 뒤 해설.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/result_screen.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/widgets/math_text.dart';
import 'package:study_app/widgets/problem_card.dart';

Problem _p(String id, [Map<String, dynamic> more = const {}]) => Problem.fromJson(
    {'id': id, 'stem': '문제 $id 의 값을 구하시오.', 'answer': '3', 'points': 0, ...more},
    subjectId: 'em1', subjectName: '공업수학1');
Problem _choice(String id, [Map<String, dynamic> more = const {}]) =>
    _p(id, {'type': 'choice', 'choices': ['1', '2', '3', '4', '5'], ...more});

const _sol = {'solution': '이렇게 풀어요.'};
const _tablet = Size(1480, 924), _fold = Size(823, 707), _foldTall = Size(707, 823), _phone = Size(369, 905), _phoneWide = Size(905, 369);

Future<AppState> _open(WidgetTester t, List<Problem> ps,
    {Size size = _tablet,
    String mode = 'practice',
    String? back,
    bool solution = false,
    bool pick = false,
    bool advance = false,
    ProblemBank? bank,
    EndlessFeed? feed,
    Map<String, InkDocument> drafts = const {}}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(() => SolveScreen.recognizerForTest = null);
  final app = (await t.runAsync(() async {
    while (InkCanvas.penBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final a = AppState(storage: MemoryStorage(), baseBank: bank ?? ProblemBank(const []), enableLive: false, autoSyncBooks: false);
    await a.init();
    a.settings
      ..gradeOnPick = pick
      ..autoAdvance = advance;
    for (final e in drafts.entries) {
      await a.saveDraft(e.key, e.value);
    }
    return a;
  }))!;
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(AppScope(
    state: app,
    child: MaterialApp(
      theme: AppTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => SolveScreen.open(context,
                  title: '시험용', problems: ps, mode: mode, feed: feed, backLabel: back, solutionAfterGrade: solution),
              child: const Text('개념 읽기'),
            ),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.text('개념 읽기'));
  await _settle(t);
  return app;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 150));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  // 책장이 다 넘어가고, 덮어 둔 종이가 걷힐 때까지
  for (var i = 0; i < 120 && _turnBusy(t); i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

bool _turnBusy(WidgetTester t) {
  final f = find.byType(InkCanvas);
  return f.evaluate().isNotEmpty && t.state<InkCanvasState>(f.first).motion.busy;
}

/// 앞 시험·앞 글씨의 펜 때문에 손가락을 손바닥으로 보지 않게.
Future<void> _penRest(WidgetTester t) => t.runAsync(() async {
      while (InkCanvas.penBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

/// 종이 위 글자는 종이가 누름을 받는다 (warnIfMissed 끔).
Future<void> _tap(WidgetTester t, Finder f) => t.tap(f, warnIfMissed: false);

int _id = 900;

/// 종이를 옆으로 민다 (dir 1 = 왼쪽으로 밀어 다음). [settle] 이 아니면 넘어간 바로 뒤에 돌아온다.
Future<void> _swipe(WidgetTester t, int dir, {bool settle = true}) async {
  await _penRest(t);
  final paper = t.getRect(find.byType(InkCanvas));
  final g = await t.startGesture(paper.center + Offset(dir * paper.width * .3, paper.height * .2), pointer: ++_id);
  for (var i = 0; i < 6; i++) {
    await g.moveBy(Offset(-dir * paper.width * .1, 0));
    await t.pump(const Duration(milliseconds: 8));
  }
  await g.up();
  if (settle) {
    await _settle(t);
  } else {
    await t.pump();
    for (var i = 0; i < 60 && _canvas(t).turning; i++) {
      await t.pump(const Duration(milliseconds: 16)); // 책장이 넘어가고 새 종이가 온다
    }
  }
}

InkCanvasState _canvas(WidgetTester t) => t.state<InkCanvasState>(find.byType(InkCanvas));
InkController _ink(WidgetTester t) => _canvas(t).c;
ProblemSheet _sheet(WidgetTester t) => t.widget<ProblemSheet>(find.byType(ProblemSheet).first); // 넘기는 동안에는 비치는 문제지가 뒤에 하나 더 있다
String _now(WidgetTester t) => _sheet(t).problem.id;

Offset _screen(WidgetTester t, Offset page) {
  final origin = _canvas(t).toPage(Offset.zero);
  return t.getTopLeft(find.byType(InkCanvas)) + (page - origin) * _canvas(t).scale;
}

Future<void> _write(WidgetTester t, Offset page) async {
  final g = await t.startGesture(_screen(t, page), kind: PointerDeviceKind.stylus, pointer: ++_id);
  for (var i = 1; i < 8; i++) {
    await g.moveTo(_screen(t, page + Offset(i * 4, i * 3)));
  }
  await g.up();
  await t.pump();
}

InkDocument _doc(String id, Offset at, {int sheet = 0}) => InkDocument(sheet: sheet, strokes: [
      InkStroke(id: id, tool: InkTool.pen, color: 0xFF1B2A4A, width: 3, startedAt: 0, points: [
        for (var i = 0; i < 6; i++) InkPoint(at.dx + i * 2, at.dy + i * 2, .5, i * 10),
      ])
    ]);

Finder _solution() => find.textContaining('이렇게 풀어요', findRichText: true);

class _NoPdf implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double k) async => null;
}

class _WhitePdf implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double k) async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawColor(Colors.white, BlendMode.src);
    return rec.endRecording().toImageSync(20, 10);
  }
}

Future<void> _loadFonts() async {
  final manifest = json.decode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest) {
    final loader = FontLoader((f as Map)['family'] as String);
    for (final font in f['fonts'] as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  group('밀어서 넘기기', () {
    for (final size in const [_tablet, _fold, _foldTall, _phoneWide]) {
      testWidgets('앞뒤로 넘기고, 양 끝에서는 결과도 시험 종료도 열리지 않는다 ($size)', (t) async {
        for (final mode in ['practice', 'exam']) {
          await _open(t, [_p('a'), _choice('b'), _p('c')], size: size, mode: mode);
          await _swipe(t, -1);
          expect(_now(t), 'a', reason: '첫 문제에서 이전은 없다');
          await _swipe(t, 1);
          expect(_now(t), 'b');
          await _swipe(t, 1);
          expect(_now(t), 'c');
          await _swipe(t, 1);
          expect(_now(t), 'c');
          expect(find.byType(ResultScreen), findsNothing);
          expect(find.text('시험을 마칠까요?'), findsNothing);
          await _swipe(t, -1);
          expect(_now(t), 'b');
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('폰 세로: 오른쪽 풀이 공간을 먼저 보고, 그 끝에서 한 번 더 밀면 다음 문제', (t) async {
      await _open(t, [_p('a'), _p('b')], size: _phone);
      await _swipe(t, 1);
      await _settle(t);
      expect(_now(t), 'a');
      expect(_canvas(t).toPage(Offset.zero).dx, closeTo(500, 1), reason: '풀이 공간');
      await _swipe(t, 1);
      expect(_now(t), 'b');
      expect(_canvas(t).toPage(Offset.zero).dx, 0, reason: '새 문제는 문제부터');
      await _swipe(t, -1);
      expect(_now(t), 'a');
    });

    testWidgets('무한 풀기: 끝에서 밀면 새 문제, 더 없으면 그대로', (t) async {
      final ps = [_p('a'), _p('b')];
      final bank = ProblemBank([
        Subject(id: 'em1', name: '공업수학1', color: 0xFF2F6BFF, problems: ps),
      ], workbooks: const [
        Workbook(id: 'w', title: '교재', course: 'em1', problemIds: ['a', 'b']),
      ]);
      final feed = EndlessFeed(workbookId: 'w')..seenFamilies.add('a');
      await _open(t, [ps.first], mode: 'endless', feed: feed, bank: bank);
      expect(t.widget<InkCanvas>(find.byType(InkCanvas)).peek!(t.element(find.byType(InkCanvas)), 1), isNull);
      await _swipe(t, 1);
      expect(_now(t), 'b');
      expect(find.text('2번째'), findsOneWidget);
      await _swipe(t, 1);
      await _settle(t);
      expect(_now(t), 'b');
      expect(find.byType(ResultScreen), findsNothing);
      await _swipe(t, -1);
      expect(_now(t), 'a');
    });

    testWidgets('빨리 연달아 밀어도 필기가 섞이거나 지워지지 않는다', (t) async {
      final app = await _open(t, [_p('a'), _p('b'), _p('c'), _p('d')],
          drafts: {for (final id in ['a', 'b', 'c', 'd']) id: _doc('$id-저장', const Offset(700, 400), sheet: 292)});
      await _write(t, const Offset(700, 200));
      final mine = _ink(t).strokes.last.id;
      for (final dir in [1, 1, 1, -1, -1, 1, -1, -1]) {
        await _swipe(t, dir, settle: false);
        final id = _now(t);
        for (final s in _ink(t).strokes) {
          expect(s.id == '$id-저장' || (id == 'a' && s.id == mine), isTrue, reason: '$id 에 ${s.id}');
        }
      }
      expect(_now(t), 'a');
      await _settle(t);
      expect(_ink(t).strokes.map((s) => s.id), containsAll(['a-저장', mine]));
      await _swipe(t, 1, settle: false);
      await _penRest(t);
      await _write(t, const Offset(760, 200)); // 넘어오자마자 쓴다
      final second = _ink(t).strokes.last.id;
      await _swipe(t, 1, settle: false);
      await _settle(t);
      for (final (id, want) in [('a', {'a-저장', mine}), ('b', {'b-저장', second}), ('c', {'c-저장'}), ('d', {'d-저장'})]) {
        final doc = await t.runAsync(() => app.loadDraft(id));
        expect({for (final s in doc!.strokes) s.id}, want, reason: id);
      }
    });

    testWidgets('밀어 넘어가는 사이에 다음 버튼을 누르면 한 번씩, 모두 두 장만 넘어간다', (t) async {
      await _open(t, [_p('a'), _p('b'), _p('c'), _p('d')]);
      await _penRest(t);
      final g = await t.startGesture(const Offset(1000, 500), pointer: ++_id);
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(-100, 0));
        await t.pump(const Duration(milliseconds: 8));
      }
      await g.up();
      await t.pump(const Duration(milliseconds: 40));
      await _tap(t, find.byKey(const Key('next')));
      await _settle(t);
      expect(_now(t), 'c');
    });

    testWidgets('답을 쓰자마자 넘겨도 읽고, 고르거나 고쳐 넣은 답은 돌아와도 그대로, 시간도 이어진다', (t) async {
      var reads = 0;
      SolveScreen.recognizerForTest = (p, _) async {
        reads++;
        return ['8', '3'];
      };
      await _open(t, [_p('a'), _p('b')], mode: 'exam');
      final box = _sheet(t).keys.answerRect!;
      await _write(t, box.topLeft + const Offset(30, 20));
      await _swipe(t, 1); // 600ms 가 되기 전에 넘긴다
      expect(_now(t), 'b');
      expect(_sheet(t).answerText, '');
      await _swipe(t, -1);
      expect(_sheet(t).answerText, '8');
      expect(find.text('시험 종료 1/2'), findsOneWidget);
      await _tap(t, find.byKey(const Key('cand-0')));
      await _settle(t);
      expect(_sheet(t).answerText, '3');
      final before = reads;
      await _swipe(t, 1);
      await _swipe(t, -1);
      await t.pump(const Duration(seconds: 1));
      await _settle(t);
      expect(_sheet(t).answerText, '3');
      expect(reads, before, reason: '같은 필기는 다시 읽지 않는다');
      expect(_sheet(t).answerBoxEmpty, isFalse);
    });

    testWidgets('시험: 밀어서 넘기며 답한 결과가 버튼으로 넘긴 것과 같다', (t) async {
      Future<List<(String, String, bool, String)>> run(bool swipe) async {
        final ps = [_choice('a'), _choice('b'), _choice('c')];
        final app = await _open(t, ps, mode: 'exam');
        for (final (i, pick) in [3, 2, 3].indexed) {
          await _tap(t, find.byKey(Key('choice-$pick')));
          await t.pump();
          if (i == 2) break;
          swipe ? await _swipe(t, 1) : await _tap(t, find.byKey(const Key('next')));
          await _settle(t);
        }
        if (swipe) await _swipe(t, 1); // 끝에서 더 밀어도 그대로
        expect(app.attempts, isEmpty);
        await _tap(t, find.byKey(const Key('exam-finish')));
        await _settle(t);
        await _tap(t, find.byKey(const Key('exam-finish-ok')));
        await _settle(t);
        await _settle(t);
        expect(find.byType(ResultScreen), findsOneWidget);
        final out = [for (final a in app.attempts) (a.problemId, a.answer, a.correct, a.mode)];
        await t.pumpWidget(const SizedBox());
        return out;
      }

      final a = await run(true), b = await run(false);
      expect(a, b);
      expect(a.map((x) => x.$3), [true, false, true]);
    });

    testWidgets('채점한 문제로 돌아와도 필기와 채점 표시가 남아 있다', (t) async {
      await _open(t, [_choice('a'), _p('b')]);
      await _write(t, const Offset(700, 300));
      final id = _ink(t).strokes.single.id;
      await _penRest(t);
      await _tap(t, find.byKey(const Key('choice-3')));
      await t.pump();
      await _tap(t, find.byKey(const Key('submit')));
      await _settle(t);
      expect(_sheet(t).markDrawn, isFalse);
      await _swipe(t, 1);
      expect(_ink(t).strokes, isEmpty);
      await _swipe(t, -1);
      expect(_ink(t).strokes.single.id, id);
      expect(_sheet(t).mark, isTrue);
      expect(_sheet(t).markDrawn, isTrue, reason: '표시를 다시 그리는 움직임은 없다');
    });
  });

  group('넘기는 동안 비치는 문제지', () {
    testWidgets('넘긴 뒤 화면과 같은 자리에, 저장된 필기의 배치로', (t) async {
      final ps = [_choice('a'), _p('b'), _choice('c')];
      // b 는 폰(배치 10)에서, c 는 폴드(12)에서 쓴 필기다
      final app = await _open(t, ps, drafts: {
        'b': _doc('b1', const Offset(700, 300), sheet: 10),
        'c': _doc('c1', const Offset(700, 300), sheet: 12),
      });
      await _tap(t, find.byKey(const Key('choice-2')));
      await _swipe(t, 1);
      expect(_now(t), 'b');
      final canvas = t.widget<InkCanvas>(find.byType(InkCanvas));
      final ctx = t.element(find.byType(InkCanvas));
      final prev = canvas.peek!(ctx, -1)!, next = canvas.peek!(ctx, 1)!;

      Map<String, Rect> places() => {
            for (final k in ['choice-1', 'choice-5', 'submit']) k: _sheet(t).keys.rectOf(_keyOf(t, k)) ?? Rect.zero,
          };
      await _swipe(t, 1);
      final c = places();
      await _swipe(t, -1);
      await _swipe(t, -1);
      final a = places();
      await t.pumpWidget(const SizedBox());

      for (final (w, want, strokes, picked) in [(prev, a, 0, 2), (next, c, 1, null)]) {
        await t.pumpWidget(AppScope(
          state: app,
          child: MaterialApp(theme: AppTheme.light(), home: Align(alignment: Alignment.topLeft, child: w)),
        ));
        expect(places(), want);
        expect(_sheet(t).selectedChoice, picked);
        expect(
            find.byWidgetPredicate((x) => x is CustomPaint && '${x.painter.runtimeType}' == '_StoredInk'), findsNWidgets(strokes));
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('개념으로 돌아가는 쪽은 빈 종이, 지금 문제지와 키를 나눠 쓰지 않는다', (t) async {
      await _open(t, [_p('a'), _p('b')], back: '개념으로');
      final canvas = t.widget<InkCanvas>(find.byType(InkCanvas));
      final ctx = t.element(find.byType(InkCanvas));
      expect(canvas.peek!(ctx, -1), isNull);
      // 지금 화면 위에 함께 놓아도 GlobalKey 가 겹치지 않고, 답칸·버튼은 지금 문제의 것이다
      final entry = OverlayEntry(builder: (_) => Positioned(left: 0, top: 0, child: canvas.peek!(ctx, 1)!));
      Overlay.of(ctx).insert(entry);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byType(ProblemSheet), findsNWidgets(2));
      entry.remove();
      await t.pump();
      expect(_now(t), 'a');
      entry.dispose();
    });
  });

  group('개념에서 연 풀이', () {
    testWidgets('잘못 열었다 바로 돌아가면 아무 기록도 남지 않는다 (버튼 · 밀기)', (t) async {
      for (final swipe in [false, true]) {
        final app = await _open(t, [_p('a', _sol), _p('b')], back: '개념으로', solution: true);
        expect(find.byKey(const Key('prev')), findsNothing);
        swipe ? await _swipe(t, -1) : await _tap(t, find.byKey(const Key('back-to-reading')));
        await _settle(t);
        await _settle(t);
        expect(find.byType(SolveScreen), findsNothing);
        expect(find.text('개념 읽기'), findsOneWidget);
        expect(app.attempts, isEmpty);
        expect(app.states.values.where((s) => s.attempts > 0 || s.inWrongNote), isEmpty);
        expect(await t.runAsync(() => app.loadDraft('a')), isNull);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('둘째 문제부터는 이전도 있고, 돌아가기는 바로 개념으로', (t) async {
      await _open(t, [_p('a'), _p('b')], back: '개념으로');
      await _swipe(t, 1);
      expect(find.byKey(const Key('prev')), findsOneWidget);
      await _swipe(t, -1);
      expect(_now(t), 'a');
      await _swipe(t, 1);
      await _tap(t, find.byKey(const Key('back-to-reading')));
      await _settle(t);
      expect(find.byType(SolveScreen), findsNothing);
    });

    testWidgets('결과 화면에서 뒤로 가면 개념', (t) async {
      await _open(t, [_choice('a')], back: '개념으로');
      await _tap(t, find.byKey(const Key('choice-3')));
      await t.pump();
      await _tap(t, find.byKey(const Key('submit')));
      await _settle(t);
      await _tap(t, find.byKey(const Key('next')));
      await _settle(t);
      await _settle(t);
      expect(find.byType(ResultScreen), findsOneWidget);
      Navigator.of(t.element(find.byType(ResultScreen))).pop();
      await _settle(t);
      await _settle(t);
      expect(find.byType(SolveScreen), findsNothing);
      expect(find.byType(ResultScreen), findsNothing);
      expect(find.text('개념 읽기'), findsOneWidget);
    });
  });

  group('채점 뒤 해설', () {
    testWidgets('맞아도 틀려도 채점 표시가 보인 뒤 열리고, 보는 동안 공부시간은 멈춘다', (t) async {
      for (final pick in [3, 1]) {
        final app = await _open(t, [_choice('a', _sol), _p('b')], solution: true, advance: true);
        await _tap(t, find.byKey(Key('choice-$pick')));
        await t.pump();
        expect(app.studyClock.running, isTrue);
        await _tap(t, find.byKey(const Key('submit')));
        await t.pump(const Duration(milliseconds: 500));
        expect(_solution(), findsNothing, reason: '채점 표시를 먼저 본다');
        expect(find.byKey(const Key('grade-result')), findsOneWidget);
        await t.pump(const Duration(milliseconds: 250));
        await _settle(t);
        expect(_solution(), findsOneWidget);
        expect(app.studyClock.running, isFalse);
        await t.pump(const Duration(seconds: 2));
        await _settle(t);
        expect(_solution(), findsOneWidget, reason: '자동으로 다음 문제로 넘어가지 않는다');
        Navigator.of(t.element(_solution())).pop();
        await _settle(t);
        await t.pump(const Duration(seconds: 2));
        expect(_now(t), 'a');
        expect(app.attempts, hasLength(1));
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('다시 풀어 채점해도 열린다', (t) async {
      await _open(t, [_choice('a', _sol)], solution: true, pick: true);
      for (final pick in [1, 3]) {
        await _tap(t, find.byKey(Key('choice-$pick')));
        await t.pump(const Duration(milliseconds: 750));
        await _settle(t);
        expect(_solution(), findsOneWidget);
        Navigator.of(t.element(_solution())).pop();
        await _settle(t);
        if (pick == 1) {
          await _tap(t, find.byKey(const Key('retry')));
          await _settle(t);
        }
      }
    });

    testWidgets('서술형은 스스로 채점을 마친 뒤', (t) async {
      final app = await _open(t, [_p('e', {'type': '서술형', ..._sol})], solution: true);
      await _tap(t, find.byKey(const Key('self-grade')));
      await _settle(t);
      await t.ensureVisible(find.byKey(const Key('essay-level-2')));
      await _tap(t, find.byKey(const Key('essay-level-2')));
      await t.pump();
      await _tap(t, find.byKey(const Key('essay-confirm')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('grade-result')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400));
      await _settle(t);
      expect(find.byKey(const Key('essay-confirm')), findsNothing);
      expect(_solution(), findsOneWidget);
      expect(app.attempts, hasLength(1));
    });

    testWidgets('해설이 없거나, 시험이거나, 그 사이 넘기거나 나가면 열지 않는다', (t) async {
      Future<void> grade() async {
        await _tap(t, find.byKey(const Key('choice-3')));
        await t.pump();
        await _tap(t, find.byKey(const Key('submit')));
        await t.pump(const Duration(milliseconds: 100));
      }

      Future<void> later() async {
        await t.pump(const Duration(seconds: 1));
        await _settle(t);
      }

      await _open(t, [_choice('a')], solution: true);
      await grade();
      await later();
      expect(find.byType(BottomSheet), findsNothing);

      await _open(t, [_choice('x', _sol)], solution: true, mode: 'exam', pick: true);
      await _tap(t, find.byKey(const Key('choice-3')));
      await later();
      expect(find.byType(BottomSheet), findsNothing);

      await _open(t, [_choice('a', _sol), _p('b', _sol)], solution: true);
      await grade();
      await _swipe(t, 1, settle: false);
      await later();
      expect(_now(t), 'b');
      expect(find.byType(BottomSheet), findsNothing);

      await _open(t, [_choice('a', _sol)], solution: true, back: '개념으로');
      await grade();
      await _tap(t, find.byKey(const Key('back-to-reading')));
      await later();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('개념 읽기'), findsOneWidget);
    });

    testWidgets('넘기는 중이면 기다렸다가, 제자리로 돌아온 뒤 연다', (t) async {
      await _open(t, [_choice('a', _sol), _p('b')], solution: true);
      await _tap(t, find.byKey(const Key('choice-3')));
      await t.pump();
      await _tap(t, find.byKey(const Key('submit')));
      await t.pump();
      final g = await t.startGesture(const Offset(1000, 600), pointer: ++_id);
      for (var i = 0; i < 5; i++) {
        await g.moveBy(const Offset(-30, 0));
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(_solution(), findsNothing);
      await g.cancel();
      await _settle(t); // 책장이 되돌아오고
      await _settle(t); // 해설이 열린다
      expect(_now(t), 'a');
      expect(_solution(), findsOneWidget);
    });
  });

  testWidgets('막 그린 원본 PDF 문항은 다시 열 때 하얗게 비지 않는다', (t) async {
    PdfRasterizer.current = _WhitePdf();
    addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    Widget view(int page) => MaterialApp(
        home: Center(child: SizedBox(width: 200, child: PdfRegionView(doc: 'x', page: page, rect: const PdfBox(0, 0, 100, 50)))));
    for (final (page, ready) in [(1, false), (2, false), (1, true), (2, true)]) {
      await t.pumpWidget(view(page));
      expect(find.byType(RawImage), ready ? findsOneWidget : findsNothing, reason: '$page');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      expect(find.byType(RawImage), findsOneWidget);
      if (page == 2) await t.pumpWidget(const SizedBox());
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('해설에 넘기는 글자 크기는 화면에 보이는 문제 글자 크기다', (t) async {
    PdfRasterizer.current = _NoPdf();
    addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    Map<String, dynamic> pdf(double w) => {
          'pdf': {'doc': 'none', 'page': 1, 'rect': [40, 44, 40 + w, 200]},
        };
    final ps = [_p('글'), _p('좁은', pdf(180)), _p('넓은', pdf(480)), _p('지문', {...pdf(480), 'passageId': 'x'})];
    final bank = ProblemBank([
      Subject(id: 'em1', name: '공업수학1', color: 0xFF2F6BFF, problems: ps, passages: const [
        Passage(id: 'x', title: '글', body: '지문입니다.'),
      ]),
    ]);
    double onScreen(Finder f) =>
        MatrixUtils.transformRect(t.renderObject(f).getTransformTo(null), const Rect.fromLTWH(0, 0, 100, 100)).width / 100;
    for (final size in const [_tablet, _fold, _foldTall, _phone, _phoneWide]) {
      await _open(t, ps, size: size, bank: bank);
      for (final p in ps) {
        final font = (t.state(find.byType(SolveScreen)) as dynamic).shownFont(p) as double;
        final region = p.pdf;
        final want = region == null
            ? 25 * onScreen(find.byWidgetPredicate((w) => w is MathText && w.source.startsWith('문제 ')))
            : 9.5 * t.getSize(find.byType(PdfRegionView)).width * onScreen(find.byType(PdfRegionView)) / region.rect.width;
        expect(font, closeTo(want, .01), reason: '$size ${p.id}');
        _canvas(t).setZoom(3); // 확대해 둔 것은 셈에 넣지 않는다
        await t.pump();
        expect((t.state(find.byType(SolveScreen)) as dynamic).shownFont(p), closeTo(font, .01));
        _canvas(t).resetView();
        await t.pump();
        if (p != ps.last) await _tap(t, find.byKey(const Key('next')));
        await _settle(t);
      }
      await t.pumpWidget(const SizedBox());
    }
  });

  // 글꼴이 남으므로 맨 끝
  for (final size in const [_tablet, _fold, _foldTall, _phone, _phoneWide]) {
    testWidgets('개념에서 연 아래 줄: 넘치지 않고 글자도 거의 제 크기, 누르는 자리 44 ($size)', (t) async {
      await t.runAsync(_loadFonts);
      await _open(t, [for (var i = 0; i < 12; i++) _choice('q$i', _sol)], size: size, back: '개념으로');
      for (var i = 0; i < 12; i++) {
        final keys = ['back-to-reading', 'jump', if (i > 0) 'prev', 'next'];
        for (final k in keys) {
          final r = t.getRect(find.byKey(Key(k)));
          expect(r.height, greaterThanOrEqualTo(43), reason: '$k $i');
          expect(r.width, greaterThanOrEqualTo(43), reason: '$k $i');
          expect(r.left >= 0 && r.right <= size.width && r.bottom <= size.height, isTrue, reason: '$k $i');
        }
        expect(t.takeException(), isNull);
        if (i < 11) await _tap(t, find.byKey(const Key('next')));
        await _settle(t);
      }
    });
  }
}

/// 문제지 안 자리의 GlobalKey.
GlobalKey _keyOf(WidgetTester t, String k) {
  final keys = _sheet(t).keys;
  if (k.startsWith('choice-')) return keys.choices[int.parse(k.substring(7)) - 1];
  final e = find.ancestor(of: find.byKey(Key(k)), matching: find.byWidgetPredicate((w) => w is KeyedSubtree && w.key is GlobalKey));
  return t.widget(e.first).key! as GlobalKey;
}
