import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';

const _button = kPrimaryButton | kPrimaryStylusButton;

Future<InkController> _open(WidgetTester t, {InkSettings? settings}) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final c = InkController(settings: settings ?? InkSettings(holdToStraighten: false));
  await t.pumpWidget(MaterialApp(home: InkCanvas(controller: c)));
  return c;
}

int _pointer = 100;

Future<TestGesture> _down(WidgetTester t, Offset at, {bool button = false}) =>
    t.startGesture(at, pointer: ++_pointer, kind: PointerDeviceKind.stylus, buttons: button ? _button : kPrimaryButton);

Future<void> _to(TestGesture g, List<Offset> path, {bool button = false}) async {
  for (final p in path) {
    await g.updateWithCustomEvent(PointerMoveEvent(
        pointer: _pointer, kind: PointerDeviceKind.stylus, position: p, buttons: button ? _button : kPrimaryButton, pressure: .5, pressureMin: 0, pressureMax: 1));
  }
}

Future<void> _line(WidgetTester t, double y) async {
  final g = await _down(t, Offset(200, y));
  await _to(g, [for (var x = 210.0; x <= 400; x += 10) Offset(x, y)]);
  await g.up();
}

void _wait(int ms) => sleep(Duration(milliseconds: ms));

void main() {
  group('펜 옆 버튼 지우개', () {
    testWidgets('버튼을 먼저 놓고 펜을 떼도 글씨가 써지지 않고, 한 번에 되돌린다', (t) async {
      final c = await _open(t);
      await _line(t, 200);
      await _line(t, 240);
      _wait(5);
      expect(c.strokes, hasLength(2));
      final g = await _down(t, const Offset(300, 180), button: true);
      await _to(g, [for (var y = 185.0; y <= 260; y += 5) Offset(300, y)], button: true);
      expect(c.strokes, isEmpty);
      await _to(g, [for (var x = 302.0; x <= 330; x += 2) Offset(x, 262)]); // 버튼을 놓은 채 더 움직인다
      expect(c.active, isNull);
      await g.up();
      await t.pump();
      expect(c.strokes, isEmpty, reason: '새 획이 없다');
      c.undo();
      expect(c.strokes, hasLength(2), reason: '실행 취소 한 번에 모두');
    });

    testWidgets('버튼을 놓고 움직이는 동안에도 닿는 것을 계속 지운다', (t) async {
      final c = await _open(t);
      await _line(t, 200);
      await _line(t, 300);
      final g = await _down(t, const Offset(300, 180), button: true);
      await _to(g, [const Offset(300, 200)], button: true);
      await _to(g, [const Offset(300, 250), const Offset(300, 300)]);
      await g.up();
      expect(c.strokes, isEmpty);
    });

    testWidgets('쓰다가 버튼을 누르면 그때부터 지우개, 쓴 획은 남는다', (t) async {
      final c = await _open(t);
      await _line(t, 200);
      final g = await _down(t, const Offset(300, 400));
      await _to(g, [for (var y = 390.0; y >= 260; y -= 10) Offset(300, y)]);
      await _to(g, [const Offset(300, 230), const Offset(300, 200)], button: true);
      await _to(g, [const Offset(310, 190), const Offset(330, 190)]);
      await g.up();
      expect(c.strokes, hasLength(1), reason: '세로로 쓴 획만 남는다');
      expect(c.strokes.single.points.first.y, greaterThan(300));
    });

    testWidgets('버튼 신호가 닿은 뒤에 와도 점을 남기지 않는다', (t) async {
      final c = await _open(t);
      final g = await _down(t, const Offset(300, 400));
      await _to(g, [const Offset(301, 400), const Offset(320, 400), const Offset(360, 400)], button: true);
      await g.up();
      expect(c.strokes, isEmpty);
    });

    testWidgets('떼면서 튀어 다시 닿은 것은 점도 선도 아니다', (t) async {
      final c = await _open(t);
      for (final wait in [5, 90]) {
        final g = await _down(t, const Offset(300, 200), button: true);
        await _to(g, [const Offset(300, 220)], button: true);
        await g.up();
        _wait(wait);
        final b = await _down(t, const Offset(303, 222));
        await _to(b, [const Offset(304, 223)]);
        await b.up();
        expect(c.strokes, isEmpty, reason: '$wait ms 뒤의 튐');
        _wait(210);
      }
    });

    testWidgets('보통 필기의 점(i 의 점, 소수점)은 남는다 — 지운 직후라도 다른 자리면', (t) async {
      final c = await _open(t);
      await _line(t, 200);
      final d = await _down(t, const Offset(300, 180));
      await d.up();
      expect(c.strokes, hasLength(2));
      final g = await _down(t, const Offset(300, 400), button: true);
      await _to(g, [const Offset(300, 420)], button: true);
      await g.up();
      final e = await _down(t, const Offset(500, 200));
      await e.up();
      expect(c.strokes, hasLength(3), reason: '멀리 찍은 점');
      _wait(210);
      final f = await _down(t, const Offset(302, 421));
      await f.up();
      expect(c.strokes, hasLength(4), reason: '조금 뒤 같은 자리에 찍은 점');
    });
  });

  testWidgets('두 손가락으로 확대하는 동안과 직후에도 지우개가 화면에서 같은 크기', (t) async {
    final c = await _open(t, settings: InkSettings(holdToStraighten: false, eraserSize: 40));
    expect(c.viewScale, closeTo(1.2, 1e-9));
    final state = t.state<InkCanvasState>(find.byType(InkCanvas));
    _wait(700); // 앞 시험의 펜 자국 (손바닥 가리기)
    final a = await t.startGesture(const Offset(500, 400), pointer: 11);
    final b = await t.startGesture(const Offset(700, 400), pointer: 12);
    for (var i = 1; i <= 10; i++) {
      await a.moveBy(const Offset(-20, 0));
      await b.moveBy(const Offset(20, 0));
      await t.pump();
      expect(c.viewScale, closeTo(state.scale, 1e-9));
      expect(c.eraserRadius * state.scale, closeTo(20, 1e-9));
    }
    expect(state.zoom, greaterThan(2));
    await a.up();
    await b.up();
    final g = await _down(t, const Offset(600, 300), button: true);
    expect(c.eraserRadius * state.scale, closeTo(20, 1e-9));
    await t.pump();
    // 커서 원: 반지름 20px, 테두리 1.4px (화면 기준)
    final paint = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ActiveInkPainter);
    expect((t.widget<CustomPaint>(paint).painter! as ActiveInkPainter).scale, closeTo(state.scale, 1e-9));
    expect(paint, paints..circle(radius: 20 / state.scale)..circle(radius: 20 / state.scale, strokeWidth: Float32List.fromList([1.4 / state.scale]).first));
    await g.up();
    state.setZoom(.7);
    await t.pump();
    expect(c.eraserRadius * state.scale, closeTo(20, 1e-9));
  });

  testWidgets('펜을 뗀 자리까지 획이 이어진다', (t) async {
    final c = await _open(t);
    final g = await _down(t, const Offset(300, 200));
    await _to(g, [const Offset(320, 200), const Offset(340, 200)]);
    await g.updateWithCustomEvent(PointerUpEvent(pointer: _pointer, kind: PointerDeviceKind.stylus, position: const Offset(344, 200)));
    expect(c.strokes.single.points.last.x, closeTo(344 / 1.2, .01));
    expect(c.strokes.single.tool, InkTool.pen);
  });
}
