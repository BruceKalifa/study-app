// 손가락으로 옆으로 밀어 넘기기 (InkCanvas.onTurn).
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/widgets/page_turn.dart';

class _Book extends StatefulWidget {
  const _Book({this.zoom = 1, this.fingerDraws = false, this.spine = false, this.peek = true, this.stuck = false});
  final double zoom;
  final bool fingerDraws, spine, peek;

  /// 넘겨도 새 종이가 오지 않는다.
  final bool stuck;
  @override
  State<_Book> createState() => _BookState();
}

class _BookState extends State<_Book> {
  int page = 1;
  final turned = <int>[]; // onTurn 이 불린 차례
  int peeks = 0;
  final canvas = GlobalKey<InkCanvasState>();
  late InkController c = _new();
  InkController _new() => InkController(settings: InkSettings(fingerDraws: widget.fingerDraws));

  @override
  Widget build(BuildContext context) => InkCanvas(
        key: canvas,
        controller: c,
        initialZoom: widget.zoom,
        spine: widget.spine,
        underlay: _Sheet(page),
        peek: widget.peek
            ? (_, d) {
                peeks++;
                return _Sheet(page + d);
              }
            : null,
        canTurn: (d) => page + d >= 1 && page + d <= 3,
        onTurn: (d) {
          turned.add(d);
          if (!widget.stuck) go(page + d);
        },
      );

  void go(int to) => setState(() {
        page = to;
        c = _new();
      });
}

/// 지어낸 쪽. 만든 횟수와 그린 횟수를 센다.
class _Sheet extends StatelessWidget {
  const _Sheet(this.page);
  final int page;
  static int builds = 0, paints = 0;

  @override
  Widget build(BuildContext context) {
    builds++;
    return SizedBox(height: 600, child: CustomPaint(painter: _Count(), child: Text('$page쪽', style: const TextStyle(fontSize: 40))));
  }
}

class _Count extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) => _Sheet.paints++;
  @override
  bool shouldRepaint(_Count old) => false;
}

Future<_BookState> _open(WidgetTester t,
    {double zoom = 1, bool fingerDraws = false, bool spine = false, bool peek = true, bool stuck = false, bool calm = false}) async {
  // 앞 시험의 펜이 닿은 직후에는 손가락을 손바닥으로 본다
  while (InkCanvas.penBusy) {
    sleep(const Duration(milliseconds: 20));
  }
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: calm), child: child!),
      home: _Book(zoom: zoom, fingerDraws: fingerDraws, spine: spine, peek: peek, stuck: stuck)));
  return t.state(find.byType(_Book));
}

int _id = 500;
Future<void> _swipe(WidgetTester t, Offset by, {PointerDeviceKind kind = PointerDeviceKind.touch, int fingers = 1}) async {
  final gs = [
    for (var i = 0; i < fingers; i++)
      await t.startGesture(Offset(600, 400.0 + i * 120), pointer: ++_id, kind: kind),
  ];
  for (var i = 0; i < 10; i++) {
    for (final g in gs) {
      await g.moveBy(by / 10);
    }
    await t.pump(const Duration(milliseconds: 16));
  }
  for (final g in gs) {
    await g.up();
  }
  await t.pumpAndSettle();
}

/// 손가락을 대고 [dx] 만큼 천천히 민 채로 둔다. 시각을 적어 속도가 0 에 가깝다.
Future<TestGesture> _hold(WidgetTester t, double dx, {Offset from = const Offset(1100, 600)}) async {
  final g = await t.startGesture(from, pointer: ++_id);
  _clock = 1000;
  for (var i = 0; i < 20; i++) {
    await _drag(t, g, dx / 20);
  }
  return g;
}

int _clock = 1000;
Future<void> _drag(WidgetTester t, TestGesture g, double dx, {int ms = 40}) async {
  await g.moveBy(Offset(dx, 0), timeStamp: Duration(milliseconds: _clock += ms));
  await t.pump(const Duration(milliseconds: 16));
}

Future<void> _lift(TestGesture g, {int after = 200}) => g.up(timeStamp: Duration(milliseconds: _clock += after));

Future<void> _frames(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('왼쪽으로 밀면 다음, 오른쪽으로 밀면 이전', (t) async {
    final b = await _open(t);
    await _swipe(t, const Offset(-420, 20));
    expect(b.page, 2);
    await _swipe(t, const Offset(420, -20));
    expect(b.page, 1);
  });

  testWidgets('첫 쪽에서 이전, 세로로 밀기는 넘기지 않는다', (t) async {
    final b = await _open(t);
    await _swipe(t, const Offset(420, 0));
    await _swipe(t, const Offset(-150, -400));
    expect(b.page, 1);
  });

  testWidgets('펜으로 그은 가로줄은 넘기지 않고 글씨로 남는다', (t) async {
    final b = await _open(t);
    await _swipe(t, const Offset(-420, 0), kind: PointerDeviceKind.stylus);
    expect(b.page, 1);
    expect(b.c.strokes, hasLength(1));
  });

  testWidgets('두 손가락으로 함께 밀어도 넘어간다 (손가락으로 쓰는 사람)', (t) async {
    final b = await _open(t, fingerDraws: true);
    await _swipe(t, const Offset(-420, 0), fingers: 2);
    expect(b.page, 2);
    expect(b.c.strokes, isEmpty);
  });

  testWidgets('종이가 화면보다 넓으면 먼저 종이를 끝까지 옮기고, 그다음에 넘긴다', (t) async {
    final b = await _open(t, zoom: 1.4);
    await _swipe(t, const Offset(-500, 0));
    expect(b.page, 1, reason: '오른쪽 끝까지 옮겼을 뿐');
    await _swipe(t, const Offset(-500, 0));
    expect(b.page, 2);
    expect(b.canvas.currentState!.toPage(Offset.zero).dx, 0, reason: '새 종이는 왼쪽부터');
  });

  group('책장', () {
    testWidgets('중간에 멈추면 그 자리에 있고, 다시 밀거나 되돌리면 바로 따라온다', (t) async {
      final b = await _open(t);
      final m = b.canvas.currentState!.motion;
      expect(b.canvas.currentState!.turning, isFalse);
      final g = await _hold(t, -400);
      final at = m.q;
      expect(at, inExclusiveRange(.1, .6));
      await _frames(t, 90);
      expect(m.q, at, reason: '1.5초 동안 그대로');
      expect(b.canvas.currentState!.turning, isTrue);
      await _drag(t, g, -60);
      expect(m.q, greaterThan(at));
      await _drag(t, g, 120);
      expect(m.q, lessThan(at));
      await _drag(t, g, 60);
      expect(m.q, closeTo(at - .06, .06));
      // 되돌려 놓으면 넘어가지 않는다
      await _drag(t, g, 300);
      await _lift(g);
      await t.pumpAndSettle();
      expect(b.page, 1);
      expect(b.turned, isEmpty);
      expect(b.canvas.currentState!.turning, isFalse);
      expect(find.byType(_Sheet), findsOneWidget, reason: '비치던 종이는 치운다');
    });

    testWidgets('넉넉히 밀고 놓으면 넘어가고, 조금 밀고 놓으면 돌아온다', (t) async {
      final b = await _open(t);
      await _lift(await _hold(t, -160));
      await t.pumpAndSettle();
      expect(b.page, 1);
      await _lift(await _hold(t, -420));
      await t.pumpAndSettle();
      expect(b.page, 2);
      expect(b.turned, [1]);
    });

    testWidgets('짧아도 빠르게 튕기면 넘어가고, 끝까지 밀었다가 뒤로 튕기면 돌아온다', (t) async {
      final b = await _open(t);
      var g = await _hold(t, -20);
      for (var i = 0; i < 4; i++) {
        await _drag(t, g, -18, ms: 10);
      }
      await _lift(g, after: 5);
      await t.pumpAndSettle();
      expect(b.page, 2);
      g = await _hold(t, -600);
      for (var i = 0; i < 6; i++) {
        await _drag(t, g, 15, ms: 10);
      }
      await _lift(g, after: 5);
      await t.pumpAndSettle();
      expect(b.page, 2);
    });

    testWidgets('놓은 뒤 넘어가던 책장을 다시 짚으면 그 자리에서 잡힌다', (t) async {
      final b = await _open(t);
      final m = b.canvas.currentState!.motion;
      await _lift(await _hold(t, -300));
      await _frames(t, 4);
      expect(b.turned, isEmpty);
      final g = await t.startGesture(const Offset(500, 500), pointer: ++_id);
      await t.pump();
      final at = m.q;
      await _frames(t, 60);
      expect(m.q, at);
      await _drag(t, g, -40);
      expect(m.q, greaterThan(at));
      await _drag(t, g, 500);
      await _lift(g);
      await t.pumpAndSettle();
      expect(b.page, 1, reason: '잡아서 되돌렸다');

      // 짚었다가 그냥 놓으면 가던 대로
      await _lift(await _hold(t, -300));
      await _frames(t, 4);
      final tap = await t.startGesture(const Offset(500, 500), pointer: ++_id);
      await _frames(t, 10);
      await tap.up();
      await t.pumpAndSettle();
      expect(b.page, 2);
    });

    testWidgets('쉬지 않고 연달아 밀면 민 만큼 넘어간다', (t) async {
      final b = await _open(t);
      for (var i = 0; i < 2; i++) {
        final g = await _hold(t, -500);
        await _lift(g);
        await _frames(t, 14); // 거의 다 넘어갔지만 아직 끝나지 않았다
      }
      await t.pumpAndSettle();
      expect(b.page, 3);
      expect(b.turned, [1, 1]);
    });

    testWidgets('밀고 있거나 넘어가는 중에 펜이 닿으면 바로 제자리, 펜은 써진다', (t) async {
      final b = await _open(t);
      final m = b.canvas.currentState!.motion;
      final g = await _hold(t, -500);
      expect(m.q, greaterThan(.2));
      Future<void> write(double y) async {
        final pen = await t.startGesture(Offset(300, y), pointer: ++_id, kind: PointerDeviceKind.stylus);
        expect(m.busy, isFalse);
        for (var i = 0; i < 8; i++) {
          await pen.moveBy(const Offset(12, 2));
        }
        await pen.up();
        await t.pump();
      }

      await write(300);
      await g.moveBy(const Offset(-200, 0)); // 남은 손은 이제 아무것도 안 한다
      await g.up();
      await t.pumpAndSettle();
      expect(b.page, 1);
      expect(b.c.strokes, hasLength(1));

      while (InkCanvas.penBusy) {
        sleep(const Duration(milliseconds: 20));
      }
      await _lift(await _hold(t, -500));
      await _frames(t, 3);
      expect(m.finishing, isTrue);
      await write(400);
      await t.pumpAndSettle();
      expect(b.page, 1);
      expect(b.c.strokes, hasLength(2));
    });

    testWidgets('넘길 것이 없는 쪽은 살짝 들렸다 돌아온다', (t) async {
      final b = await _open(t);
      final m = b.canvas.currentState!.motion;
      final g = await _hold(t, 800, from: const Offset(100, 600));
      expect(m.q, inExclusiveRange(.02, .1));
      expect(b.peeks, 0);
      await _lift(g);
      await t.pumpAndSettle();
      expect(b.turned, isEmpty);
      expect(m.busy, isFalse);
    });

    testWidgets('비치는 종이는 손짓이 정해진 뒤에 한 번만 만들고, 새 종이가 그려질 때까지 덮는다', (t) async {
      final b = await _open(t);
      await t.pump();
      expect(b.peeks, 0);
      final g = await _hold(t, -500);
      expect(b.peeks, 1);
      await _lift(g);
      var covered = 0;
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
        if (b.page == 2) {
          final sheets = t.widgetList<_Sheet>(find.byType(_Sheet)).map((s) => s.page).toList();
          expect(sheets.toSet(), {2}, reason: '헌 종이도, 그다음 종이도 비치지 않는다');
          if (sheets.length == 2) covered++;
        }
      }
      expect(covered, greaterThan(2));
      expect(b.peeks, 1);
      expect(find.byType(_Sheet), findsOneWidget);
    });

    testWidgets('밀고 있는 동안 종이는 다시 만들지도 다시 그리지도 않는다', (t) async {
      final b = await _open(t);
      final g = await _hold(t, -200);
      final builds = _Sheet.builds, paints = _Sheet.paints;
      for (var i = 0; i < 30; i++) {
        await _drag(t, g, i < 20 ? -20 : 15);
      }
      expect(b.canvas.currentState!.motion.phase.name, 'held');
      expect(_Sheet.builds, builds);
      expect(_Sheet.paints, paints);
      await g.cancel();
      await t.pumpAndSettle();
      expect(_Sheet.builds, builds);
      expect(b.page, 1);
    });

    testWidgets('두 쪽 펼침: 책등은 종이 가운데, 앞뒤로 넘어간다', (t) async {
      final b = await _open(t, spine: true);
      var g = await _hold(t, -420);
      expect(b.canvas.currentState!.motion.spine, 600);
      await _lift(g);
      await t.pumpAndSettle();
      expect(b.page, 2);
      g = await _hold(t, 420, from: const Offset(100, 300));
      expect(b.canvas.currentState!.motion.spine, 600);
      await _lift(g);
      await t.pumpAndSettle();
      expect(b.page, 1);
      // 확대해서 책등이 가운데 없으면 보이는 모습 그대로 한 장으로
      b.canvas.currentState!.setZoom(2);
      await t.pump();
      await _swipe(t, const Offset(-700, 0));
      expect(b.page, 1, reason: '오른쪽 끝까지 옮겼을 뿐');
      g = await _hold(t, -300);
      expect(b.canvas.currentState!.motion.spine, isNull);
      await g.cancel();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('늦게 그려진 내용(원본 PDF 등)도 붙잡고 있는 책장 뒷면에 나온다', (t) async {
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      while (InkCanvas.penBusy) {
        sleep(const Duration(milliseconds: 20));
      }
      final shot = GlobalKey(), canvas = GlobalKey<InkCanvasState>();
      final color = ValueNotifier(const Color(0xFFFFFFFF));
      final c = InkController(settings: InkSettings());
      await t.pumpWidget(MaterialApp(
        home: RepaintBoundary(
          key: shot,
          child: InkCanvas(
            key: canvas,
            controller: c,
            spine: true,
            onTurn: (_) {},
            peek: (_, d) => ValueListenableBuilder(
                valueListenable: color,
                builder: (_, v, w) => RepaintBoundary(child: SizedBox(height: 900, child: ColoredBox(color: v)))),
          ),
        ),
      ));
      final g = await _hold(t, -500);
      // 접힌 선 왼쪽, 누운 책장의 뒷면
      Future<Color> back() async {
        final img = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final px = (await img.toByteData())!;
        final i = (450 * img.width + 800) * 4;
        return Color.fromARGB(255, px.getUint8(i), px.getUint8(i + 1), px.getUint8(i + 2));
      }

      final before = (await t.runAsync(back))!;
      expect(before.g, greaterThan(.9));
      color.value = const Color(0xFFFF0000);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      final after = (await t.runAsync(back))!;
      expect(after.r, greaterThan(.8));
      expect(after.g, lessThan(.2));
      await g.cancel();
      await t.pumpAndSettle();
    });

    testWidgets('비칠 내용이 없으면 빈 종이로 넘어간다', (t) async {
      final b = await _open(t, peek: false);
      await _swipe(t, const Offset(-420, 0));
      await _swipe(t, const Offset(-420, 0));
      await _swipe(t, const Offset(420, 0));
      expect(b.page, 2);
      expect(t.takeException(), isNull);
    });

    testWidgets('새 종이가 안 오면 지금 종이로 돌아온다', (t) async {
      final b = await _open(t, stuck: true);
      await _lift(await _hold(t, -500));
      await _frames(t, 30);
      expect(b.turned, [1]);
      expect(b.canvas.currentState!.turning, isTrue);
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(b.canvas.currentState!.motion.busy, isFalse);
      expect(b.page, 1);
      expect(b.turned, [1]);
    });

    testWidgets('넘어가는 사이에 다른 길로 종이가 바뀌면 두 장 넘어가지 않는다', (t) async {
      final b = await _open(t);
      await _lift(await _hold(t, -500));
      await _frames(t, 3);
      b.go(3);
      await t.pumpAndSettle();
      expect(b.page, 3);
      expect(b.turned, isEmpty);
    });

    testWidgets('움직임 줄이기: 책장 없이 짧게 바뀐다', (t) async {
      final b = await _open(t, calm: true);
      final g = await _hold(t, -420);
      expect(b.canvas.currentState!.motion.plain, isTrue);
      await _lift(g);
      await _frames(t, 9);
      expect(b.page, 2);
      await t.pumpAndSettle();
      expect(b.canvas.currentState!.motion.busy, isFalse);
    });

    testWidgets('turn(dir): 버튼으로도 같은 책장, 잇달아 누르면 이어서, 없는 쪽은 아무것도 안 한다', (t) async {
      final b = await _open(t);
      final ink = b.canvas.currentState!;
      ink.turn(-1);
      expect(ink.motion.busy, isFalse);
      var done = false;
      ink.turn(1).then((_) => done = true);
      await _frames(t, 10);
      expect(ink.motion.q, inExclusiveRange(.05, .95));
      expect(b.turned, isEmpty);
      await _frames(t, 28);
      expect(done, isTrue);
      expect(b.page, 2);
      await t.pumpAndSettle();
      ink.turn(-1);
      await t.pumpAndSettle();
      expect(b.page, 1);
      ink.turn(1);
      await _frames(t, 6);
      ink.turn(1);
      await t.pumpAndSettle();
      expect(b.page, 3);
      expect(b.turned, [1, -1, 1, 1]);
    });
  });

  group('PageTurner', () {
    testWidgets('가로로 밀면 넘어가고, 세로 스크롤과 누르기는 그대로', (t) async {
      final r = await _openReader(t);
      await t.drag(find.byType(ListView), const Offset(-30, -300));
      await t.pumpAndSettle();
      expect(r.page, 1);
      expect(r.scroll, greaterThan(200));
      await t.tap(find.text('1쪽 12줄'));
      expect(r.taps, 1);
      await t.timedDragFrom(const Offset(900, 400), const Offset(-500, 30), const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(r.page, 2);
      expect(r.scroll, 0, reason: '새 쪽은 맨 위부터');
      expect(r.taps, 1);
      await t.timedDragFrom(const Offset(300, 400), const Offset(500, 0), const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(r.page, 1);
      await t.timedDragFrom(const Offset(300, 400), const Offset(500, 0), const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(r.page, 1, reason: '첫 쪽');
    });

    testWidgets('붙잡고 있으면 멈춰 있고, 되돌리면 안 넘어간다', (t) async {
      final r = await _openReader(t);
      final m = r.turner.currentState!.motion;
      final g = await t.startGesture(const Offset(1000, 500));
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(-20, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      final at = m.q;
      expect(at, greaterThan(.1));
      await _frames(t, 60);
      expect(m.q, at);
      for (var i = 0; i < 19; i++) {
        await g.moveBy(const Offset(20, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await _frames(t, 10);
      await g.up();
      await t.pumpAndSettle();
      expect(r.page, 1);
      expect(m.busy, isFalse);
    });

    testWidgets('마우스와 트랙패드로도 넘어간다', (t) async {
      final r = await _openReader(t);
      await t.timedDragFrom(const Offset(900, 400), const Offset(-500, 0), const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      final mouse = await t.startGesture(const Offset(300, 400), kind: PointerDeviceKind.mouse);
      for (var i = 0; i < 20; i++) {
        await mouse.moveBy(const Offset(25, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await mouse.up();
      await t.pumpAndSettle();
      expect(r.page, 1);
      final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(const Offset(600, 400));
      for (var i = 1; i <= 20; i++) {
        await pad.panZoomUpdate(const Offset(600, 400), pan: Offset(-25.0 * i, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await pad.panZoomEnd();
      await t.pumpAndSettle();
      expect(r.page, 2);
    });

    testWidgets('turn(dir) 과 연달아 넘기기', (t) async {
      final r = await _openReader(t);
      r.turner.currentState!.turn(1);
      await _frames(t, 5);
      r.turner.currentState!.turn(1);
      await t.pumpAndSettle();
      expect(r.page, 3);
      r.turner.currentState!.turn(1);
      await t.pumpAndSettle();
      expect(r.page, 3);
      r.turner.currentState!.turn(-1);
      await t.pumpAndSettle();
      expect(r.page, 2);
    });
  });
}

class _Reader extends StatefulWidget {
  const _Reader();
  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  int page = 1, taps = 0;
  double scroll = 0;
  final turner = GlobalKey<PageTurnerState>();

  Widget _list(int p) => ListView(children: [
        for (var i = 0; i < 40; i++) SizedBox(height: 60, child: TextButton(onPressed: () => taps++, child: Text('$p쪽 $i줄'))),
      ]);

  @override
  Widget build(BuildContext context) => Material(
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) {
            scroll = n.metrics.pixels;
            return false;
          },
          child: PageTurner(
            key: turner,
            pageKey: page,
            canTurn: (d) => page + d >= 1 && page + d <= 3,
            peek: (_, d) => _list(page + d),
            onTurn: (d) => setState(() {
              page += d;
              scroll = 0;
            }),
            child: _list(page),
          ),
        ),
      );
}

Future<_ReaderState> _openReader(WidgetTester t) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const MaterialApp(home: _Reader()));
  return t.state(find.byType(_Reader));
}
