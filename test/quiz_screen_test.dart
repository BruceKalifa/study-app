// 폰으로 읽고 눌러 푸는 인적성 화면. 문항은 모두 지어낸 시험용이다.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/core/subject_book.dart';
import 'package:study_app/screens/quiz_screen.dart';
import 'package:study_app/screens/result_screen.dart';
import 'package:study_app/screens/solve_screen.dart';

Map<String, dynamic> _q(int n, String part, {int choices = 5}) => {
      'id': 'q-$part-$n',
      'type': 'choice',
      'unit': part,
      'section': '1회 $part',
      'stem': '$n번째 물음에 알맞은 것은?\n\n| 구분 | 갑 | 을 | 병 | 정 | 무 | 기 |\n|---|---|---|---|---|---|---|\n| 매출액(억 원) | 120 | 135 | 98 | 77 | 61 | 40 |\n\n${'지문이 길게 이어진다. ' * 30}',
      'choices': [for (var i = 1; i <= choices; i++) '$i번째 선지'],
      'answer': '2',
      'solution': '**정답 근거**\n둘째가 맞다.\n\n**다른 선지**\n① 은 틀리다.',
    };

Future<AppState> _app({String group = 'apt'}) async {
  final s = Subject.fromJson({
    'subjectId': 'apt',
    'subject': '인적성',
    'group': group,
    'problems': [for (var i = 1; i <= 3; i++) _q(i, '언어'), _q(4, '수리', choices: 4)],
  });
  final w = Workbook.fromJson({
    'id': 'w',
    'title': '모의고사',
    'course': 'apt',
    'stage': '모의고사',
    'book': 'b',
    'minutes': {'1회 언어': 15, '1회 수리': 12},
    'problems': [for (final p in s.problems) p.id],
  });
  final app = AppState(storage: MemoryStorage(), baseBank: ProblemBank([s], workbooks: [w]), enableLive: false);
  await app.init();
  return app;
}

Future<void> _pump(WidgetTester t, AppState app, {Size size = const Size(375, 812), String mode = 'practice', int? limit}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
      state: app,
      child: MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.light(),
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () => SolveScreen.open(c,
                      title: '언어', problems: app.bank.subject('apt')!.problems, mode: mode, timeLimitMs: limit),
                  child: const Text('열기'))))));
  await t.tap(find.text('열기'));
  await t.pumpAndSettle();
}

void main() {
  test('영역마다 정해진 시험 시간이 회차에 붙는다', () async {
    final app = await _app();
    final book = SubjectBook.of(app.bank, groupBooks(app.bank.workbooks).single);
    expect([for (final s in book.mocks) (s.title, s.minutes)], [('1회 언어', 15), ('1회 수리', 12)]);
    expect(app.bank.workbooks.single.totalMinutes, 27);
    expect(Workbook.limitMs(null, 10), 30 * 60000);
    expect(Workbook.limitMs(15, 20), 15 * 60000);
  });

  for (final (name, size) in [('폰 세로', const Size(360, 740)), ('폰 가로', const Size(800, 360)), ('폴드 접음', const Size(369, 905))]) {
    testWidgets('$name: 고르고 채점하면 해설이 이어지고 다음으로 간다', (t) async {
      final app = await _app();
      await _pump(t, app, size: size);
      expect(find.byType(QuizScreen), findsOneWidget);
      expect(t.takeException(), isNull);
      final wide = size.width > size.height;
      await t.tap(find.byKey(Key(wide ? 'choice-1' : 'pick-1')).first);
      await t.pump();
      expect(app.attempts, isEmpty, reason: '고르기만 해서는 채점하지 않는다');
      await t.tap(find.byKey(const Key('submit')));
      await t.pumpAndSettle();
      expect(find.text('정답은 2번이에요'), findsOneWidget);
      expect(find.byKey(const Key('quiz-solution')), findsOneWidget);
      expect(app.attempts.single.correct, isFalse);
      await t.tap(find.byKey(const Key('next')));
      await t.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('누르는 자리가 모두 엄지에 넉넉하고, 선지 수는 문제에 있는 그대로다', (t) async {
    final app = await _app();
    await _pump(t, app);
    for (var n = 1; n <= 5; n++) {
      final s = t.getSize(find.byKey(Key('pick-$n')));
      expect(s.width, greaterThanOrEqualTo(48));
      expect(s.height, greaterThanOrEqualTo(48));
      expect(t.getCenter(find.byKey(Key('pick-$n'))).dy, greaterThan(812 * .75));
    }
    await t.tap(find.byKey(const Key('jump')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('jump-4')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pick-4')), findsOneWidget);
    expect(find.byKey(const Key('pick-5')), findsNothing);
  });

  testWidgets('옆으로 밀면 다음 문제, 돌아와도 고른 답이 남는다', (t) async {
    final app = await _app();
    await _pump(t, app);
    await t.tap(find.byKey(const Key('pick-3')));
    await t.pump();
    await t.fling(find.byKey(const Key('quiz-pages')), const Offset(-250, 0), 1200);
    await t.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    await t.tap(find.byKey(const Key('prev')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('submit')), findsOneWidget);
  });

  testWidgets('시험: 나갔다 와도 답과 보던 문제가 남고, 마치면 한꺼번에 채점한다', (t) async {
    final app = await _app();
    await _pump(t, app, mode: 'exam', limit: 15 * 60000);
    await t.tap(find.byKey(const Key('pick-2')));
    await t.pump();
    await t.tap(find.byKey(const Key('next')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pick-1')));
    await t.pump();
    await t.tap(find.byKey(const Key('leave')));
    await t.pumpAndSettle();
    expect(app.attempts, isEmpty);

    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
    expect(find.text('풀던 데서 이어서 풀어요'), findsOneWidget);
    expect(find.text('2 / 4'), findsOneWidget);
    await t.tap(find.byKey(const Key('jump')));
    await t.pumpAndSettle();
    expect(find.text('시험 마치기 · 2 / 4 답함'), findsOneWidget);
    await t.tap(find.byKey(const Key('exam-finish-early')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('exam-finish-ok')));
    await t.pumpAndSettle();
    expect(find.byType(ResultScreen), findsOneWidget);
    expect([for (final a in app.attempts) a.correct], unorderedEquals([true, false]));

    // 결과에서 누르면 해설
    await t.scrollUntilVisible(find.byKey(const Key('result-1')), 200, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const Key('result-1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('solution-sheet-header')), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    // 마친 시험은 다시 처음부터
    await _pump(t, app, mode: 'exam', limit: 15 * 60000);
    expect(find.text('풀던 데서 이어서 풀어요'), findsNothing);
    expect(find.text('1 / 4'), findsOneWidget);
  });

  testWidgets('글자 크기를 키워도 넘치지 않고, 태블릿과 전공 문제는 필기 화면 그대로다', (t) async {
    final app = await _app();
    app.settings.quizScale = 1.45;
    await _pump(t, app, size: const Size(320, 640));
    expect(t.takeException(), isNull);
    await _pump(t, app, size: const Size(1480, 924));
    expect(find.byType(QuizScreen), findsNothing);
    expect(find.byType(SolveScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await _pump(t, await _app(group: 'univ'));
    expect(find.byType(QuizScreen), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
