// 풀이 화면: 저장된 필기의 자리, 답칸 읽기, 옆 도구.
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
import 'package:study_app/ink/ink_rail.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/widgets/answer_math.dart';
import 'package:study_app/widgets/math_text.dart';
import 'package:study_app/widgets/problem_card.dart';

Problem _p(String id, String stem, {Map<String, dynamic> more = const {}}) => Problem.fromJson(
    {'id': id, 'stem': stem, 'answer': '3', ...more},
    subjectId: 'em1', subjectName: '공업수학1');

final _a = _p('a', r'다항식 $f(x)=x^3-4x+3$ 을 $x-2$ 로 나누었을 때의 나머지를 구하시오.', more: {'points': 3});
final _b = _p('b', '짧은 문제', more: {'points': 0});
final _c = _p('c', '속력을 구하시오. ' * 6, more: {'points': 0, 'answerUnit': 'm/s'});
final _d = _p('d', '고르시오.', more: {
  'points': 0,
  'type': 'choice',
  'choices': ['1', '2', '3', '4', '5'],
});

const _wide = Size(1480, 924), _tall = Size(924, 1480), _phone = Size(360, 780);

Future<AppState> _open(WidgetTester tester, Size size, List<Problem> ps,
    {String mode = 'practice', int? limit, Map<String, InkDocument> drafts = const {}}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => SolveScreen.recognizerForTest = null);
  final app = (await tester.runAsync(() async {
    // 앞 시험에서 쓴 펜 때문에 손바닥 막기(실제 시계 450ms)가 남아 있으면 손가락 탭이 무시된다. 풀린 다음에 시작한다.
    while (InkCanvas.penBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
    await a.init();
    for (final e in drafts.entries) {
      await a.saveDraft(e.key, e.value);
    }
    return a;
  }))!;
  await tester.pumpWidget(AppScope(
    state: app,
    child: MaterialApp(
      theme: AppTheme.light(),
      home: SolveScreen(title: '시험용', problems: ps, mode: mode, timeLimitMs: limit),
    ),
  ));
  await _settle(tester);
  return app;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

/// 손바닥 막기(실제 시계 450ms)가 풀릴 때까지.
Future<void> _penRest(WidgetTester tester) =>
    tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));

InkCanvasState _canvas(WidgetTester t) => t.state<InkCanvasState>(find.byType(InkCanvas));
InkController _ink(WidgetTester t) => _canvas(t).c;
ExamSheetKeys _keys(WidgetTester t) => t.widget<ProblemSheet>(find.byType(ProblemSheet)).keys;

/// 화면에 그려진 것의 자리를 종이 좌표(너비 [kPageWidth])로.
Rect _onPage(WidgetTester t, Finder f) {
  final canvas = t.getTopLeft(find.byType(InkCanvas));
  final r = t.getRect(f);
  return Rect.fromPoints(_canvas(t).toPage(r.topLeft - canvas), _canvas(t).toPage(r.bottomRight - canvas));
}

Offset _screen(WidgetTester t, Offset page) {
  final origin = _canvas(t).toPage(Offset.zero);
  return t.getTopLeft(find.byType(InkCanvas)) + (page - origin) * _canvas(t).scale;
}

Future<void> _pen(WidgetTester t, List<Offset> page) async {
  final g = await t.startGesture(_screen(t, page.first), kind: PointerDeviceKind.stylus);
  for (final p in page.skip(1)) {
    await g.moveTo(_screen(t, p));
  }
  await g.up();
  await t.pump();
}

InkStroke _stroke(String id, Offset at) => InkStroke(id: id, tool: InkTool.pen, color: 0xFF1B2A4A, width: 3, startedAt: 0, points: [
      for (var i = 0; i < 6; i++) InkPoint(at.dx + i * 2, at.dy + i * 2, .5, i * 10),
    ]);

void _contains(Rect now, Rect old, String why) {
  expect(now.left, closeTo(old.left, .6), reason: '$why 왼쪽');
  expect(now.top, closeTo(old.top, .6), reason: '$why 위');
  expect(now.right, greaterThanOrEqualTo(old.right - .6), reason: '$why 오른쪽');
  expect(now.bottom, greaterThanOrEqualTo(old.bottom - .6), reason: '$why 아래');
}

class _NoPdf implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double k) async => null;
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
  // 아래 숫자는 화면을 바꾸기 전 코드에서 잰 답칸 자리(종이 좌표)다. 저장된 필기는 이 자리에 쓰여 있다.
  group('저장된 필기의 자리', () {
    for (final (name, size, p, box) in [
      ('가로 두 줄 문제', _wide, _a, const Rect.fromLTRB(78.3, 215.0, 290.1, 281.8)),
      ('가로 한 줄 문제', _wide, _b, const Rect.fromLTRB(78.3, 158.5, 290.1, 225.3)),
      ('가로 단위', _wide, _c, const Rect.fromLTRB(78.3, 215.0, 290.1, 281.8)),
      ('세로 세 줄 문제', _tall, _a, const Rect.fromLTRB(122, 423, 447.7, 527)),
      ('세로 한 줄 문제', _tall, _b, const Rect.fromLTRB(122, 247, 447.7, 351)),
      ('세로 단위', _tall, _c, const Rect.fromLTRB(122, 423, 355.7, 527)),
    ]) {
      testWidgets('$name: 답칸의 왼쪽 위는 그대로고 예전 칸을 덮는다', (tester) async {
        await _open(tester, size, [p]);
        _contains(_keys(tester).answerRect!, box, name);
      });
    }

    testWidgets('문제 글과 선지도 예전 자리', (tester) async {
      await _open(tester, _wide, [_d]);
      final r = _onPage(tester, find.byKey(const Key('choice-1')));
      expect(r.left, closeTo(74.5, .6));
      expect(r.top, closeTo(161.1, .6));
      expect(r.width, closeTo(74.1, .6));
    });

    testWidgets('폰: 예전 필기가 있으면 예전 배치로 연다', (tester) async {
      await _open(tester, _phone, [_a], drafts: {
        'a': InkDocument(strokes: [_stroke('s', const Offset(160, 320))])
      });
      _contains(_keys(tester).answerRect!, const Rect.fromLTRB(122, 291, 452, 395), '폰');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('도구가 자리를 차지한 만큼 확대율만 바뀌고, 쓴 자리는 종이 좌표 그대로 저장된다', (tester) async {
      await _open(tester, _wide, [_a]);
      final canvas = tester.getRect(find.byType(InkCanvas));
      final rail = tester.getRect(find.byKey(const Key('rail-pen')));
      expect(canvas.right, lessThanOrEqualTo(rail.left), reason: '도구가 종이를 가리지 않는다');
      expect(_canvas(tester).scale, closeTo(canvas.width / kPageWidth, .001));
      await _pen(tester, [for (var i = 0; i < 8; i++) Offset(700.0 + i * 5, 300)]);
      final s = _ink(tester).strokes.single;
      expect(s.points.first.x, closeTo(700, 1));
      expect(s.points.first.y, closeTo(300, 1));
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('원본 PDF 객관식: 누른 글자의 선지가 골라진다 (옆 선지가 가로채지 않는다)', (tester) async {
    PdfRasterizer.current = _NoPdf();
    addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    final pdf = _p('pdf', '원본', more: {
      'type': 'choice',
      'pdf': {
        'doc': 'none',
        'page': 1,
        'rect': [40, 44, 262, 200],
        'choices': [
          for (var i = 0; i < 5; i++) [48 + i * 42, 180, 57 + i * 42, 189]
        ],
      },
    });
    await _open(tester, _wide, [pdf]);
    for (var i = 4; i >= 0; i--) {
      final area = tester.getRect(find.byKey(Key('choice-${i + 1}')));
      await tester.tapAt(area.topLeft + Offset(12.5 + i * 42, 140.5) * (area.width / 222));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('${i + 1}번 선택'), findsOneWidget);
    }
  });

  group('답칸', () {
    testWidgets('예전 칸 안의 획만 답으로 읽고, 넓어진 자리의 예전 풀이는 답이 아니다', (tester) async {
      final read = <List<String>>[];
      SolveScreen.recognizerForTest = (p, strokes) async {
        read.add([for (final s in strokes) s.id]);
        return ['3'];
      };
      final now = await _open(tester, _wide, [_a], drafts: {
        'a': InkDocument(strokes: [_stroke('답', const Offset(150, 240)), _stroke('풀이', const Offset(340, 240))])
      });
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(_keys(tester).answerRect!.contains(const Offset(340, 240)), isTrue, reason: '새 칸은 여기까지 넓다');
      expect(read, isNotEmpty);
      expect(read.last, ['답']);
      // 새로 쓴 것은 넓어진 자리에서도 답이다
      await _pen(tester, [for (var i = 0; i < 8; i++) Offset(300.0 + i * 3, 240 + i * 2)]);
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(read.last.length, 2);
      expect(read.last, isNot(contains('풀이')));
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      final saved = (await tester.runAsync(() => now.loadDraft('a')))!;
      expect(saved.notAnswer, {'풀이'}, reason: '다시 열어도 답이 아니다');
    });

    testWidgets('읽은 값은 수식으로, 필기를 가리지 않게. 다른 후보를 누르면 바뀐다', (tester) async {
      SolveScreen.recognizerForTest = (p, _) async => ['3/8', '3/3', '8/3', '8/8', '1'];
      final app = await _open(tester, _wide, [_a]);
      final box = _keys(tester).answerRect!;
      for (final right in [false, true]) {
        final x = right ? box.right - 60 : box.left + 20;
        await _pen(tester, [for (var i = 0; i < 10; i++) Offset(x + i * 4, box.top + 15 + i * 6)]);
        await tester.pump(const Duration(seconds: 1));
        await _settle(tester);
        final answer = find.byKey(const Key('recognized-answer'));
        expect(answer, findsOneWidget);
        final at = _onPage(tester, answer);
        for (final s in _ink(tester).strokes) {
          expect(at.overlaps(s.bounds), isFalse, reason: '오른쪽까지 씀=$right');
        }
      }
      final math = tester.widget<MathText>(find.descendant(
          of: find.byKey(const Key('recognized-answer')), matching: find.byType(MathText), matchRoot: true));
      expect(math.source, contains(r'\frac{3}{8}'));
      expect(find.byKey(const Key('cand-2')), findsOneWidget);
      expect(find.byKey(const Key('cand-3')), findsNothing, reason: '다른 후보는 셋까지');
      await _penRest(tester);
      await tester.tap(find.byKey(const Key('cand-1')), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('submit')), warnIfMissed: false);
      await _settle(tester);
      expect(app.attempts.single.answer, '8/3');
      expect(find.byKey(const Key('grade-result')), findsOneWidget);
    });

    testWidgets('배점은 적힌 때만, 과목명만, 반짝이 없음', (tester) async {
      await _open(tester, _wide, [_p('e', '배점이 적혀 있지 않은 문제', more: {'difficulty': 4}), _a]);
      expect(find.textContaining('점]', findRichText: true), findsNothing);
      expect(find.textContaining('영역', findRichText: true), findsNothing);
      expect(find.byIcon(Icons.auto_awesome), findsNothing);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
      await tester.tap(find.byKey(const Key('next')));
      await _settle(tester);
      expect(find.textContaining('[3점]', findRichText: true), findsOneWidget);
    });

    test('답 글자 → 수식', () {
      expect(answerMath('3/8'), r'$\frac{3}{8}$');
      expect(answerMath('12'), r'$12$');
      expect(answerMath('참'), '참');
      expect(answerMath(r'$x$'), r'$x$');
      expect(answerMath('(√3)/2'), allOf(contains(r'\frac'), contains(r'\sqrt{3}')));
      expect(answerMath('3π/4'), allOf(contains(r'\frac{3\pi'), contains('4')));
    });
  });

  group('옆 도구', () {
    testWidgets('고른 도구를 다시 누르면 선택 판, 종이를 만지면 닫힌다', (tester) async {
      await _open(tester, _wide, [_a]);
      final s = _ink(tester).settings;
      await tester.tap(find.byKey(const Key('rail-pen')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('rail-panel')), findsOneWidget);
      final color = s.palette.last;
      await tester.tap(find.byKey(Key('panel-color-${color.toRadixString(16)}')));
      await tester.pump();
      expect(s.penColor, color);
      await tester.tapAt(_screen(tester, const Offset(700, 500)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('rail-panel')), findsNothing);

      await tester.tap(find.byKey(const Key('rail-eraser')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ink(tester).tool, InkTool.eraser);
      expect(find.byKey(const Key('rail-panel')), findsNothing, reason: '처음 누르면 고르기만');
      await tester.tap(find.byKey(const Key('rail-eraser')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('부분 지우개'));
      await tester.pump();
      expect(s.eraserMode, EraserMode.area);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('더보기에 나머지 기능이 모두 있다', (tester) async {
      await _open(tester, _wide, [_a]);
      await tester.tap(find.byKey(const Key('rail-more')));
      await tester.pump(const Duration(milliseconds: 300));
      for (final t in ['힌트', '북마크', '전체화면 끄기', '나가기', '함수 그리기', '화면 맞춤', '종이', '무지', '줄', '모눈', '점', '손가락으로 쓰기', '필압 사용', '이 페이지 필기 모두 지우기']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      expect(find.byKey(const Key('rail-redo')), findsOneWidget);
    });

    testWidgets('올가미로 고른 필기: 복제·삭제', (tester) async {
      await _open(tester, _wide, [_a]);
      await _pen(tester, [for (var i = 0; i < 8; i++) Offset(700.0 + i * 5, 300)]);
      await _penRest(tester);
      await tester.tap(find.byKey(const Key('rail-lasso')));
      await tester.pump(const Duration(milliseconds: 300));
      await _pen(tester, const [
        Offset(660, 260), Offset(700, 255), Offset(780, 260), Offset(785, 300), Offset(780, 340), Offset(700, 345), Offset(660, 340), Offset(655, 300), Offset(660, 262),
      ]);
      await _penRest(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('복제'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ink(tester).strokes.length, 2);
      await tester.tap(find.text('삭제'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ink(tester).strokes.length, 1);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('쓰는 중에 도구에 닿은 손바닥은 무시한다', (tester) async {
      await _open(tester, _wide, [_a]);
      await _pen(tester, [for (var i = 0; i < 8; i++) Offset(700.0 + i * 5, 300)]);
      await tester.tap(find.byKey(const Key('rail-undo')));
      await tester.tap(find.byKey(const Key('rail-eraser')));
      await tester.tap(find.byKey(const Key('next')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ink(tester).strokes.length, 1);
      expect(_ink(tester).tool, InkTool.pen);
      await _penRest(tester);
      await tester.tap(find.byKey(const Key('rail-undo')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ink(tester).strokes, isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('문제 번호로 이동, 진행선', (tester) async {
      await _open(tester, _wide, [_a, _b, _c, _d]);
      expect(find.byKey(const Key('progress-line')), findsOneWidget);
      await tester.tap(find.byKey(const Key('jump')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('jump-4')));
      await _settle(tester);
      expect(find.text('4 / 4'), findsOneWidget);
      expect(find.byKey(const Key('choice-1')), findsOneWidget);
    });

    for (final (name, size) in [('가로', _wide), ('세로', _tall), ('폰', _phone)]) {
      testWidgets('$name: 누르는 자리는 44 이상, 화면 안에', (tester) async {
        await tester.runAsync(_loadFonts); // 시험용 네모 글꼴은 실제보다 훨씬 넓다 (글꼴이 남으므로 이 묶음은 맨 끝)
        await _open(tester, size, [_a, _b], mode: 'exam', limit: 600000);
        for (final k in ['rail-pen', 'rail-highlighter', 'rail-eraser', 'rail-lasso', 'rail-undo', 'rail-more', 'jump', 'prev', 'next', 'exam-finish']) {
          final r = tester.getRect(find.byKey(Key(k)));
          expect(r.width, greaterThanOrEqualTo(43.9), reason: k);
          expect(r.height, greaterThanOrEqualTo(43.9), reason: k);
          expect((Offset.zero & size).contains(r.topLeft) && r.right <= size.width && r.bottom <= size.height, isTrue, reason: k);
        }
        expect(InkSideTools.hit, 44);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
