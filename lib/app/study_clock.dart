/// 공부시간 자동 체크. 교재를 읽거나 필기하거나 문제를 푸는 화면이 앞에 있고 실제로 쓰는 동안만 잰다.
///
/// 하루 공부시간 = (순공 타이머가 돈 구간) ∪ (저절로 잰 구간). 겹친 시간은 한 번만 센다 — 다른 기기에서 받은 구간도 같다.
/// 저절로 재기 시작한 때([StudyClock.since]) 이전의 기록은 예전 셈(타이머 + 문제마다 적힌 풀이 시간)을 그대로 쓴다.
library;

import 'dart:math' as math;

import 'learner.dart';
import 'records.dart';
import 'theme.dart' show dayKey;

/// 이만큼 손을 대지 않으면 멈춘다.
const Duration kStudyIdle = Duration(minutes: 5);

/// 저절로 잰 한 구간.
class StudySpan {
  StudySpan(this.start, this.end, this.subjectId, this.solving, {this.sent = false});
  final int start;
  int end;
  final String subjectId;
  final bool solving;

  /// 서버에 올렸다 (또는 서버에서 받았다).
  bool sent;

  List<Object> toJson() => [start, end, subjectId, solving ? 1 : 0, if (sent) 1];

  static StudySpan? fromJson(Object? j) {
    if (j is! List || j.length < 4 || j[0] is! num || j[1] is! num) return null;
    final s = (j[0] as num).toInt(), e = (j[1] as num).toInt();
    return e <= s ? null : StudySpan(s, e, '${j[2]}', j[3] == 1, sent: j.length > 4 && j[4] == 1);
  }
}

/// 서버가 하루 합계로 줄여 준 1년 넘은 날 ([StudyClock.days]).
class StudyDay {
  const StudyDay(this.timerMs, this.appMs, this.bySubject);
  final int timerMs;
  final int appMs;
  final Map<String, int> bySubject;

  Map<String, dynamic> toJson() => {'t': timerMs, 'a': appMs, 's': bySubject};

  static Map<String, StudyDay> mapFromJson(Object? j) {
    int ms(Object? v) => v is num ? v.toInt() : 0;
    return {
      if (j is Map)
        for (final MapEntry(:key, :value) in j.entries)
          if (value is Map)
            '$key': StudyDay(ms(value['t']), ms(value['a']), {
              if (value['s'] case final Map s)
                for (final e in s.entries) '${e.key}': ms(e.value)
            })
    };
  }
}

class _Front {
  _Front(this.subjectId, this.solving);
  final String subjectId;
  final bool solving;
}

class StudyClock {
  StudyClock({required this.now, required this.onClosed});

  final int Function() now;

  /// 한 구간이 끝났다 (저장하고 화면을 새로 그릴 때). 화면을 그리는 중에 불릴 수 있다.
  final void Function() onClosed;

  /// 저절로 재기 시작한 때. 여러 기기를 쓰면 가장 먼저 시작한 때다.
  int since = 0;
  List<StudySpan> spans = [];

  /// 구간 대신 합계만 남은 오래된 날.
  Map<String, StudyDay> days = {};

  final Map<Object, _Front?> _screens = {}; // 켜진 순서대로. null = 다른 화면에 가려 있다
  StudySpan? _open;
  StudySpan? _prev; // 방금 끝난 구간 (이 기기에서 잰 것)
  int _touched = 0;
  bool _awake = true;

  bool get running => _open != null;

  // ------------------------------------------------------------ 재기
  /// 공부 화면이 생겼거나 바뀌었다. [visible] 이 false 면 다른 화면에 완전히 가려 있다.
  void show(Object screen, {required bool visible, required String subjectId, bool solving = false}) {
    final before = _front;
    _screens[screen] = visible ? _Front(subjectId, solving) : null;
    _switch(before);
  }

  void hide(Object screen) {
    final before = _front;
    _screens.remove(screen);
    _switch(before);
  }

  /// 앱이 앞에 있는가.
  set awake(bool v) {
    if (v == _awake) return;
    final before = _front;
    _awake = v;
    _switch(before);
  }

  /// 화면을 만졌다 (펜 · 손가락).
  void touch() {
    final t = now();
    if (_open != null && t >= _touched && t - _touched < 1000) return;
    _advance(t);
    _touched = t;
    _start(t);
  }

  /// 이따금 불러 준다: 재고 있는 구간을 늘리고, 오래 손대지 않았으면 멈춘다.
  void tick() => _advance(now());

  _Front? get _front {
    if (!_awake) return null;
    _Front? f;
    for (final s in _screens.values) {
      if (s != null) f = s;
    }
    return f;
  }

  void _switch(_Front? before) {
    final f = _front;
    if (f?.subjectId == before?.subjectId && f?.solving == before?.solving) return;
    final t = now();
    _advance(t);
    _close();
    if (f == null) return;
    _touched = t; // 화면을 옮긴 것도 손댄 것이다
    _start(t);
  }

  void _start(int t) {
    final f = _front;
    if (_open != null || f == null) return;
    final last = _prev;
    if (last != null && last.subjectId == f.subjectId && last.solving == f.solving && t >= last.end && t - last.end <= 2000) {
      _open = last;
      last
        ..end = t
        ..sent = false;
      return;
    }
    spans.add(_open = StudySpan(t, t, f.subjectId, f.solving));
  }

  void _advance(int t) {
    final o = _open;
    if (o == null) return;
    final limit = _touched + kStudyIdle.inMilliseconds;
    o.end = math.max(o.end, math.min(t, limit));
    if (t >= limit) _close();
  }

  void _close() {
    final o = _open;
    if (o == null) return;
    _open = null;
    if (o.end - o.start < 1000) {
      spans.remove(o); // 스쳐 지나간 화면
      return;
    }
    _prev = o;
    onClosed();
  }

  // ------------------------------------------------------------ 저장
  void load(Object? j) {
    _open = _prev = null;
    final m = j is Map ? j : const {};
    final s = m['since'];
    since = s is num ? math.min(s.toInt(), now()) : now();
    final list = m['spans'];
    spans = [
      if (list is List)
        for (final x in list)
          if (StudySpan.fromJson(x) case final s?) s
    ];
    days = StudyDay.mapFromJson(m['days']);
    _pastOf = null;
  }

  Map<String, dynamic> toJson() => {
        'since': since,
        'spans': [for (final x in spans) if (x.end > x.start) x.toJson()],
        if (days.isNotEmpty) 'days': {for (final e in days.entries) e.key: e.value.toJson()},
      };

  /// 풀이 기록을 지울 때 문제 푼 시간도 함께 지운다.
  /// [until] 뒤에 잰 것(다른 기기에서 그 뒤에 푼 것)은 남긴다.
  void forgetSolving(int until) {
    StudySpan? cut(StudySpan x) {
      if (!x.solving || x.start >= until) return x;
      final running = identical(x, _open);
      if (x.end <= until && !running) return null;
      final y = StudySpan(until, math.max(x.end, until), x.subjectId, true, sent: x.sent);
      if (running) _open = y;
      return y;
    }

    _prev = null;
    spans = [for (final x in spans) if (cut(x) case final y?) y];
  }

  // ------------------------------------------------------------ 다른 기기와 합치기 (record_sync.dart)
  /// 아직 서버에 없는 구간. 재고 있는 구간은 끝난 뒤에 올린다.
  Iterable<StudySpan> get unsent => spans.where((x) => !x.sent && !identical(x, _open));

  /// 다른 기기에서 잰 구간을 더한다. 같은 구간이면 긴 쪽만 남긴다.
  void addRemote(Iterable<StudySpan> list) {
    final at = {for (final x in spans) (x.start, x.subjectId, x.solving): x};
    final more = <StudySpan>[];
    for (final x in list) {
      final k = (x.start, x.subjectId, x.solving);
      final had = at[k];
      if (had == null) {
        more.add(at[k] = x);
      } else if (x.end > had.end) {
        had.end = x.end;
      }
    }
    if (more.isNotEmpty) spans = [...spans, ...more]..sort((a, b) => a.start.compareTo(b.start));
  }

  /// [until] 이전은 서버가 준 하루 합계로 바꾼다. 아직 올리지 않은 구간은 그대로 둔다.
  void fold(int until, Map<String, StudyDay> totals) {
    days = totals;
    spans = [
      for (final x in spans)
        if (!x.sent || x.start >= until)
          x
        else if (x.end > until)
          StudySpan(until, x.end, x.subjectId, x.solving, sent: true)
    ];
  }

  // ------------------------------------------------------------ 셈
  static (int, int) _day(String day) {
    final d = DateTime.parse(day);
    return (d.millisecondsSinceEpoch, DateTime(d.year, d.month, d.day + 1).millisecondsSinceEpoch);
  }

  static int _sum(List<(int, int)> l, int from, int to) {
    final cut = [
      for (final (a, b) in l)
        if (b > from && a < to) (math.max(a, from), math.min(b, to))
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    var ms = 0, end = from;
    for (final (a, b) in cut) {
      if (b <= end) continue;
      ms += b - math.max(a, end);
      end = b;
    }
    return ms;
  }

  static const int _forever = 1 << 62;

  /// 순공 타이머가 돈 구간 가운데 [since] 이후.
  List<(int, int)> _timer(List<StudySession> sessions, int? runningFrom) => [
        for (final s in sessions)
          if (s.start + s.ms > since) (math.max(s.start, since), s.start + s.ms),
        if (runningFrom != null) (math.max(runningFrom, since), now()),
      ];

  /// 앱에서 공부한 구간: 저절로 잰 것 + 저절로 재지 않는 다른 기기(옛 앱)에서 문제를 푼 동안.
  Iterable<(int, int, String)> _auto(List<Attempt> attempts) =>
      [for (final x in spans) (x.start, x.end, x.subjectId)].followedBy(_past(attempts).$2);

  static List<(int, int)> _pairs(Iterable<(int, int, String)> l) => [for (final (a, b, _) in l) (a, b)];

  /// 그날 순공 타이머가 돈 시간.
  int timerMs(String day, List<StudySession> sessions, int? runningFrom) {
    final (from, to) = _day(day);
    var ms = _sum(_timer(sessions, runningFrom), from, to);
    // 예전 기록: 시작한 날에 통째로
    ms += _sum([
      for (final s in [
        ...sessions,
        if (runningFrom != null) StudySession(runningFrom, math.max(0, now() - runningFrom)),
      ])
        if (s.start < since && s.start >= from && s.start < to) (s.start, math.min(s.end, since))
    ], from, _forever);
    return ms + (days[day]?.timerMs ?? 0);
  }

  /// 그날 앱에서 공부한 시간 가운데 타이머와 겹치지 않은 만큼.
  int appMs(String day, List<StudySession> sessions, int? runningFrom, List<Attempt> attempts) {
    final (from, to) = _day(day);
    final timer = _timer(sessions, runningFrom);
    var ms = _sum([...timer, ..._pairs(_auto(attempts))], from, to) - _sum(timer, from, to);
    _past(attempts).$1[day]?.forEach((_, v) => ms += v);
    return ms + (days[day]?.appMs ?? 0);
  }

  /// 여러 날의 과목별 시간 (저절로 잰 것만 — 순공 타이머는 과목을 모른다).
  /// 두 기기가 같은 때 다른 과목을 쟀으면 먼저 시작한 쪽으로 센다.
  Map<String, int> bySubject(Iterable<String> keys, List<Attempt> attempts) {
    final out = <String, int>{};
    void add(String s, int ms) {
      if (ms > 0) out[s] = (out[s] ?? 0) + ms;
    }

    final auto = _auto(attempts).toList()..sort((a, b) => a.$1.compareTo(b.$1));
    for (final day in keys) {
      final (from, to) = _day(day);
      var done = from;
      for (final (a, b, subject) in auto) {
        final end = math.min(b, to);
        if (end <= done || a >= to) continue;
        add(subject, end - math.max(a, done));
        done = end;
      }
      _past(attempts).$1[day]?.forEach(add);
      days[day]?.bySubject.forEach(add);
    }
    return out;
  }

  List<Attempt>? _pastOf;
  int _pastSince = 0;
  (Map<String, Map<String, int>>, List<(int, int, String)>) _pastMs = const ({}, []);

  /// 저절로 재지 않은 풀이에 적힌 시간. 재기 시작하기 전 것은 예전처럼 더한다(날짜 → 과목 → ms).
  /// 그 뒤에 옛 앱을 쓰는 다른 기기에서 푼 것은 구간으로 돌려준다 — 겹치면 한 번만 세게.
  (Map<String, Map<String, int>>, List<(int, int, String)>) _past(List<Attempt> attempts) {
    if (identical(_pastOf, attempts) && _pastSince == since) return _pastMs;
    final out = <String, Map<String, int>>{};
    final spans = <(int, int, String)>[];
    for (final a in attempts) {
      if (a.tracked || a.timeMs <= 0) continue;
      if (a.at >= since) {
        spans.add((a.at - a.timeMs, a.at, a.subjectId));
        continue;
      }
      final m = out.putIfAbsent(dayKey(DateTime.fromMillisecondsSinceEpoch(a.at)), () => {});
      m[a.subjectId] = (m[a.subjectId] ?? 0) + a.timeMs;
    }
    _pastOf = attempts;
    _pastSince = since;
    return _pastMs = (out, spans);
  }
}
