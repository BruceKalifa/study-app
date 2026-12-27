/// 분석: 과목·유형, 과목·단원별로 무엇을 자주 틀리고 얼마나 걸리는지.
/// 같은 이름의 유형·단원이라도 과목이 다르면 따로 센다.
library;

import '../core/problem.dart';
import 'app_state.dart';
import 'records.dart';

/// 이보다 적게 푼 유형은 "자주 틀린다" 고 말하지 않는다.
const int kMinSolved = 3;
const int kMinWrong = 2;

class StudyStat {
  StudyStat(this.subjectId, this.name);
  final String subjectId;

  /// 유형 또는 단원 이름.
  final String name;
  int solved = 0;
  int correct = 0;
  int _ms = 0;
  int _timed = 0;

  /// 지금 오답노트에 있는 문제들 (최근에 틀린 것부터).
  final List<Problem> wrongProblems = [];

  int get wrong => solved - correct;
  double get accuracy => solved == 0 ? 0 : correct / solved;

  /// 한 문제에 걸린 평균 시간. 시간을 재지 않은 풀이(답안표에 답만 적은 것)는 빼고, 없으면 null.
  int? get avgMs => _timed == 0 ? null : _ms ~/ _timed;

  bool get oftenWrong => solved >= kMinSolved && wrong >= kMinWrong;
}

List<StudyStat> _group(List<Attempt> attempts, String Function(Attempt) key) {
  final m = <(String, String), StudyStat>{};
  for (final a in attempts) {
    final k = key(a);
    final s = m[(a.subjectId, k)] ??= StudyStat(a.subjectId, k);
    s.solved++;
    if (a.correct) s.correct++;
    if (a.timeMs > 0) {
      s._ms += a.timeMs;
      s._timed++;
    }
  }
  return m.values.toList();
}

extension StudyAnalysis on AppState {
  void _addWrong(List<StudyStat> stats, String Function(Problem) key) {
    final m = {for (final s in stats) (s.subjectId, s.name): s};
    for (final st in states.values.where((s) => s.inWrongNote).toList()..sort((a, b) => b.lastAt.compareTo(a.lastAt))) {
      final p = problem(st.baseId);
      if (p != null) m[(p.subjectId, key(p))]?.wrongProblems.add(p);
    }
  }

  /// 유형별 (유형 이름이 없는 문제는 뺀다). 많이 틀린 것부터, 같으면 정답률이 낮은 것부터.
  List<StudyStat> get topicStats {
    final l = _group([for (final a in attempts) if (a.topic.isNotEmpty) a], (a) => a.topic)
      ..sort((a, b) => a.wrong != b.wrong ? b.wrong - a.wrong : a.accuracy.compareTo(b.accuracy));
    _addWrong(l, (p) => p.topic);
    return l;
  }

  /// 단원별. 정답률이 낮은 것부터.
  List<StudyStat> get unitStats {
    final l = _group(attempts, (a) => a.unit)..sort((a, b) => a.accuracy.compareTo(b.accuracy));
    _addWrong(l, (p) => p.unit);
    return l;
  }

  /// 오늘까지 [n]일의 날짜 열쇠 (학습관리의 "이번 주" 와 같은 7일).
  List<DateTime> lastDays([int n = 7]) {
    final t = DateTime.now();
    return [for (var i = n - 1; i >= 0; i--) DateTime(t.year, t.month, t.day - i)];
  }
}
