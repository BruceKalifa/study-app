// 풀이 화면을 실제 글꼴로 PNG 로 뽑는다 (눈으로 볼 때만: SHOTS=1). 결과는 ci-out/shots/solve/.
// 문항은 모두 이 파일에서 지어낸 시험용이다 (교재 내용 아님).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/solve_screen.dart';

import 'support/turn.dart';

final GlobalKey _boundary = GlobalKey();

Problem _p(String id, Map<String, dynamic> j) =>
    Problem.fromJson({'id': id, ...j}, subjectId: 'eng-math', subjectName: '공업수학1');

final _short = _p('s1', {
  'stem': r'다항식 $f(x)=x^3-4x+3$ 을 $x-2$ 로 나누었을 때의 나머지를 구하시오.',
  'answer': '3',
  'unit': '다항식',
  'topic': '나머지 정리',
  'difficulty': 2,
  'solution': r'$f(2)=8-8+3=3$',
});
final _frac = _p('s2', {
  'stem': r'정적분 $\int_0^{\pi/3}\sin x\cos x\,dx$ 의 값을 구하시오.',
  'answer': '3/8',
  'unit': '적분법',
  'topic': '치환적분',
  'difficulty': 3,
  'points': 4,
});
final _unit = _p('s3', {
  'stem': '물체가 정지 상태에서 출발해 가속도 2 m/s² 로 3초 동안 움직였다. 나중 속력을 구하시오.',
  'answer': '6',
  'answerUnit': 'm/s',
  'unit': '운동',
  'topic': '등가속도 운동',
  'difficulty': 1,
});
final _choice = _p('c1', {
  'type': 'choice',
  'stem': r"미분방정식 $y'+2y=0$, $y(0)=3$ 의 해에 대하여 $y(1)$ 의 값은?",
  'choices': [r'$e^{-2}$', r'$2e^{-2}$', r'$3e^{-2}$', r'$3e^{-1}$', r'$3e^{2}$'],
  'answer': '3',
  'unit': '1계 미분방정식',
  'topic': '변수분리형',
  'difficulty': 2,
});
final _box = _p('c2', {
  'type': 'choice',
  'stem': '정사각행렬 A, B 에 대하여 〈보기〉에서 옳은 것만을 있는 대로 고른 것은?',
  'boxItems': [r'ㄱ. $\det(AB)=\det A\det B$', r'ㄴ. $AB=BA$', r'ㄷ. $(AB)^T=B^TA^T$'],
  'choices': ['ㄱ', 'ㄴ', 'ㄱ, ㄷ', 'ㄴ, ㄷ', 'ㄱ, ㄴ, ㄷ'],
  'answer': '3',
  'unit': '선형대수',
  'topic': '행렬식',
  'difficulty': 3,
});
final _long = _p('l1', {
  'stem': [
    r'질량 $m$ 인 물체가 용수철 상수 $k$ 인 용수철에 매달려 있고, 속도에 비례하는 저항 $cv$ 를 받는다. 물체의 변위 $y(t)$ 는 다음 미분방정식을 만족한다.',
    r"$$my''+cy'+ky=F_0\cos\omega t$$",
    r'여기서 $m=1$, $c=2$, $k=10$, $F_0=5$ 이고 외력의 각진동수는 $\omega=1$ 이다. 충분한 시간이 지나면 과도해는 사라지고 정상상태해만 남는다.',
    r'정상상태해를 $y_p(t)=A\cos t+B\sin t$ 로 놓고 미정계수법을 써서 $A$, $B$ 를 정할 수 있다. 이때 진폭은 $\sqrt{A^2+B^2}$ 로 주어진다.',
    r'또한 같은 계에서 외력의 각진동수를 $\omega$ 로 두면 진폭은 $\omega$ 의 함수가 되며, 이 함수가 최대가 되는 각진동수를 공진 각진동수라고 한다.',
    r'위의 조건에서 정상상태해의 진폭을 $R$ 이라 할 때, $R^2$ 의 값을 구하시오. (단, 처음 변위와 처음 속도는 모두 0 이다.)',
  ].join('\n'),
  'answer': '5/17',
  'unit': '2계 미분방정식',
  'topic': '강제진동',
  'difficulty': 4,
});
final _essay = _p('e1', {
  'type': '서술형',
  'stem': r"미분방정식 $y'+y=0$ 의 일반해를 구하는 과정을 서술하시오.",
  'answer': r'$y=Ce^{-x}$',
  'unit': '1계 미분방정식',
  'topic': '변수분리형',
});
final _pdf = _p('p1', {
  'type': 'choice',
  'stem': '원본 문항',
  'answer': '3',
  'unit': '벡터',
  'pdf': {
    'doc': 'fake',
    'page': 1,
    'rect': [40, 44, 262, 200],
    'choices': [
      for (var i = 0; i < 5; i++) [48 + i * 42, 180, 57 + i * 42, 189]
    ],
  },
});

/// PDF 대신 "원본처럼 생긴" 그림: 번호가 이미 찍혀 있다.
class _FakePdf implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double k) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(k);
    c.drawColor(Colors.white, BlendMode.src);
    void text(String t, double x, double y, [double w = 222]) {
      final tp = TextPainter(
          text: TextSpan(text: t, style: const TextStyle(fontFamily: AppTheme.serif, fontSize: 9.4, height: 1.7, color: Colors.black)),
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: w - x);
      tp.paint(c, Offset(x, y));
    }

    text('7.', 0, 2);
    text('세 벡터 a, b, c 가 일차독립일 때, 다음 중 항상 일차독립인 것은? (원본 PDF 모양을 흉내 낸 그림)', 14, 2);
    for (var i = 0; i < 5; i++) {
      text('${['①', '②', '③', '④', '⑤'][i]} ${i + 1}', 8.0 + i * 42, 132);
    }
    return rec.endRecording().toImageSync((rect.width * k).round(), (rect.height * k).round());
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

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 1200));
  await tester.runAsync(() async {
    final ro = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('ci-out/shots/solve')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  expect(tester.takeException(), isNull, reason: name);
}

Future<void> _open(WidgetTester tester, List<Problem> ps, {String mode = 'practice', int? limit, int at = 0, bool full = true}) async {
  final app = (await tester.runAsync(() async {
    final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
    await a.init();
    a.updateSettings((s) => s.fullscreenSolve = full);
    return a;
  }))!;
  await tester.pumpWidget(RepaintBoundary(
    key: _boundary,
    child: AppScope(
      state: app,
      child: MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: SolveScreen(title: '공업수학1 · 중간고사 대비', problems: ps, mode: mode, timeLimitMs: limit),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 500));
  for (var i = 0; i < at; i++) {
    await tapTurn(tester, 'next');
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _pen(WidgetTester tester, Offset origin, List<Offset> path) async {
  final g = await tester.startGesture(origin + path.first, kind: PointerDeviceKind.stylus);
  for (final p in path.skip(1)) {
    await g.moveTo(origin + p);
  }
  await g.up();
}

Future<void> _rest(WidgetTester tester) =>
    tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));

List<Offset> _arc(Offset c, double rx, double ry, double from, double to) => [
      for (var i = 0; i <= 14; i++)
        c + Offset(rx * math.cos(from + (to - from) * i / 14), ry * math.sin(from + (to - from) * i / 14))
    ];
List<Offset> _line(Offset a, Offset b) => [for (var i = 0; i <= 10; i++) Offset.lerp(a, b, i / 10)!];

/// 숫자 3 (높이 h, 가운데 기준)
List<Offset> _three(double h) => [
      ..._arc(Offset(0, -h * .25), h * .24, h * .25, -math.pi * .85, math.pi * .5),
      ..._arc(Offset(0, h * .25), h * .28, h * .25, -math.pi * .5, math.pi * .85),
    ];
List<Offset> _eight(double h) => [
      for (var i = 0; i <= 40; i++)
        Offset(h * .24 * math.sin(i / 40 * math.pi * 4) , -h * .5 * math.cos(i / 40 * math.pi * 2))
    ];

Future<void> _work(WidgetTester tester, Offset at) async {
  await _pen(tester, at, _three(34));
  await _pen(tester, at + const Offset(30, 0), _line(const Offset(0, 0), const Offset(18, 0)));
  await _pen(tester, at + const Offset(72, 0), _eight(34));
  await _pen(tester, at + const Offset(100, -5), _line(const Offset(0, 0), const Offset(18, 0)));
  await _pen(tester, at + const Offset(100, 5), _line(const Offset(0, 0), const Offset(18, 0)));
  await _pen(tester, at + const Offset(146, 0), _three(34));
}

void main() {
  testWidgets('풀이 화면 그림', (tester) async {
    await tester.runAsync(_loadFonts);
    PdfRasterizer.current = _FakePdf();
    addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    addTearDown(() => SolveScreen.recognizerForTest = null);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    void size(double w, double h) => tester.view.physicalSize = Size(w, h);
    final twenty = [_frac, _unit, _short, _choice, _box, _long, _essay, _pdf, for (var i = 0; i < 12; i++) _p('x$i', {'stem': '$i', 'answer': '1'})];
    SolveScreen.recognizerForTest = (p, _) async => p.id == 's2' ? ['3/8', '3/3', '8/3'] : p.id == 's3' ? ['8', '6'] : ['3', '8', '5'];

    // 갤럭시탭 S9 Ultra 가로
    size(1480, 924);
    await _open(tester, twenty, at: 2);
    await _shot(tester, '01_단답형_쓰기전');
    await _work(tester, const Offset(780, 120));
    final box = tester.getCenter(find.text('여기에 답을 쓰세요'));
    await _pen(tester, box - const Offset(60, 0), _three(96));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await _shot(tester, '02_단답형_읽은뒤');
    await tester.tap(find.byKey(const Key('submit')));
    await _shot(tester, '03_단답형_맞음');

    await _open(tester, twenty);
    final b2 = tester.getCenter(find.text('여기에 답을 쓰세요'));
    await _pen(tester, b2 + const Offset(-90, -34), _three(48));
    await _pen(tester, b2 + const Offset(-90, 0), _line(const Offset(-30, 0), const Offset(30, 0)));
    await _pen(tester, b2 + const Offset(-90, 36), _eight(48));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await _shot(tester, '04_분수_읽은뒤');
    await _pen(tester, b2 + const Offset(60, 0), _three(90));
    await _pen(tester, b2 + const Offset(150, 0), _eight(90));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await _shot(tester, '05_칸이_꽉찼을때');

    await _open(tester, twenty, at: 1);
    final b3 = tester.getCenter(find.text('여기에 답을 쓰세요'));
    await _pen(tester, b3 - const Offset(60, 0), _eight(90));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await tester.tap(find.byKey(const Key('submit')));
    await _shot(tester, '06_단답형_틀림_단위');

    await _open(tester, twenty, at: 3);
    await _shot(tester, '07_객관식');
    await tester.tap(find.byKey(const Key('choice-2')));
    await _shot(tester, '08_객관식_고름');
    await tester.tap(find.byKey(const Key('submit')));
    await _shot(tester, '09_객관식_틀림');
    await _open(tester, twenty, at: 4);
    await _shot(tester, '10_객관식_보기');
    await _open(tester, twenty, at: 5);
    await _shot(tester, '11_긴문제');
    await _open(tester, twenty, at: 6);
    await _shot(tester, '12_서술형');
    await _open(tester, twenty, at: 7);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    // PDF 에 찍힌 셋째 선지 글자 자리 (원본 좌표 96.5, 140.5)
    final region = tester.getRect(find.byKey(const Key('choice-3')));
    await tester.tapAt(region.topLeft + const Offset(96.5, 140.5) * (region.width / 222));
    await _shot(tester, '13_원본PDF');
    await _open(tester, [_choice, _short, _box], mode: 'exam', limit: 3000000);
    await tester.tap(find.byKey(const Key('choice-3')));
    await _shot(tester, '14_시험');

    await _open(tester, twenty, at: 2);
    await tester.tap(find.byKey(const Key('rail-pen')));
    await _shot(tester, '15_선택판_펜');
    await tester.tap(find.byKey(const Key('rail-eraser')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('rail-eraser')));
    await _shot(tester, '16_선택판_지우개');
    await tester.tap(find.byKey(const Key('rail-more')));
    await _shot(tester, '17_더보기');
    await tester.tap(find.byKey(const Key('rail-more')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('jump')));
    await _shot(tester, '18_번호로_이동');
    await _open(tester, twenty, at: 2, full: false);
    await _shot(tester, '19_전체화면_끔');
    await _open(tester, twenty, at: 2);
    await tester.tapAt(tester.getCenter(find.text('여기에 답을 쓰세요')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    for (final k in ['3', '/', '8']) {
      await tester.tap(find.byKey(Key('key-$k')));
    }
    await _shot(tester, '20_키패드');

    // 태블릿 세로
    size(924, 1480);
    await _open(tester, twenty, at: 2);
    final b4 = tester.getCenter(find.text('여기에 답을 쓰세요'));
    await _pen(tester, b4 - const Offset(60, 0), _three(80));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await _shot(tester, '21_태블릿세로_단답형');
    await _open(tester, twenty, at: 3);
    await _shot(tester, '22_태블릿세로_객관식');

    // 폰 세로
    size(360, 780);
    await _open(tester, twenty, at: 2);
    final b5 = tester.getCenter(find.text('여기에 답을 쓰세요'));
    await _pen(tester, b5 - const Offset(50, 0), _three(56));
    await tester.pump(const Duration(seconds: 1));
    await _rest(tester);
    await _shot(tester, '23_폰_단답형');
    await _open(tester, twenty, at: 3);
    await tester.tap(find.byKey(const Key('rail-more')));
    await _shot(tester, '24_폰_더보기');
    await _open(tester, [_choice, _short], mode: 'exam', limit: 3000000);
    await _shot(tester, '25_폰_시험');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }, skip: Platform.environment['SHOTS'] != '1');
}
