// 함수가 든 답: 도(°) 채점, 자판의 ln · sin, 곧은 글자로 보이기.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/grader.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/widgets/answer_math.dart';
import 'package:study_app/widgets/answer_panel.dart';

Problem _p(String answer) =>
    Problem(id: 's', subjectId: 'x', subjectName: 'x', stem: 'q', answer: answer, type: ProblemType.short);

void main() {
  test('° 를 적으면 도, 안 적으면 라디안', () {
    for (final (answer, given, same) in [
      ('sin(30°)', '1/2', true),
      ('1/2', 'sin30°', true),
      ('1', 'tan(45°)', true),
      ('1/2', 'sin(π/6)', true),
      ('1/2', 'sin(30)', false),
      ('ln(2)', 'ln2', true),
      ('sqrt(3)/2', 'cos(30°)', true),
    ]) {
      expect(Grader.grade(_p(answer), given).correct, same, reason: '$answer <- $given');
    }
  });

  test('함수 이름은 곧은 글자', () {
    expect(answerMath('ln(2)+πi'), r'$\ln (2)+\pi i$');
    expect(answerMath('2sin(1)'), r'$2\sin (1)$');
    expect(answerMath('xe'), r'$xe$');
  });

  for (final size in const [Size(369, 905), Size(905, 369), Size(1480, 924)]) {
    testWidgets('자판으로 2ln(3) 을 쓴다 · ${size.width.toInt()}', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      String? got;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
              onPressed: () async => got = await showAnswerKeypad(c, problem: _p('2*ln(3)')), child: const Text('열기')),
        ),
      ));
      await t.tap(find.text('열기'));
      await t.pumpAndSettle();
      for (final k in ['2', 'ln', '⌫', 'ln', '3', ')']) {
        await t.tap(find.byKey(Key('key-$k')));
        await t.pump();
      }
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const Key('keypad-ok')));
      await t.pumpAndSettle();
      expect(got, '2ln(3)');
      expect(Grader.grade(_p('2*ln(3)'), got!).correct, isTrue);
    });
  }
}
