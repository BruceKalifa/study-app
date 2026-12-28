import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_canvas.dart';

/// 넘기는 중인가 (붙잡은 책장, 넘어가는 책장, 새 종이를 기다리거나 덮어 둔 종이가 걷히는 동안).
bool turnBusy(WidgetTester t) =>
    find.byType(InkCanvas).evaluate().any((e) => ((e as StatefulElement).state as InkCanvasState).motion.busy);

/// 이전·다음 버튼을 누르고 책장이 다 넘어갈 때까지 기다린다.
Future<void> tapTurn(WidgetTester t, String key) async {
  await t.tap(find.byKey(Key(key)));
  await t.pump();
  for (var i = 0; i < 200 && turnBusy(t); i++) {
    await t.pump(const Duration(milliseconds: 16));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await t.pump();
}
