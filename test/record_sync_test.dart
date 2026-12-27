// 여러 기기에서 합치기 (lib/app/record_sync.dart): 풀이 · 오답노트 · 공부시간. 그리고 복습 규칙.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpOverrides, Platform;
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/learner.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/study_clock.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/services/account_api.dart';

const _min = 60000, _hour = 60 * _min, _day = 24 * _hour;
int get _now => DateTime.now().millisecondsSinceEpoch;

/// server/record-sync.js 의 약속대로 도는 메모리 서버. [old] 면 합치기를 모르는 옛 서버다.
class _Server {
  bool old = false, down = false;
  int era = 1, calls = 0;
  Future<void>? gate; // 답을 늦춘다
  final rooms = <String, _Room>{};
  final bodies = <Map<String, dynamic>>[];
  _Room room(String token) => rooms.putIfAbsent(token, _Room.new);
}

class _Room {
  int q = 0, reset = 0, since = 0, folded = 0;
  Map<String, dynamic>? learner, days;
  List<String>? wrongNote;
  final attempts = <String, (Map<String, dynamic>, int)>{};
  final marks = <String, (Map<String, dynamic>, int)>{};
  final spans = <String, (List<dynamic>, int)>{};
}

class _Api extends AccountApi {
  _Api(this.sv, Account a) : super('', a.token);
  final _Server sv;

  T _wire<T>(T v) => jsonDecode(jsonEncode(v)) as T; // 실제로 오가는 JSON 을 거친다

  Map<String, dynamic> _changes(_Room r, int since, Set<String> mine, {bool full = false}) => {
        if (full) 'full': true,
        'era': 'e${sv.era}',
        'rev': r.q,
        'reset': r.reset,
        'attempts': [for (final e in r.attempts.entries) if (e.value.$2 > since && !mine.contains(e.key)) e.value.$1],
        'marks': [for (final e in r.marks.entries) if (e.value.$2 > since && !mine.contains('m${e.key}')) e.value.$1],
        'study': {
          'since': r.since,
          'spans': [for (final e in r.spans.entries) if (e.value.$2 > since && !mine.contains(e.key)) e.value.$1],
          if (r.folded > 0) 'folded': r.folded,
          if (r.folded > 0) 'days': r.days,
        },
      };

  @override
  Future<ServerRecords> records() async {
    sv.calls++;
    if (sv.down) throw const ApiError('서버에 연결할 수 없어요');
    await sv.gate;
    final r = sv.room(token);
    final Map<String, dynamic> d = _wire({
      if (!sv.old) ..._changes(r, 0, const {}) else 'attempts': [for (final a in r.attempts.values) a.$1],
    });
    return ServerRecords(
        [for (final a in d['attempts'] as List) Attempt.fromJson((a as Map).cast())], r.learner, r.wrongNote, d);
  }

  @override
  Future<Map<String, dynamic>> sync(
      {List<Attempt>? attempts, Map<String, dynamic>? learner, List<String>? wrongNote, Map<String, Object?> merge = const {}}) async {
    sv.calls++;
    if (sv.down) throw const ApiError('서버에 연결할 수 없어요');
    final Map<String, dynamic> b = _wire(merge);
    sv.bodies.add(b);
    final r = sv.room(token);
    final q = r.q + 1, mine = <String>{};
    final since = b['since'] as int, full = (b['era'] != '' && b['era'] != 'e${sv.era}') || since > r.q;
    if (learner != null) r.learner = _wire(learner);
    if (wrongNote != null) r.wrongNote = wrongNote;
    if (!sv.old && (b['reset'] as int? ?? 0) > r.reset) {
      final at = r.reset = b['reset'] as int;
      r
        ..q = q
        ..attempts.removeWhere((_, v) => (v.$1['at'] as int) <= at)
        ..spans.removeWhere((_, v) => v.$1[3] == 1 && (v.$1[1] as int) <= at)
        ..marks.removeWhere((_, v) => true);
    }
    for (final a in attempts ?? const <Attempt>[]) {
      if (r.attempts.containsKey(a.id) || a.at <= r.reset) continue;
      final Map<String, dynamic> j = _wire(a.toJson())..remove('ink');
      if (sv.old) j.remove('v');
      r.attempts[a.id] = (j, r.q = q);
      mine.add(a.id);
    }
    if (sv.old) return {'ok': true, 'total': r.attempts.length};
    for (final m in (b['marks'] as List? ?? const [])) {
      final id = m['id'] as String;
      final had = r.marks[id]?.$1 ?? const {};
      Object? pick(String k, Object? Function(Object a, Object b) win) =>
          had[k] == null || m[k] == null ? m[k] ?? had[k] : win(had[k] as Object, m[k] as Object);
      Object? newer(Object a, Object b) => ((b as List)[1] as int) > ((a as List)[1] as int) ? b : a;
      final next = <String, dynamic>{
        'id': id,
        'review': pick('review', (a, b) => ReviewMark.later(ReviewMark.fromJson(a)!, ReviewMark.fromJson(b)!).toJson()),
        'bm': pick('bm', newer),
        'memo': pick('memo', newer),
      }..removeWhere((_, v) => v == null);
      r.marks[id] = (next, r.q = q);
      if (jsonEncode(next) == jsonEncode(m)) mine.add('m$id');
    }
    final s = b['study'] as Map? ?? const {};
    for (final x in (s['spans'] as List? ?? const [])) {
      final k = '${x[3]}|${x[0]}|${x[2]}', had = r.spans[k];
      if (x[3] == 1 && (x[1] as int) <= r.reset) continue;
      if (had != null && (had.$1[1] as int) >= (x[1] as int)) continue;
      r.spans[k] = (x as List, r.q = q);
      mine.add(k);
    }
    final from = s['since'] as int? ?? 0;
    if (from > 0) r.since = r.since == 0 ? from : math.min(r.since, from);
    final Map<String, dynamic> reply = _wire({'ok': true, 'changes': _changes(r, full ? 0 : since, mine, full: full)});
    await sv.gate;
    return reply;
  }
}

Future<AppState> _device(_Server sv, String user, {MemoryStorage? disk, Map<String, Object?>? state}) async {
  final st = disk ?? MemoryStorage();
  st.data.putIfAbsent(
      'profiles.json',
      () => jsonEncode({
            'current': 'a_$user',
            'list': [
              {'id': 'a_$user', 'name': user, 'account': {'server': '', 'token': user, 'userId': user, 'role': 'student', 'name': user}},
            ],
          }));
  if (state != null) st.data['profiles/a_$user/state.json'] = jsonEncode(state);
  final a = AppState(
      storage: st, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false, accountApi: (acc) => _Api(sv, acc));
  await a.init();
  addTearDown(a.dispose);
  await a.syncRecords();
  return a;
}

Problem _p(String id) => Problem(id: id, subjectId: 'em1', subjectName: '공업수학', stem: 's', answer: '1', topic: 't', unit: 'u');
Future<Attempt> _solve(AppState a, String id, bool ok, {int ms = 1000}) async {
  await Future<void>.delayed(const Duration(milliseconds: 2)); // 같은 때 푼 것이 없게
  return a.record(_p(id), answer: ok ? '1' : '2', expected: '1', correct: ok, timeMs: ms, mode: 'practice');
}

Attempt _att(String id, bool ok, int at, {bool tracked = true, String p = 'p', int ms = 0}) => Attempt(
    id: id, problemId: p, baseId: p, subjectId: 'em1', unit: 'u', topic: 't', answer: ok ? '1' : '2', expected: '1',
    correct: ok, timeMs: ms, at: at, mode: 'practice', hasInk: false, tracked: tracked);

Future<void> _swap(AppState a, AppState b) async {
  for (final d in [a, b, a]) {
    expect(await d.syncRecords(), isTrue, reason: d.lastRecordsSync);
  }
}

void _same(AppState a, AppState b) {
  expect({for (final x in b.attempts) x.id}, {for (final x in a.attempts) x.id});
  Map<String, Object?> pure(ProblemState s) => s.toJson();
  expect({for (final s in b.states.values) s.baseId: pure(s)}, {for (final s in a.states.values) s.baseId: pure(s)});
}

void main() {
  group('복습 규칙', () {
    final t0 = DateTime(2026, 9, 1, 21).millisecondsSinceEpoch;
    int at(int d, [int h = 9]) => DateTime(2026, 9, d, h).millisecondsSinceEpoch;
    ProblemState play(List<Attempt> l) => ProblemState.rebuild(l, const {})['p']!;

    test('1일, 3일, 7일 뒤에 맞히면 졸업한다. 밤에 틀린 문제도 다음 날 아침부터 복습할 수 있다', () {
      final l = [_att('w', false, t0), _att('1', true, at(2))];
      expect(play(l.take(1).toList()).isDue(at(1, 23)), isFalse);
      expect(play(l.take(1).toList()).isDue(at(2)), isTrue);
      expect(play(l).reviewStage, 1);
      expect(play(l).isDue(at(4)), isFalse);
      expect(play(l).isDue(at(5, 0)), isTrue);
      l.add(_att('2', true, at(5)));
      expect(play(l).reviewStage, 2);
      l.add(_att('3', true, at(12)));
      expect(play(l).inWrongNote, isFalse);
      expect(play(l).resolvedAt, at(12));
    });

    test('날이 되기 전에 맞히면 단계도 날짜도 그대로, 틀리면 처음부터', () {
      final l = [_att('w', false, t0), _att('a', true, t0 + _min), _att('b', true, t0 + 2 * _min), _att('c', true, t0 + 3 * _min)];
      expect(play(l).inWrongNote, isTrue);
      expect(play(l).reviewStage, 0);
      expect(play(l).nextReviewAt, t0 + _day);
      l.addAll([_att('1', true, at(2)), _att('d', true, at(3))]);
      expect(play(l).reviewStage, 1);
      expect(play(l).nextReviewAt, at(2) + 3 * _day);
      l.add(_att('x', false, at(4)));
      expect(play(l).reviewStage, 0);
      expect(play(l).nextReviewAt, at(4) + _day);
    });

    test('예전 앱에서 푼 기록은 예전 규칙으로 센다: 졸업한 문제가 되돌아오지 않는다', () {
      final l = [_att('w', false, t0, tracked: false), for (var i = 1; i < 4; i++) _att('$i', true, t0 + i * _min, tracked: false)];
      expect(play(l).inWrongNote, isFalse);
      l.add(_att('x', false, at(3)));
      l.add(_att('y', true, at(3, 10)));
      expect(play(l).inWrongNote, isTrue, reason: '새로 틀린 것은 새 규칙으로');
      expect(play(l).reviewStage, 0);
    });

    test('굳혀 둔 상태에 없던 오답이 다른 기기에서 오면 거기서부터 다시 센다', () {
      final old = ProblemState('p')..setMark(ReviewMark(open: true, since: t0, at: at(5), stage: 2, next: at(12)));
      ProblemState with_(List<Attempt> l) => ProblemState.rebuild(l, {'p': old})['p']!;
      final mine = [_att('w', false, t0), _att('1', true, at(2)), _att('2', true, at(5))];
      expect(with_(mine).reviewStage, 2);
      final s = with_([mine[0], mine[1], _att('far', false, at(3)), mine[2]]);
      expect((s.reviewStage, s.nextReviewAt), (1, at(5) + 3 * _day));
    });

    test('저장된 상태는 그대로 읽고, 다시 셈해도 바뀌지 않는다', () async {
      final sv = _Server()..down = true;
      Map<String, Object?> state(String id, {bool wn = false, int stage = 0, int? next, int? resolved, bool bm = false, String note = ''}) =>
          {'id': id, 'n': 2, 'c': 1, 'w': 1, 'last': true, 'lastAt': t0 + _min, 'wn': wn, 'stage': stage, 'next': next, 'resolved': resolved, 'bm': bm, 'note': note};
      final a = await _device(sv, 'une', state: {
        'attempts': [
          for (final p in ['done', 'hand', 'mid']) ...[
            _att('w$p', false, t0, tracked: false, p: p).toJson(),
            _att('c$p', true, t0 + _min, tracked: false, p: p).toJson(),
          ],
        ],
        'states': [
          state('done', stage: 3, resolved: t0 + _min),
          state('hand', stage: 1, resolved: t0 + _hour, bm: true, note: '메모'),
          state('mid', wn: true, stage: 1, next: at(5)),
          state('only', bm: true),
        ],
      });
      void check() {
        expect(a.stateOf('done').inWrongNote, isFalse);
        expect(a.stateOf('hand').inWrongNote, isFalse);
        expect(a.stateOf('hand').resolvedAt, t0 + _hour);
        expect(a.stateOf('hand').note, '메모');
        expect((a.stateOf('mid').inWrongNote, a.stateOf('mid').reviewStage, a.stateOf('mid').nextReviewAt), (true, 1, at(5)));
        expect({for (final s in a.bookmarks) s.baseId}, {'hand', 'only'});
      }

      check();
      a.seedAttempts([...a.attempts]);
      check();
      expect(a.stateOf('mid').attempts, 2);
    });
  });

  group('풀이와 오답노트', () {
    test('번갈아 쓴 두 기기의 풀이가 합쳐지고, 여러 번 맞춰도 늘어나지 않는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await _solve(a, 'p1', false);
      await _solve(b, 'p2', false);
      await _solve(b, 'p1', true);
      expect(a.unsyncedCount, 1);
      await _swap(a, b);
      expect(a.unsyncedCount, 0);
      _same(a, b);
      expect(a.attempts, hasLength(3));
      expect({for (final s in a.wrongNote) s.baseId}, {'p1', 'p2'});
      expect((a.stateOf('p1').attempts, a.stateOf('p1').wrong), (2, 1));
      expect(a.weakTopics, isNotEmpty, reason: '분석도 합친 기록으로');
      await _swap(a, b);
      expect(a.attempts, hasLength(3));
      expect(sv.room('une').wrongNote!.toSet(), {'p1', 'p2'}, reason: '선생님 화면의 오답도 합친 것');
    });

    test('바뀐 것만 오간다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      for (var i = 0; i < 5; i++) {
        await _solve(a, 'p$i', i.isEven);
      }
      await _swap(a, b);
      sv.bodies.clear();
      await _solve(b, 'q', true);
      await _swap(b, a);
      expect(sv.bodies.first['since'], greaterThan(0));
      expect(sv.bodies.any((x) => (x['study'] as Map)['spans'] is List && ((x['study'] as Map)['spans'] as List).isNotEmpty), isFalse);
      expect(a.attempts, hasLength(6));
    });

    test('손으로 졸업 · 되돌리기 · 북마크 · 메모는 나중 것이 이기고, 다시 셈해도 남는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      for (final p in ['p1', 'p2', 'p3']) {
        await _solve(a, p, false);
      }
      await _swap(a, b);
      a.markResolved('p1');
      a.toggleBookmark('p2');
      b.setNote('p3', '부호 조심');
      await _solve(b, 'p2', true);
      await _swap(a, b);
      _same(a, b);
      expect(b.stateOf('p1').inWrongNote, isFalse);
      expect(b.stateOf('p2').bookmarked, isTrue);
      expect(a.stateOf('p3').note, '부호 조심');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      b.addToWrongNote('p1');
      b.toggleBookmark('p2');
      await _swap(a, b);
      _same(a, b);
      expect(a.stateOf('p1').inWrongNote, isTrue);
      expect(a.stateOf('p2').bookmarked, isFalse);
      await _solve(a, 'p1', true); // 손으로 넣은 것은 바로 복습할 수 있다
      expect(a.stateOf('p1').reviewStage, 1);
      await _swap(a, b);
      _same(a, b);
    });

    test('졸업하기 전에 다른 기기에서 틀린 것이 늦게 와도 되돌아오지 않고, 졸업한 뒤 틀리면 돌아온다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await _solve(a, 'p', false);
      await _swap(a, b);
      await _solve(b, 'p', false);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      a.markResolved('p');
      await _swap(a, b);
      _same(a, b);
      expect(b.stateOf('p').inWrongNote, isFalse);
      await _solve(b, 'p', false);
      await _swap(a, b);
      expect(a.stateOf('p').inWrongNote, isTrue);
    });

    test('예전 앱을 쓰던 두 기기: 저마다의 졸업 · 오답 · 북마크가 남는다', () async {
      final sv = _Server();
      final t = _now - 10 * _day;
      Map<String, Object?> old(String who, bool done) => {
            'attempts': [
              _att('w$who', false, t, tracked: false, p: 'p$who').toJson(),
              _att('shared', false, t + 1, tracked: false, p: 's').toJson(),
              if (done) for (var i = 1; i < 4; i++) _att('c$who$i', true, t + i * _hour, tracked: false, p: 's').toJson(),
            ],
            'states': [
              {'id': 'p$who', 'n': 1, 'w': 1, 'last': false, 'lastAt': t, 'wn': true, 'stage': 0, 'next': t + _day, 'bm': true},
              {'id': 's', 'n': 4, 'w': 1, 'last': done, 'lastAt': done ? t + 3 * _hour : t + 1, 'wn': !done, 'stage': done ? 3 : 0, 'next': done ? null : t + _day, 'resolved': done ? t + 3 * _hour : null},
            ],
            'synced': 0,
          };
      // 옛 앱이 남긴 서버의 오답 목록에는 마지막에 맞춘 기기 것만 있다
      sv.room('une').wrongNote = ['pB', 's'];
      final a = await _device(sv, 'une', state: old('A', true)), b = await _device(sv, 'une', state: old('B', false));
      await _swap(a, b);
      _same(a, b);
      expect({for (final s in a.wrongNote) s.baseId}, {'pA', 'pB'}, reason: '한쪽에서 졸업한 s 는 돌아오지 않는다');
      expect({for (final s in a.bookmarks) s.baseId}, {'pA', 'pB'});
      expect({for (final x in a.attempts) x.id}, {'wA', 'wB', 'shared', 'cA1', 'cA2', 'cA3'});
    });

    test('기록 초기화: 다른 기기에서도 지워지고 되살아나지 않는다. 그 뒤에 푼 것은 남는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une'), late = await _device(sv, 'une');
      await _solve(a, 'p1', false);
      await _solve(b, 'p2', false);
      b.toggleBookmark('p2');
      await _swap(a, b);
      await late.syncRecords();
      await _solve(late, 'p3', false); // 초기화 전에 풀고 아직 안 올렸다
      sv.down = true;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await a.resetRecords();
      expect(await a.syncRecords(), isFalse);
      await _solve(b, 'p4', false); // 초기화 뒤에 다른 기기에서 풀었다
      sv.down = false;
      await _swap(b, a);
      await _swap(late, a);
      await b.syncRecords();
      for (final d in [a, b, late]) {
        expect([for (final x in d.attempts) x.baseId], ['p4']);
        expect([for (final s in d.wrongNote) s.baseId], ['p4']);
        expect(d.bookmarks, isEmpty);
      }
      final fresh = await _device(sv, 'une');
      expect(fresh.attempts, hasLength(1));
    });

    test('답을 기다리는 사이에 초기화해도 받은 것이 되살아나지 않는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await _solve(a, 'p1', false);
      await a.syncRecords();
      final hold = Completer<void>();
      sv.gate = hold.future;
      final f = b.syncRecords();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await b.resetRecords();
      sv.gate = null;
      hold.complete();
      expect(await f, isTrue);
      expect(b.attempts, isEmpty);
      await _swap(a, b);
      expect(a.attempts, isEmpty);
    });

    test('계정이 다르면 섞이지 않고, 답을 기다리는 사이에 프로필을 바꿔도 섞이지 않는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), other = await _device(sv, 'kim');
      await _solve(a, 'p1', false);
      a.studyClock.spans = [StudySpan(_now - _hour, _now - _min, 'em1', false)];
      await a.syncRecords();
      await other.syncRecords();
      expect(other.attempts, isEmpty);
      expect(other.studyClock.spans, isEmpty);

      final b = await _device(sv, 'une', disk: MemoryStorage()..data['profiles.json'] = jsonEncode({
            'current': 'a_une',
            'list': [
              for (final u in ['une', 'kim'])
                {'id': 'a_$u', 'name': u, 'account': {'server': '', 'token': u, 'userId': u, 'role': 'student', 'name': u}},
            ],
          }));
      await _solve(a, 'p2', false);
      await a.syncRecords();
      final hold = Completer<void>();
      sv.gate = hold.future;
      final f = b.syncRecords();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await b.switchProfile('a_kim');
      sv.gate = null;
      hold.complete();
      expect(await f, isFalse);
      expect(b.attempts, isEmpty);
      await b.syncRecords();
      expect(sv.room('kim').attempts, isEmpty);
      await b.switchProfile('a_une');
      await b.syncRecords();
      expect(b.attempts, hasLength(2));
    });

    test('아무렇게나 쓰고 아무 때나 맞춰도 세 기기가 같아진다', () async {
      for (var seed = 1; seed <= 6; seed++) {
        final sv = _Server(), rnd = math.Random(seed);
        final ds = [for (var i = 0; i < 3; i++) await _device(sv, 'une')];
        for (var i = 0; i < 40; i++) {
          final d = ds[rnd.nextInt(3)], p = 'p${rnd.nextInt(4)}';
          switch (rnd.nextInt(12)) {
            case < 5:
              await _solve(d, p, rnd.nextBool());
            case 5:
              d.markResolved(p);
            case 6:
              d.addToWrongNote(p);
            case 7:
              d.toggleBookmark(p);
            case 8:
              d.setNote(p, '$i');
            case 9 when rnd.nextInt(4) == 0:
              await d.resetRecords();
            case _:
              await d.syncRecords();
          }
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        for (final d in [...ds, ...ds]) {
          expect(await d.syncRecords(), isTrue);
        }
        _same(ds[0], ds[1]);
        _same(ds[0], ds[2]);
        final wrong = [for (final s in ds[0].wrongNote) s.baseId]..sort();
        expect([...sv.room('une').wrongNote!]..sort(), wrong, reason: 'seed $seed');
        // 처음부터 다시 셈해도 같다
        final before = {for (final s in ds[0].states.values) s.baseId: jsonEncode(s.toJson())};
        ds[0].seedAttempts([...ds[0].attempts]);
        expect({for (final s in ds[0].states.values) s.baseId: jsonEncode(s.toJson())}, before, reason: 'seed $seed');
      }
    });

    test('끊겼다 이어지면 다시 보낸다 (껐다 켜도 남는다)', () async {
      final sv = _Server();
      final disk = MemoryStorage();
      final a = await _device(sv, 'une', disk: disk);
      sv.down = true;
      await _solve(a, 'p1', false);
      a.markResolved('p1');
      expect(await a.syncRecords(), isFalse);
      await a.saveNow();
      sv.down = false;
      final again = await _device(sv, 'une', disk: disk);
      expect(again.unsyncedCount, 0);
      final b = await _device(sv, 'une');
      expect(b.attempts, hasLength(1));
      expect(b.stateOf('p1').inWrongNote, isFalse);
    });

    test('서버가 새로 만들어졌거나 되돌아갔으면 가진 것을 모두 다시 올린다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une');
      await _solve(a, 'p1', false);
      a.toggleBookmark('p1');
      a.sessions = [StudySession(_now - 3 * _hour, _hour)];
      a.studyClock.spans = [StudySpan(_now - _hour, _now - _min, 'em1', false)];
      await a.syncRecords();
      sv.rooms.clear();
      sv.era++;
      expect(await a.syncRecords(), isTrue);
      final r = sv.room('une');
      expect((r.attempts.length, r.marks.length, r.spans.length), (1, 1, 2));
      expect(a.attempts, hasLength(1));
    });
  });

  group('공부시간', () {
    final day = dayKey(DateTime.now().subtract(const Duration(days: 2)));
    final from = DateTime.parse(day).add(const Duration(hours: 9)).millisecondsSinceEpoch;
    Future<(AppState, AppState)> two(_Server sv) async {
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      a.studyClock.since = from - _day;
      b.studyClock.since = from - _hour;
      return (a, b);
    }

    test('두 기기의 구간을 모으고, 같은 때 쓴 시간은 한 번만 센다', () async {
      final sv = _Server();
      final (a, b) = await two(sv);
      a.studyClock.spans = [StudySpan(from, from + _hour, 'em1', true)];
      a.sessions = [StudySession(from + 2 * _hour, _hour)];
      b.studyClock.spans = [StudySpan(from + 30 * _min, from + 90 * _min, 'phy', true), StudySpan(from + 150 * _min, from + 200 * _min, 'phy', true)];
      expect(a.totalStudyMsOn(day), _hour, reason: '타이머는 더하지 않는다');
      await _swap(a, b);
      for (final d in [a, b]) {
        expect(d.studyMsOn(day), _hour);
        expect(d.appStudyMsOn(day), 140 * _min);
        expect(d.studyClock.bySubject([day], d.attempts), {'em1': _hour, 'phy': 80 * _min}, reason: '과목별 합도 두 번 세지 않는다');
        expect(d.studyClock.since, from - _day);
      }
      await _swap(a, b);
      expect((a.studyClock.spans.length, a.sessions.length, sv.room('une').spans.length), (3, 1, 4));
    });

    test('재고 있는 구간은 끝난 뒤에 올리고, 이어서 늘어나면 고쳐 올린다', () async {
      final sv = _Server();
      final (a, b) = await two(sv);
      a.studyClock.show('x', visible: true, subjectId: 'em1', solving: true);
      a.studyClock.spans.last.end += 5000;
      a.startStudy();
      await _swap(a, b);
      expect(sv.room('une').spans, isEmpty);
      expect(b.studyClock.spans, isEmpty);
      a.studyClock.hide('x');
      await _swap(a, b);
      expect(b.studyClock.spans, hasLength(1));
      final len = b.studyClock.spans.single.end - b.studyClock.spans.single.start;
      a.studyClock.spans.single
        ..end += 60000
        ..sent = false;
      await _swap(a, b);
      expect(b.studyClock.spans.single.end - b.studyClock.spans.single.start, len + 60000);
      a.stopStudy();
    });

    test('옛 앱을 쓰는 기기에서 푼 시간은 구간으로 셈해 겹치면 한 번만, 예전 날의 숫자는 그대로', () async {
      final c = StudyClock(now: () => from + 5 * _hour, onClosed: () {})..load({'since': from, 'spans': [[from, from + _hour, 'em1', 1]]});
      final l = [
        _att('1', true, from - _hour, tracked: false, ms: 10 * _min), // 재기 시작하기 전: 그대로 더한다
        _att('2', true, from + 30 * _min, tracked: false, ms: 20 * _min), // 겹친다
        _att('3', true, from + 100 * _min, tracked: false, ms: 20 * _min), // 다른 기기에서만
        _att('4', true, from + 200 * _min, ms: 20 * _min), // 새 앱: 구간으로 따로 온다
      ];
      expect(c.appMs(day, l), 90 * _min);
      expect(c.bySubject([day], l), {'em1': 90 * _min});
    });

    test('서버가 줄인 오래된 날은 합계로 본다', () async {
      final sv = _Server();
      final (a, _) = await two(sv);
      a.studyClock.spans = [StudySpan(from, from + _hour, 'em1', true)];
      a.sessions = [StudySession(from + _hour, _hour)];
      await a.syncRecords();
      expect(a.totalStudyMsOn(day), _hour);
      final r = sv.room('une');
      r
        ..spans.clear()
        ..folded = DateTime.parse(day).add(const Duration(days: 1)).millisecondsSinceEpoch
        ..days = {day: {'t': _hour, 'a': _hour, 's': {'em1': _hour}}}
        ..q += 1;
      await a.syncRecords();
      expect((a.studyClock.spans.length, a.sessions.length), (0, 0));
      expect((a.studyMsOn(day), a.appStudyMsOn(day)), (_hour, _hour));
      expect(a.studyClock.bySubject([day], const []), {'em1': _hour});
      final again = StudyClock(now: () => _now, onClosed: () {})..load(jsonDecode(jsonEncode(a.studyClock.toJson())));
      expect(again.appMs(day, const []), _hour, reason: '껐다 켜도 남는다');
    });

    test('기록 초기화: 푼 시간은 모든 기기에서 지우고 읽은 시간은 남긴다', () async {
      final sv = _Server();
      final (a, b) = await two(sv);
      a.studyClock.spans = [StudySpan(from, from + _hour, 'em1', true), StudySpan(from + 2 * _hour, from + 3 * _hour, 'em1', false)];
      await _swap(a, b);
      expect(b.totalStudyMsOn(day), _hour);
      await a.resetRecords();
      await _swap(a, b);
      expect((a.totalStudyMsOn(day), b.totalStudyMsOn(day)), (0, 0));
      expect((a.studyClock.spans.single.solving, b.studyClock.spans.single.solving), (false, false));
      expect((await _device(sv, 'une')).totalStudyMsOn(day), 0);
    });
  });

  group('옛 서버', () {
    test('풀이만 오가고 탈이 없다. 서버가 새것이 되면 밀린 것을 올린다', () async {
      final sv = _Server()..old = true;
      final a = await _device(sv, 'une');
      await _solve(a, 'p1', false);
      a.toggleBookmark('p1');
      a.sessions = [StudySession(_now - 3 * _hour, _hour)];
      expect(await a.syncRecords(), isTrue);
      expect(a.unsyncedCount, 0);
      expect(a.stateOf('p1').bookmarked, isTrue);
      sv.old = false;
      expect(await a.syncRecords(), isTrue);
      final r = sv.room('une');
      expect((r.marks.length, r.spans.length), (1, 1));
    });

    test('새 기기에서 되살리기: 옛 앱의 오답 목록에 없는 문제는 졸업한 것으로 본다', () async {
      for (final old in [true, false]) {
        final sv = _Server()..old = old;
        final t = _now - 5 * _day;
        final r = sv.room('une');
        for (final x in [_att('1', false, t, tracked: false, p: 'open'), _att('2', false, t + 1, tracked: false, p: 'done')]) {
          r.attempts[x.id] = (x.toJson(), r.q = 1);
        }
        r
          ..wrongNote = ['open']
          ..learner = (Learner()..workbooks = ['w']).toJson();
        final st = MemoryStorage();
        final a = AppState(storage: st, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false, accountApi: (acc) => _Api(sv, acc));
        await a.init();
        addTearDown(a.dispose);
        a.profile.account = Account(server: '', token: 'une', userId: 'une', loginId: 'une', role: 'student', name: 'une');
        a.recordSync.restoring = true;
        sv.down = true;
        expect(await a.syncRecords(), isFalse);
        expect(r.learner!['workbooks'], ['w'], reason: '받지 못했으면 빈 설정으로 덮어쓰지 않는다');
        sv.down = false;
        expect(await a.syncRecords(), isTrue);
        expect(a.attempts, hasLength(2));
        expect(a.learner.workbooks, ['w']);
        expect([for (final s in a.wrongNote) s.baseId], ['open']);
        expect(a.unsyncedCount, 0);
        expect(r.wrongNote, ['open']);
      }
    });
  });

  final server = Platform.environment['COMMUNITY_SERVER'];
  test('진짜 서버: 두 기기의 풀이 · 졸업 · 공부시간이 합쳐지고, 초기화가 전해지고, 남의 계정은 못 본다', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      Future<AppState> dev() async {
        final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
        await a.init();
        addTearDown(a.dispose);
        return a;
      }

      final a = await dev(), b = await dev(), other = await dev();
      Future<void> join(AppState x, String id) =>
          x.signup(server: server!, role: 'student', loginId: id, password: 'stud-pass', name: '가', grade: '한양대', studentCode: 'CI-HYU');
      await join(a, 'r$stamp');
      await join(other, 'q$stamp');
      final day = dayKey(DateTime.now().subtract(const Duration(days: 2)));
      final from = DateTime.parse(day).add(const Duration(hours: 9)).millisecondsSinceEpoch;
      a.studyClock
        ..since = from - _day
        ..spans = [StudySpan(from, from + _hour, 'em1', true)];
      await _solve(a, 'p1', false);
      await _solve(a, 'p2', false);
      await a.syncRecords();
      await b.login(server: server!, loginId: 'r$stamp', password: 'stud-pass');
      _same(a, b);
      expect(b.totalStudyMsOn(day), _hour);
      b.sessions = [StudySession(from + 30 * _min, _hour)];
      b.markResolved('p1');
      b.toggleBookmark('p2');
      b.setNote('p2', '메모');
      await _solve(b, 'p2', true);
      await _swap(b, a);
      _same(a, b);
      expect([for (final s in a.wrongNote) s.baseId], ['p2']);
      expect(a.stateOf('p2').note, '메모');
      expect((a.totalStudyMsOn(day), b.totalStudyMsOn(day)), (_hour, _hour)); // 타이머는 더하지 않는다
      expect(await other.syncRecords(), isTrue);
      expect((other.attempts.length, other.studyClock.spans.length), (0, 0));

      await a.resetRecords();
      await _swap(a, b);
      expect((b.attempts.length, b.states.length, b.totalStudyMsOn(day)), (0, 0, 0));
      final c = await dev();
      await c.login(server: server, loginId: 'r$stamp', password: 'stud-pass');
      expect(c.attempts, isEmpty);
      expect(await c.syncRecords(), isTrue);
    }, _RealHttp());
  }, skip: server == null ? 'COMMUNITY_SERVER not set' : false);
}

class _RealHttp extends HttpOverrides {}
