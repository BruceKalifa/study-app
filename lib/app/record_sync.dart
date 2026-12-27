/// 풀이 기록 · 오답노트 · 공부시간을 서버를 거쳐 여러 기기에서 합친다 (docs/accounts-api.md "여러 기기에서 합치기").
///
/// 아직 안 올린 것을 보내면서 마지막으로 받은 번호([rev]) 뒤에 바뀐 것을 함께 받는다.
///  - 풀이: id 로 합친다. 오답노트는 합친 기록에서 다시 셈한다.
///  - 손으로 정한 것(졸업 · 다시 넣기 · 북마크 · 메모): 나중 것이 이긴다.
///  - 공부시간: 구간을 모두 모으고 겹친 때는 한 번만 센다 (study_clock.dart).
///  - 초기화: 그때까지의 풀이를 모든 기기에서 지운다.
/// 옛 서버는 답에 `changes` 가 없다. 그러면 예전처럼 풀이만 올린다.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../services/account_api.dart';
import 'app_state.dart';
import 'learner.dart';
import 'records.dart';
import 'study_clock.dart';

int _i(Object? v) => v is num ? v.toInt() : 0;

class RecordSync {
  RecordSync();

  /// 아직 서버에 없는 풀이와, 손으로 정한 것이 바뀐 문제.
  final Set<String> unsent = {};
  final Set<String> unsentMarks = {};

  String era = '';
  int rev = 0;

  /// 이때까지의 풀이는 지웠다.
  int reset = 0;
  bool _resetUnsent = false;

  /// 새 기기: 보내기 전에 서버의 기록과 학습 설정부터 받아야 한다.
  bool restoring = false;

  String _learner = '';
  String _wrong = '\n';
  Future<bool>? _running;

  Map<String, dynamic> toJson() => {
        'era': era,
        'rev': rev,
        'reset': reset,
        if (_resetUnsent) 'resetUp': 1,
        if (restoring) 'restore': 1,
        'unsent': [...unsent],
        'marks': [...unsentMarks],
      };

  /// 저장해 둔 것을 읽는다. [j] 가 없으면 이 기능 전에 쓰던 기록이다: 오답노트 상태를 그대로 굳히고,
  /// 이미 올린 풀이 [synced] 개 말고는 모두 보낼 것으로 둔다.
  static RecordSync load(Object? j, {required List<Attempt> attempts, required Map<String, ProblemState> states, int synced = 0}) {
    final r = RecordSync();
    Iterable<String> ids(Object? l) => l is List ? l.map((x) => '$x') : const [];
    if (j is Map) {
      r
        ..era = '${j['era'] ?? ''}'
        ..rev = _i(j['rev'])
        ..reset = _i(j['reset'])
        .._resetUnsent = j['resetUp'] == 1
        ..restoring = j['restore'] == 1
        ..unsent.addAll(ids(j['unsent']))
        ..unsentMarks.addAll(ids(j['marks']));
      return r;
    }
    final wrongAt = _wrongAt(attempts);
    for (final s in states.values) {
      s.freeze(wrongAt[s.baseId]);
      if (_wire(s) != null) r.unsentMarks.add(s.baseId);
    }
    r.unsent.addAll([for (final a in attempts.skip(synced > attempts.length ? 0 : synced)) a.id]);
    return r;
  }

  static Map<String, int> _wrongAt(List<Attempt> attempts) {
    final m = <String, int>{};
    for (final a in attempts) {
      if (!a.correct) m[a.baseId] = math.max(m[a.baseId] ?? 0, a.at);
    }
    return m;
  }

  /// 이 기기의 기록을 지금 [at] 모두 지웠다.
  void resetAt(int at) {
    reset = at;
    _resetUnsent = true;
    forgetUnsent();
  }

  void forgetUnsent() {
    unsent.clear();
    unsentMarks.clear();
  }

  // ------------------------------------------------------------ 주고받기
  static const _attemptsPerSync = 1000, _marksPerSync = 200, _spansPerSync = 3000;

  /// 다 맞췄으면 true. 이미 맞추는 중이면 그 결과를 함께 기다린다.
  Future<bool> sync(AppState app) => _running ??= _run(app).whenComplete(() => _running = null);

  Future<bool> _run(AppState app) async {
    final account = app.account;
    if (account == null || account.isTeacher) return false;
    // 기다리는 사이에 프로필이나 계정을 바꿨으면 받은 것을 버린다
    bool here() => identical(app.recordSync, this) && identical(app.account, account);
    try {
      final api = app.accountApi(account);
      if (restoring) {
        final r = await api.records();
        if (!here()) return false;
        _restore(app, r);
      }
      for (var turn = 0; turn < 500; turn++) {
        final attempts = [for (final a in app.attempts) if (unsent.contains(a.id)) a].take(_attemptsPerSync).toList();
        if (attempts.isEmpty) unsent.clear();
        unsentMarks.removeWhere((id) => app.states[id] == null);
        final marks = {
          for (final id in unsentMarks.take(_marksPerSync))
            id: _wire(app.states[id]!)
        };
        final spans = _unsentSpans(app);
        final part = spans.take(_spansPerSync).toList();
        final learner = jsonEncode(app.learner.toJson()), wrong = _wrongNote(app);
        final sentReset = _resetUnsent ? reset : 0;
        final d = await api.sync(
          attempts: attempts,
          learner: learner == _learner ? null : app.learner.toJson(),
          wrongNote: wrong == _wrong ? null : wrong.split('\n').where((x) => x.isNotEmpty).toList(),
          merge: {
            'since': rev,
            'era': era,
            if (sentReset > 0) 'reset': sentReset,
            if (marks.isNotEmpty) 'marks': [for (final m in marks.values) if (m != null) m],
            'study': {
              'since': app.studyClock.since,
              'spans': [for (final x in part) x.$1],
              if (part.length < spans.length) 'more': true,
            },
          },
        );
        if (!here()) return false;
        unsent.removeAll([for (final a in attempts) a.id]);
        _learner = learner;
        _wrong = wrong;
        final c = d['changes'];
        if (c is Map) {
          for (final e in marks.entries) {
            // 보내는 사이에 또 바꾼 것은 남긴다
            final s = app.states[e.key];
            if (s == null || jsonEncode(_wire(s)) == jsonEncode(e.value)) unsentMarks.remove(e.key);
          }
          for (final x in part) {
            x.$2();
          }
          if (sentReset > 0 && reset == sentReset) _resetUnsent = false;
          if (_absorb(app, c.cast<String, dynamic>())) app.recordsMerged();
        }
        final more = unsent.isNotEmpty ||
            _wrongNote(app) != _wrong ||
            (c is Map && (unsentMarks.isNotEmpty || _resetUnsent || _unsentSpans(app).isNotEmpty));
        if (!more) break;
      }
      app.recordsSynced('방금 저장됨');
      return true;
    } on ApiError catch (e) {
      if (!here()) return false;
      app.recordsSynced(e.message);
      if (e.unauthorized) await app.refreshMe();
      return false;
    } catch (e) {
      if (here()) app.recordsSynced('$e');
      return false;
    }
  }

  static String _wrongNote(AppState app) =>
      ([for (final s in app.states.values) if (s.inWrongNote) s.baseId]..sort()).join('\n');

  /// (보낼 모양, 보냈다고 적기). 종류: 0 읽기 · 1 풀기 · 2 순공 타이머
  static List<(List<Object>, void Function())> _unsentSpans(AppState app) => [
        for (final x in app.studyClock.unsent)
          if (x.end > x.start)
            () {
              final end = x.end;
              return (<Object>[x.start, end, x.subjectId, x.solving ? 1 : 0], () => x.sent = x.end == end);
            }(),
        for (final s in app.sessions)
          if (!s.sent)
            (
              <Object>[s.start, s.end, '', 2],
              () => app.sessions = [
                    for (final x in app.sessions) identical(x, s) ? StudySession(s.start, s.ms, sent: true) : x
                  ]
            ),
      ];

  static Map<String, Object?>? _wire(ProblemState s) {
    if (s.mark == null && s.bookmarkedAt == 0 && s.noteAt == 0) return null;
    return {
      'id': s.baseId,
      if (s.mark case final m?) 'review': m.toJson(),
      if (s.bookmarkedAt > 0) 'bm': [s.bookmarked ? 1 : 0, s.bookmarkedAt],
      if (s.noteAt > 0) 'memo': [s.note, s.noteAt],
    };
  }

  // ------------------------------------------------------------ 받은 것 합치기
  /// 새 기기에서 되살리기.
  void _restore(AppState app, ServerRecords r) {
    restoring = false;
    if (r.learner case final l? when l.isNotEmpty) {
      app.learner = Learner.fromJson(l);
      _learner = jsonEncode(app.learner.toJson());
    }
    _absorb(app, r.changes);
    // 옛 앱만 쓰던 계정: 그 앱의 오답노트에 없는 문제는 졸업한 것이다
    final keep = r.wrongNote?.toSet();
    if (keep != null && !app.attempts.any((a) => a.tracked)) {
      final wrongAt = _wrongAt(app.attempts);
      for (final s in app.states.values) {
        if (!s.inWrongNote || s.mark != null || keep.contains(s.baseId)) continue;
        // 짐작이므로 틀린 때로 적는다 — 그 문제를 아직 오답노트에 둔 기기가 나타나면 그쪽이 이긴다
        s.setMark(ReviewMark(open: false, since: wrongAt[s.baseId] ?? s.lastAt, at: s.lastAt));
        unsentMarks.add(s.baseId);
      }
    }
    app.recordsMerged(newDevice: true);
  }

  /// 서버의 바뀐 것을 이 기기에 더한다. 달라진 것이 있으면 true.
  bool _absorb(AppState app, Map<String, dynamic> c) {
    if (c['full'] == true) {
      // 서버가 백업으로 되돌아갔거나 새로 만들어졌다: 가진 것을 모두 다시 올린다
      unsent.addAll(app.attempts.map((a) => a.id));
      unsentMarks.addAll([for (final s in app.states.values) if (_wire(s) != null) s.baseId]);
      for (final x in app.studyClock.spans) {
        x.sent = false;
      }
      app.sessions = [for (final s in app.sessions) StudySession(s.start, s.ms)];
      _resetUnsent = reset > 0;
    }
    era = '${c['era'] ?? ''}';
    rev = _i(c['rev']);

    var changed = false, again = false;
    final r = _i(c['reset']);
    if (!_resetUnsent) {
      if (r > reset && _drop(app, r)) changed = again = true;
      reset = r;
    }

    // 풀이
    final have = {for (final a in app.attempts) a.id};
    final more = <Attempt>[
      for (final a in (c['attempts'] as List? ?? const []))
        if (a is Map && a['id'] is String && a['pid'] is String && _i(a['at']) > reset && have.add(a['id'] as String))
          Attempt.fromJson(a.cast<String, dynamic>())
    ];
    if (more.isNotEmpty) {
      app.attempts = [...app.attempts, ...more]
        ..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));
      changed = again = true;
    }

    // 손으로 정한 것
    for (final m in (c['marks'] as List? ?? const [])) {
      if (m is! Map || m['id'] is! String) continue;
      final s = app.states[m['id']] ?? ProblemState(m['id'] as String);
      var got = false;
      if (ReviewMark.fromJson(m['review']) case final v? when v.at > reset) {
        final had = s.mark;
        if (had == null || !identical(ReviewMark.later(had, v), had)) {
          s.mark = v;
          got = again = true;
        }
      }
      if (m['bm'] case [final num on, final num at] when at > s.bookmarkedAt && at > reset) {
        s
          ..bookmarked = on == 1
          ..bookmarkedAt = at.toInt();
        got = true;
      }
      if (m['memo'] case [final String text, final num at] when at > s.noteAt && at > reset) {
        s
          ..note = text
          ..noteAt = at.toInt();
        got = true;
      }
      if (got) {
        app.states[s.baseId] = s;
        changed = true;
      }
    }
    if (again) app.states = ProblemState.rebuild(app.attempts, app.states);

    if (c['study'] case final Map s) changed = _absorbStudy(app, s) || changed;
    return changed;
  }

  bool _absorbStudy(AppState app, Map<dynamic, dynamic> s) {
    final clock = app.studyClock;
    var changed = false;
    final since = _i(s['since']);
    if (since > 0 && since < clock.since) {
      clock.since = since;
      changed = true;
    }
    final spans = <StudySpan>[];
    final timer = <int, StudySession>{};
    for (final x in (s['spans'] as List? ?? const [])) {
      if (x is! List || x.length < 4 || x[0] is! num || x[1] is! num) continue;
      final from = _i(x[0]), to = _i(x[1]);
      if (from <= 0 || to <= from || to - from > Duration.millisecondsPerDay) continue;
      if (x[3] == 2) {
        timer[from] = StudySession(from, to - from, sent: true);
      } else {
        spans.add(StudySpan(from, to, '${x[2]}', x[3] == 1, sent: true));
      }
    }
    if (spans.isNotEmpty) {
      clock.addRemote(spans);
      if (_resetUnsent) clock.forgetSolving(reset); // 받는 사이에 초기화했다
      changed = true;
    }
    if (timer.isNotEmpty) {
      app.sessions = [
        for (final x in app.sessions)
          if (timer.remove(x.start) case final y? when y.ms > x.ms) y else x,
        ...timer.values,
      ]..sort((a, b) => a.start.compareTo(b.start));
      changed = true;
    }
    final folded = _i(s['folded']);
    if (folded > 0) {
      clock.fold(folded, StudyDay.mapFromJson(s['days']));
      app.sessions = [
        for (final x in app.sessions)
          if (!x.sent || x.start >= folded)
            x
          else if (x.end > folded)
            StudySession(folded, x.end - folded, sent: true)
      ];
      changed = true;
    }
    return changed;
  }

  /// 다른 기기에서 [until] 에 기록을 초기화했다.
  bool _drop(AppState app, int until) {
    final gone = [for (final a in app.attempts) if (a.at <= until) a];
    unsent.removeAll(gone.map((a) => a.id));
    app.attempts = [for (final a in app.attempts) if (a.at > until) a];
    for (final s in app.states.values) {
      if ((s.mark?.at ?? until) <= until) s.mark = null;
      if (s.bookmarkedAt <= until) {
        s
          ..bookmarked = false
          ..bookmarkedAt = 0;
      }
      if (s.noteAt <= until) {
        s
          ..note = ''
          ..noteAt = 0;
      }
    }
    unsentMarks.removeWhere((id) => app.states[id] == null || _wire(app.states[id]!) == null);
    app.studyClock.forgetSolving(until);
    app.recordsDropped(gone);
    return true;
  }
}
