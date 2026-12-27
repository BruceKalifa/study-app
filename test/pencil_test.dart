// 애플펜슬: Flutter iOS 가 버린 샘플을 제자리에 끼워 넣고, 필압을 이 앱의 굵기 곡선에 맞춘다.
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/services/pencil.dart';

const _max = 25 / 6; // 애플펜슬의 maximumPossibleForce

ui.PointerData _d(ui.PointerChange change, int us, double x, double dx,
        {double force = 1, ui.PointerDeviceKind kind = ui.PointerDeviceKind.stylus}) =>
    ui.PointerData(
        change: change,
        kind: kind,
        timeStamp: Duration(microseconds: us),
        physicalX: x,
        physicalY: 10,
        physicalDeltaX: dx,
        pressure: force,
        pressureMax: _max,
        pointerIdentifier: 7,
        device: 3);

void main() {
  test('묶인 샘플은 시각 순서대로 그 움직임 앞에 들어가고, 움직인 거리의 합은 같다', () {
    final missed = Queue.of(const [
      PencilSample(1000, 12, 10, 1),
      PencilSample(2000, 15, 10, 1),
      PencilSample(3000, 17, 10, 1),
      PencilSample(9000, 40, 10, 1), // 다음 움직임의 것
    ]);
    final out = Pencil.fill([_d(ui.PointerChange.move, 4000, 20, 10)], missed);
    expect([for (final d in out) d.physicalX], [12, 15, 17, 20]);
    expect([for (final d in out) d.physicalDeltaX], [2, 3, 2, 3]);
    expect(out.every((d) => d.change == ui.PointerChange.move && d.pointerIdentifier == 7 && d.device == 3), isTrue);
    expect(missed.single.timeUs, 9000);
  });

  test('새 획이 시작되면 앞 획에서 남은 샘플은 버린다', () {
    final missed = Queue.of(const [PencilSample(1000, 12, 10, 1)]);
    expect(Pencil.fill([_d(ui.PointerChange.down, 5000, 50, 0)], missed), hasLength(1));
    expect(missed, isEmpty);
  });

  test('필압: 보통 세기는 0.46 근처, 끝은 0 과 1. 손가락은 건드리지 않는다', () {
    double p(double force) {
      final d = Pencil.fill([_d(ui.PointerChange.move, 1, 0, 0, force: force)], Queue()).single;
      return d.pressure / d.pressureMax;
    }

    expect(p(0), 0);
    expect(p(1), closeTo(0.46, 0.01));
    expect(p(_max), closeTo(1, 1e-9));
    expect(p(0.5), lessThan(p(1)));
    final finger = _d(ui.PointerChange.move, 1, 0, 0, kind: ui.PointerDeviceKind.touch);
    expect(identical(Pencil.fill([finger], Queue()).single, finger), isTrue);
  });

  test('Swift 가 보낸 바이트를 읽는다', () {
    final s = Pencil.decode(ByteData.sublistView(Float64List.fromList([1000, 1.5, 2.5, 0.7, 2000, 3, 4, 0.8])));
    expect(s, hasLength(2));
    expect((s.last.timeUs, s.last.x, s.last.y, s.last.force), (2000, 3.0, 4.0, 0.8));
  });

  testWidgets('두 번 톡 치면 지우개, 다시 치면 쓰던 도구', (t) async {
    final c = InkController()..tool = InkTool.highlighter;
    await t.pumpWidget(MaterialApp(home: InkCanvas(controller: c)));
    Pencil.taps.value++;
    expect(c.tool, InkTool.eraser);
    Pencil.taps.value++;
    expect(c.tool, InkTool.highlighter);
  });

  for (final kind in [PointerDeviceKind.stylus, PointerDeviceKind.touch]) {
    testWidgets('아이패드: 왼쪽 끝을 미는 뒤로 가기는 손가락만 (${kind.name})', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const Text('책'))),
                child: const Text('열기'))),
      ));
      await t.tap(find.text('열기'));
      await t.pumpAndSettle();
      final g = await t.startGesture(const Offset(5, 300), kind: kind);
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(30, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('책'), kind == PointerDeviceKind.touch ? findsNothing : findsOneWidget);
    });
  }
}
