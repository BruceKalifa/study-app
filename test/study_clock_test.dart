// 공부시간 자동 체크: 손을 대는 동안만, 겹치면 한 번만, 자정은 날짜별로, 예전 기록은 그대로.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/learner.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/study_clock.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/widgets/study_tracked.dart';

const _min = 60000;
int _at(int d, int h, [int m = 0]) => DateTime(2026, 9, d, h, m).millisecondsSinceEpoch;

class _Fake {
  _Fake(this.t) {
    clock.load(null);
  }
  int t;
  int closed = 0;
  late final StudyClock clock = StudyClock(now: () => t, onClosed: () => closed++);

  /// [minutes] 분 동안 20초마다 쓴다.
  void use(int minutes) {
    for (var i = 0; i < minutes * 3; i++) {
      t += 20000;
      clock.touch();
    }
  }

  int total(String day, [List<Attempt> a = const []]) => clock.appMs(day, a);
}

Attempt _solved(int at, int ms, {String subject = 'em1'}) => Attempt(
    id: '$at', problemId: 'p', baseId: 'p', subjectId: subject, unit: 'u', topic: 't', answer: '1', expected: '1',
    correct: true, timeMs: ms, at: at, mode: 'practice', hasInk: false);

void main() {
  group('StudyClock', () {
    test('공부 화면이 앞에 있는 동안만 재고, 나가면 멈춘다', () {
      final f = _Fake(_at(3, 10));
      f.use(5);
      expect(f.total('2026-09-03'), 0, reason: '공부 화면이 없다');
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(10);
      f.clock.hide('solve');
      f.use(10);
      expect(f.total('2026-09-03'), 10 * _min);
      expect(f.closed, 1);
      expect(f.clock.bySubject(['2026-09-03'], const []), {'em1': 10 * _min});
    });

    test('손을 대지 않으면 몇 분 뒤 멈추고, 다시 만지면 이어서 잰다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(2);
      f.t += 60 * _min;
      f.clock.tick();
      expect(f.clock.running, isFalse);
      expect(f.total('2026-09-03'), 2 * _min + kStudyIdle.inMilliseconds);
      f.t += 60 * _min;
      f.clock.touch();
      f.use(3);
      expect(f.total('2026-09-03'), 5 * _min + kStudyIdle.inMilliseconds);
    });

    test('똑딱임이 없던 사이(기기가 잠듦)에도 한도를 넘겨 세지 않는다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.t += 180 * _min;
      f.clock.touch();
      expect(f.total('2026-09-03'), kStudyIdle.inMilliseconds);
    });

    test('앱이 뒤로 가면 멈춘다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(3);
      f.clock.awake = false;
      f.t += 4 * _min;
      f.clock.tick();
      f.clock.awake = true;
      f.use(2);
      expect(f.total('2026-09-03'), 5 * _min);
    });

    test('개념을 읽는 시간은 세지 않고, 푼 시간만 과목별로 나뉜다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('read', visible: true, subjectId: 'em1');
      f.use(4);
      f.clock.show('solve', visible: true, subjectId: 'phy', solving: true);
      f.clock.show('read', visible: false, subjectId: 'em1');
      f.use(6);
      f.clock.show('read', visible: true, subjectId: 'em1');
      f.clock.hide('solve');
      f.use(2);
      expect(f.total('2026-09-03'), 6 * _min);
      expect(f.clock.bySubject(['2026-09-03'], const []), {'phy': 6 * _min});
    });

    test('예전 앱이 재 둔 읽은 구간도 푼 시간에 넣지 않는다', () {
      final f = _Fake(_at(3, 12));
      f.clock.since = _at(3, 8);
      f.clock.spans = [
        StudySpan(_at(3, 9), _at(3, 10), 'em1', false),
        StudySpan(_at(3, 10), _at(3, 10, 20), 'em1', true),
      ];
      expect(f.total('2026-09-03'), 20 * _min);
    });

    test('채점이 끝난 문제를 보는 동안은 멈춘다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(3);
      f.clock.show('solve', visible: true, subjectId: 'em1');
      f.use(5);
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(2);
      expect(f.total('2026-09-03'), 5 * _min);
    });

    test('순공 타이머를 켜 둔 시간은 푼 시간에 더하지 않는다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(30);
      final s = [StudySession(_at(3, 10, 20), 40 * _min)];
      expect(f.clock.timerMs('2026-09-03', s, null), 40 * _min);
      expect(f.total('2026-09-03'), 30 * _min);
    });

    test('재기 시작한 뒤 푼 문제에 적힌 시간은 더하지 않는다 (저절로 잰 구간에 이미 있다)', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(8);
      expect(f.total('2026-09-03', [_solved(f.t, 7 * _min)]), 8 * _min);
    });

    test('자정을 넘기면 날짜별로 나눈다 (저절로 잰 것도 타이머도)', () {
      final f = _Fake(_at(3, 23, 50));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(25);
      expect(f.total('2026-09-03'), 10 * _min);
      expect(f.total('2026-09-04'), 15 * _min);
      expect(f.clock.bySubject(['2026-09-04'], const []), {'em1': 15 * _min});
      final s = [StudySession(_at(4, 23), 120 * _min)];
      expect(f.clock.timerMs('2026-09-04', s, null), 60 * _min);
      expect(f.clock.timerMs('2026-09-05', s, null), 60 * _min);
    });

    test('재기 전 기록은 문제마다 적힌 풀이 시간을 그대로 더한다', () {
      final f = _Fake(_at(5, 12)); // 여기서부터 저절로 잰다
      final attempts = [_solved(_at(3, 23, 30), 10 * _min), _solved(_at(5, 9, 30), 20 * _min)];
      expect(f.total('2026-09-03', attempts), 10 * _min);
      expect(f.total('2026-09-04', attempts), 0);
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(10);
      expect(f.total('2026-09-05', attempts), 30 * _min);
      // 타이머는 따로: 시작한 날에 통째로, 켜 둔 채로 넘어와도 끊기지 않는다
      expect(f.clock.timerMs('2026-09-03', [StudySession(_at(3, 23), 120 * _min)], null), 120 * _min);
      expect(f.clock.timerMs('2026-09-05', const [], _at(5, 11)), 70 * _min);
    });

    test('저장했다 읽어도 같고, 망가진 값은 건너뛴다', () {
      final f = _Fake(_at(3, 10));
      f.clock.show('solve', visible: true, subjectId: 'em1', solving: true);
      f.use(7);
      final j = jsonDecode(jsonEncode(f.clock.toJson())) as Map;
      (j['spans'] as List).addAll(['x', [1], [9, 3, 'em1', 0]]);
      final g = _Fake(f.t)..clock.load(j);
      expect(g.clock.since, _at(3, 10));
      expect(g.total('2026-09-03'), 7 * _min);
    });
  });

  group('화면', () {
    Future<AppState> state(WidgetTester tester, [MemoryStorage? storage]) async => (await tester.runAsync(() async {
          final a = AppState(
              storage: storage ?? MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
          await a.init();
          return a;
        }))!;
    Problem p(String subject) => Problem.fromJson({'id': 'q-$subject', 'stem': '구하시오.', 'answer': '3', 'points': 0},
        subjectId: subject, subjectName: subject);

    testWidgets('풀이 화면이 앞에 있으면 재고, 뒤로 가거나 나가면 멈춘다', (tester) async {
      final app = await state(tester);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(AppScope(
        state: app,
        child: MaterialApp(
          navigatorKey: nav,
          theme: AppTheme.light(),
          home: const StudyTracked(subjectId: 'em1', child: Scaffold(body: Text('읽기'))),
        ),
      ));
      expect(app.studyClock.running, isFalse, reason: '읽는 화면은 재지 않는다');

      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => SolveScreen(title: 't', problems: [p('phy')])));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(app.studyClock.spans.last.subjectId, 'phy');
      expect(app.studyClock.spans.last.solving, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(app.studyClock.running, isTrue, reason: '나눠 보기에서 다른 앱을 만지는 동안은 화면이 보인다');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(app.studyClock.running, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(app.studyClock.running, isTrue);

      // 재지 않는 화면이 완전히 덮으면 멈춘다
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('결과'))));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(app.studyClock.running, isFalse);
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(app.studyClock.running, isTrue);
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(app.studyClock.running, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(app.studyClock.running, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('잰 시간은 껐다 켜도 남고, 홈·학습관리·순위에 보내는 값이 같은 셈을 쓴다', (tester) async {
      final storage = MemoryStorage();
      final app = await state(tester, storage);
      final day = dayKey(DateTime.now());
      final t = DateTime.now().millisecondsSinceEpoch;
      final from = DateTime.parse(day).millisecondsSinceEpoch;
      app.studyClock.since = from;
      app.studyClock.spans = [StudySpan(from + 1, from + 1 + (t - from) ~/ 2, 'em1', true)];
      app.sessions = [StudySession(from + 1, (t - from) ~/ 4)];
      await tester.runAsync(app.saveNow);
      final again = await state(tester, storage);
      expect(again.todayTotalStudyMs, (t - from) ~/ 2);
      expect(again.todayTotalStudyMs, again.appStudyMsOn(day));
      expect(again.todayTotalStudyMs, again.totalStudyMsOn(day));
    });
  });
}
