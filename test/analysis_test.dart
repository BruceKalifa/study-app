// 분석: 과목이 다르면 같은 이름의 유형도 따로, 적게 푼 유형은 말하지 않기, 오답만 모아 다시 풀기.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/analysis.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/screens/stats_screen.dart';
import 'package:study_app/screens/wrong_note_screen.dart';

Subject _subject(String id, String name) => Subject.fromJson({
      'subjectId': id,
      'subject': name,
      'problems': [
        for (var i = 1; i <= 4; i++)
          {'id': '$id-$i', 'stem': '$name $i번', 'answer': '1', 'unit': '1장', 'topic': i == 4 ? '드문 유형' : '적분', 'points': 0},
      ],
    });

Future<AppState> _state() async {
  final a = AppState(
      storage: MemoryStorage(),
      baseBank: ProblemBank([_subject('em1', '공업수학'), _subject('phy', '일반물리')]),
      enableLive: false,
      autoSyncBooks: false);
  await a.init();
  Future<void> rec(String id, bool ok, int ms) => a.record(a.problem(id)!,
      answer: ok ? '1' : '9', expected: '1', correct: ok, timeMs: ms, mode: 'practice');
  await rec('em1-1', false, 60000);
  await rec('em1-2', false, 120000);
  await rec('em1-3', true, 0); // 답안표에 답만 적은 것
  await rec('em1-4', false, 1000);
  for (final i in [1, 2, 3]) {
    await rec('phy-$i', true, 30000);
  }
  return a;
}

Widget _wrap(AppState a, Widget w) =>
    AppScope(state: a, child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: w)));

Future<void> _settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  test('같은 유형 이름이라도 과목이 다르면 따로 센다', () async {
    final a = await _state();
    final em = a.topicStats.firstWhere((s) => s.subjectId == 'em1' && s.name == '적분');
    final phy = a.topicStats.firstWhere((s) => s.subjectId == 'phy' && s.name == '적분');
    expect((em.solved, em.wrong), (3, 2));
    expect((phy.solved, phy.wrong), (3, 0));
    expect(em.wrongProblems.map((p) => p.id), unorderedEquals(['em1-2', 'em1-1']));
    expect(phy.wrongProblems, isEmpty);
    expect(em.avgMs, 90000, reason: '시간을 재지 않은 풀이는 평균에서 뺀다');
    expect(a.weakTopics.map((s) => (s.subjectId, s.name)), [('em1', '적분')]);
  });

  test('적게 푼 유형은 약하다고 하지 않는다', () async {
    final a = await _state();
    final rare = a.topicStats.firstWhere((s) => s.name == '드문 유형');
    expect(rare.accuracy, 0);
    expect(rare.oftenWrong, isFalse);
  });

  for (final size in const [Size(1480, 924), Size(400, 860)]) {
    testWidgets('분석 화면: 유형·단원의 오답만 모아 푼다 (${size.width.toInt()})', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final a = (await tester.runAsync(_state))!;
      await tester.pumpWidget(_wrap(a, const StatsScreen()));
      await _settle(tester);
      expect(find.byKey(const Key('study-today')), findsOneWidget);
      expect(find.byKey(const Key('study-week')), findsOneWidget);
      final topic = find.byKey(const Key('redo-topic-em1-적분'));
      await tester.scrollUntilVisible(topic, 300, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('redo-topic-phy-적분')), findsNothing);
      expect(find.byKey(const Key('redo-topic-em1-드문 유형')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(topic);
      await tester.pump();
      await tester.tap(topic);
      await _settle(tester);
      final s = tester.widget<SolveScreen>(find.byType(SolveScreen));
      expect(s.problems.map((p) => p.id), unorderedEquals(['em1-2', 'em1-1']));
      expect(s.mode, 'review');
      Navigator.of(tester.element(find.byType(SolveScreen))).pop();
      await _settle(tester);

      final unit = find.byKey(const Key('redo-unit-em1-1장'));
      await tester.scrollUntilVisible(unit, 300, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(unit);
      await tester.pump();
      await tester.tap(unit);
      await _settle(tester);
      expect(tester.widget<SolveScreen>(find.byType(SolveScreen)).problems.length, 3);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('오답노트: 지금 보이는 목록을 모두 다시 푼다', (tester) async {
    tester.view.physicalSize = const Size(1480, 924);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = (await tester.runAsync(_state))!;
    a.toggleBookmark('phy-2');
    await tester.pumpWidget(_wrap(a, const WrongNoteScreen()));
    await _settle(tester);
    await tester.tap(find.textContaining('전체 오답'));
    await _settle(tester);
    expect(find.text('보이는 3문제 모두 다시 풀기'), findsOneWidget);
    await tester.tap(find.byKey(const Key('wn-subject-phy')));
    await _settle(tester);
    expect(find.byKey(const Key('wn-redo-all')), findsNothing, reason: '물리는 틀린 것이 없다');
    await tester.tap(find.textContaining('북마크').first);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('wn-redo-all')));
    await _settle(tester);
    expect(tester.widget<SolveScreen>(find.byType(SolveScreen)).problems.single.id, 'phy-2');
    expect(tester.takeException(), isNull);
  });
}
