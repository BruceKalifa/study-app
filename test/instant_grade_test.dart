// 바로 채점: 답을 낸 자리에서 한 번에.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/screens/solve_screen.dart';

Problem _p(String id, Map<String, dynamic> more) => Problem.fromJson({'id': id, 'stem': '구하시오.', 'answer': '3', 'points': 0, ...more},
    subjectId: 'em1', subjectName: '공업수학1');
final _choice = _p('d', {
  'type': 'choice',
  'choices': ['1', '2', '3', '4', '5'],
});
final _short = _p('s', {});

Future<AppState> _open(WidgetTester tester, Problem p, {String mode = 'practice', bool pick = false, Size size = const Size(1480, 924)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = (await tester.runAsync(() async {
    while (InkCanvas.penBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
    await a.init();
    a.settings.gradeOnPick = pick;
    return a;
  }))!;
  await tester.pumpWidget(AppScope(
    state: app,
    child: MaterialApp(theme: AppTheme.light(), home: SolveScreen(title: '시험용', problems: [p], mode: mode)),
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

void main() {
  test('설정: 고르면 바로 채점은 기본이 꺼짐이고 저장된다', () {
    expect(AppSettings().gradeOnPick, isFalse);
    expect(AppSettings.fromJson({}).gradeOnPick, isFalse);
    expect(AppSettings.fromJson((AppSettings()..gradeOnPick = true).toJson()).gradeOnPick, isTrue);
  });

  for (final size in const [Size(1480, 924), Size(360, 780)]) {
    testWidgets('직접 입력 창의 "바로 채점" 은 한 번에 채점한다 (${size.width.toInt()})', (tester) async {
      final app = await _open(tester, _short, size: size);
      expect(find.byKey(const Key('submit-ready')), findsNothing);
      await tester.tap(find.byKey(const Key('answer-edit')));
      await _settle(tester);
      expect(tester.widget<FilledButton>(find.byKey(const Key('keypad-grade'))).onPressed, isNull, reason: '빈 답은 채점하지 않는다');
      await tester.tap(find.byKey(const Key('key-3')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('keypad-grade')));
      await _settle(tester);
      expect(find.byKey(const Key('keypad-grade')), findsNothing);
      expect(find.text('정답이에요!'), findsOneWidget);
      expect(app.attempts.single.answer, '3');
      expect(app.attempts.single.correct, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('"이 답으로 할게요" 는 답만 넣고, 채점 단추가 또렷해진다 (자리는 그대로)', (tester) async {
    final app = await _open(tester, _short);
    final before = tester.getTopLeft(find.byKey(const Key('submit')));
    await tester.tap(find.byKey(const Key('answer-edit')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('key-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('keypad-ok')));
    await _settle(tester);
    expect(app.attempts, isEmpty);
    expect(find.byKey(const Key('submit-ready')), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('submit'))).dx, closeTo(before.dx, .6));
  });

  testWidgets('객관식: 기본은 고르기만, 설정을 켜면 고르는 순간 채점', (tester) async {
    final app = await _open(tester, _choice);
    await tester.tap(find.byKey(const Key('choice-3')));
    await _settle(tester);
    expect(app.attempts, isEmpty);
    expect(find.byKey(const Key('submit-ready')), findsOneWidget);
    await tester.tap(find.byKey(const Key('submit')));
    await _settle(tester);
    expect(app.attempts.length, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    final on = await _open(tester, _choice, pick: true);
    await tester.tap(find.byKey(const Key('choice-2')));
    await _settle(tester);
    expect(on.attempts.single.correct, isFalse);
    expect(find.byKey(const Key('grade-result')), findsOneWidget);
  });

  testWidgets('시험에서는 설정을 켜도 고르는 순간 채점하지 않고, 입력 창에도 "바로 채점" 이 없다', (tester) async {
    final app = await _open(tester, _choice, mode: 'exam', pick: true);
    await tester.tap(find.byKey(const Key('choice-3')));
    await _settle(tester);
    expect(app.attempts, isEmpty);
    expect(find.byKey(const Key('grade-result')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    await _open(tester, _short, mode: 'exam', pick: true);
    await tester.tap(find.byKey(const Key('answer-edit')));
    await _settle(tester);
    expect(find.byKey(const Key('keypad-ok')), findsOneWidget);
    expect(find.byKey(const Key('keypad-grade')), findsNothing);
  });

  testWidgets('손글씨 답은 설정을 켜도 저절로 채점하지 않는다', (tester) async {
    addTearDown(() => SolveScreen.recognizerForTest = null);
    SolveScreen.recognizerForTest = (_, __) async => ['3'];
    final app = await _open(tester, _short, pick: true);
    final box = tester.getRect(find.text('여기에 답을 쓰세요'));
    final g = await tester.startGesture(box.center, kind: PointerDeviceKind.stylus);
    await g.moveBy(const Offset(4, 12));
    await g.moveBy(const Offset(4, 12));
    await g.up();
    await tester.pump(const Duration(milliseconds: 800));
    await _settle(tester);
    expect(find.byKey(const Key('recognized-answer')), findsOneWidget);
    expect(app.attempts, isEmpty);
    expect(find.byKey(const Key('submit-ready')), findsOneWidget);
  });
}
