import 'dart:convert';
import 'dart:io' show HttpOverrides, Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/ink/note_paper.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/concept_book_screen.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/services/note_sync.dart';

InkStroke _s(String id, {double x = 100, double y = 100, int at = 0, double width = 3.2}) => InkStroke(
    id: id,
    tool: InkTool.pen,
    color: 0xFF1B2A4A,
    width: width,
    startedAt: at,
    points: [InkPoint(x, y, 0.5, 0), InkPoint(x + 30.3, y + 7.7, 0.6, 9)]);

InkDocument _doc(Iterable<String> ids) => InkDocument(strokes: [for (final id in ids) _s(id)]);
Set<String> _ids(InkDocument? d) => {for (final s in d?.strokes ?? const <InkStroke>[]) s.id};

/// server/notes.js 와 같은 규칙으로 도는 메모리 서버. 계정(토큰)마다 창고가 따로다.
class _Server {
  bool down = false;
  int calls = 0;
  int era = 1;
  Future<void>? gate; // 답을 늦춘다
  final rooms = <String, _Room>{};

  NoteApi api(Account a) => _Api(this, a);
  _Room room(String token) => rooms.putIfAbsent(token, _Room.new);
}

class _Room {
  int rev = 0;
  final papers = <String, Map<String, (NoteEntry, int)>>{};
  final revs = <String, int>{};
  Set<String> live(String key) => {
        for (final e in (papers[key] ?? const <String, (NoteEntry, int)>{}).values)
          if (e.$1.c.isOdd) e.$1.id
      };
}

class _Api implements NoteApi {
  _Api(this.sv, this.a);
  final _Server sv;
  final Account a;

  Future<_Room> _enter() async {
    sv.calls++;
    if (sv.down) throw const ApiError('서버에 연결할 수 없어요');
    await sv.gate;
    return sv.room(a.token);
  }

  @override
  Future<NoteList> list(int since) async {
    final r = await _enter();
    return NoteList(era: 'e${sv.era}', rev: r.rev, next: r.rev, papers: [
      for (final e in r.revs.entries)
        if (e.value > since) (e.key, e.value)
    ]);
  }

  @override
  Future<List<NoteReply>> sync(String era, List<NoteAsk> asks) async {
    final r = await _enter();
    if (era != 'e${sv.era}') throw const ApiError('다시', 409);
    return [
      for (final raw in asks)
        () {
          // 실제로 오가는 JSON 을 거친다
          final ask = (jsonDecode(jsonEncode(raw.toJson())) as Map).cast<String, dynamic>();
          final key = ask['key'] as String;
          final paper = r.papers.putIfAbsent(key, () => {});
          final got = <String>{}, lost = <String>{};
          final before = r.revs[key] ?? 0;
          for (final j in (ask['entries'] as List? ?? const [])) {
            final e = NoteEntry.fromJson((j as Map).cast<String, dynamic>());
            final mine = paper[e.id]?.$1;
            if (mine == null || e.c > mine.c || (e.c == mine.c && e.c.isOdd && e.n > mine.n)) {
              paper[e.id] = (e, r.rev + 1);
              got.add(e.id);
            } else if (e.c < mine.c || (e.c.isOdd && jsonEncode(e.toJson()) != jsonEncode(mine.toJson()))) {
              lost.add(e.id);
            }
          }
          if (got.isNotEmpty) r.revs[key] = ++r.rev;
          final since = raw.since > before ? 0 : raw.since;
          return NoteReply(rev: r.revs[key] ?? 0, reset: raw.since > before, entries: [
            for (final e in paper.values)
              if (!got.contains(e.$1.id) && (e.$2 > since || lost.contains(e.$1.id))) e.$1
          ]);
        }()
    ];
  }
}

/// [user] 로 로그인해 둔 기기 하나.
Future<AppState> _device(_Server sv, String? user, {MemoryStorage? disk}) async {
  final st = disk ?? MemoryStorage();
  if (user != null && !st.data.containsKey('profiles.json')) {
    st.data['profiles.json'] = jsonEncode({
      'current': 'a_$user',
      'list': [
        {'id': 'a_$user', 'name': user, 'account': {'server': '', 'token': user, 'userId': user, 'role': 'teacher', 'name': user}},
      ],
    });
  }
  final a = AppState(
      storage: st, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false, noteApi: sv.api);
  await a.init();
  addTearDown(a.dispose);
  return a;
}

/// 개념 쪽에 화면처럼 쓴다: 열어서 본 것에 [add] 를 더하고 [erase] 를 지운다.
Future<void> _write(AppState a, String path, {List<InkStroke> add = const [], Set<String> erase = const {}}) async {
  final n = await a.notes.open(path);
  final d = n.load();
  await n.save(InkDocument(strokes: [for (final s in d.strokes) if (!erase.contains(s.id)) s, ...add]));
  n.close();
}

const _page = 'concept_notes/c1%40p3.json';

void main() {
  group('종이 합치기', () {
    test('화면이 모르는 획은 화면에 없어도 지우지 않는다', () {
      final p = NotePaper();
      var (known, _) = p.absorb(const {}, _doc(['a']));
      p.receive(NoteReply(rev: 1, entries: [NoteEntry('b', 1, 1, _s('b'))]), const []);
      (known, _) = p.absorb(known, _doc(['a', 'c']));
      expect(_ids(p.toDocument()), {'a', 'b', 'c'});
      (known, _) = p.absorb(known, _doc(['c']));
      expect(_ids(p.toDocument()), {'b', 'c'}, reason: '화면이 알던 a 만 지운 것이다');
    });

    test('지움 → 되돌리기 → 다시 지움이 순서대로 이긴다', () {
      final p = NotePaper();
      var (known, _) = p.absorb(const {}, _doc(['a']));
      (known, _) = p.absorb(known, _doc([]));
      expect(p.versionOf('a').$1, 2);
      (known, _) = p.absorb(known, _doc(['a']));
      expect(p.versionOf('a').$1, 3);
      p.receive(NoteReply(rev: 1, entries: const [NoteEntry('a', 2, 1, null)]), const []);
      expect(_ids(p.toDocument()), {'a'}, reason: '예전 지움은 되돌린 획을 못 지운다');
      p.receive(NoteReply(rev: 2, entries: const [NoteEntry('a', 4, 1, null)]), const []);
      expect(p.isEmpty, isTrue);
    });

    test('다른 기기에서 지운 획을 이쪽에서 옮겨도 살아나지 않는다', () {
      final p = NotePaper();
      var (known, _) = p.absorb(const {}, _doc(['a']));
      p.receive(NoteReply(rev: 1, entries: const [NoteEntry('a', 2, 1, null)]), const []);
      (known, _) = p.absorb(known, InkDocument(strokes: [_s('a', x: 300)]));
      expect(p.isEmpty, isTrue);
      (known, _) = p.absorb(known, InkDocument(strokes: [_s('a', x: 300)]));
      expect(p.isEmpty, isTrue, reason: '그 화면이 또 저장해도');
    });

    test('보내는 사이에 또 바뀐 획은 다시 보낸다', () {
      final p = NotePaper();
      final (known, _) = p.absorb(const {}, _doc(['a', 'b']));
      final sent = p.outgoing(1 << 20);
      p.absorb(known, InkDocument(strokes: [_s('a', x: 200), _s('b')]));
      p.receive(const NoteReply(rev: 1), sent);
      expect(p.todo, {'a'});
    });

    test('큰 종이는 나눠 보낸다', () {
      final p = NotePaper()..absorb(const {}, _doc([for (var i = 0; i < 100; i++) 's$i']));
      final first = p.outgoing(2000);
      expect(first.length, inInclusiveRange(1, 20));
      p.receive(const NoteReply(rev: 1), first);
      expect(p.todo.length, 100 - first.length);
    });

    test('파일: 예전 모양도 읽고, 계정이 없으면 예전 모양 그대로 적는다', () {
      final old = _doc(['a', 'b']).toJson();
      final p = NotePaper.fromFile(old);
      expect(p.todo, {'a', 'b'}, reason: '이 기능 이전 필기는 처음 한 번 전부 보낸다');
      expect(jsonEncode(p.toFile(tracked: false)), jsonEncode(old));
      final (known, _) = p.absorb(p.content, _doc(['b']));
      p.absorb(known, InkDocument(strokes: [_s('b', x: 9)]));
      final q = NotePaper.fromFile((jsonDecode(jsonEncode(p.toFile(tracked: true))) as Map).cast<String, dynamic>());
      expect((q.versionOf('a'), q.versionOf('b')), ((2, 1), (1, 2)));
      expect(q.todo, {'a', 'b'});
      // 같은 id 가 둘 든 파일도 획을 잃지 않는다
      expect(NotePaper.fromFile(_doc(['x', 'x']).toJson()).toDocument().strokes, hasLength(2));
    });
  });

  group('펜 화면에 합치기', () {
    void draw(InkController c, double x) {
      c.pointerDown(Offset(x, 100), .5);
      c.pointerMove(Offset(x + 40, 130), .5);
      c.pointerUp();
    }

    test('쓰는 중에 받아도 쓰던 획이 그대로고, 되돌리기는 내 획만 되돌린다', () {
      final c = InkController(settings: InkSettings(holdToStraighten: false));
      addTearDown(c.dispose);
      draw(c, 10);
      final mine = c.strokes.single.id;
      c.pointerDown(const Offset(200, 100), .5);
      c.pointerMove(const Offset(240, 130), .5);
      c.mergeRemote([_s('far')], const {}, pageHeight: 3000);
      expect(c.active, isNotNull);
      c.pointerMove(const Offset(280, 160), .5);
      c.pointerUp();
      expect(c.strokes, hasLength(3));
      expect(c.pageHeight, 3000);
      c.undo();
      expect({for (final s in c.strokes) s.id}, {mine, 'far'});
      c.undo();
      expect({for (final s in c.strokes) s.id}, {'far'}, reason: '다른 기기의 획은 되돌리기로 안 없어진다');
      c.redo();
      c.redo();
      expect(c.strokes, hasLength(3));
    });

    test('다른 기기에서 지운 획은 되돌리기로도 안 살아난다', () {
      final c = InkController(settings: InkSettings(holdToStraighten: false));
      addTearDown(c.dispose);
      c.load(_doc(['a', 'b']));
      draw(c, 400);
      c.mergeRemote(const [], {'a'});
      c.undo();
      expect({for (final s in c.strokes) s.id}, {'b'});
    });
  });

  group('기기 두 대', () {
    test('한쪽에서 쓴 것이 다른 쪽에 보인다: 개념 쪽, 풀던 종이, 채점된 풀이', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await _write(a, _page, add: [_s('p1')]);
      await a.saveDraft('q1', _doc(['d1']));
      final p = Problem.fromJson({'id': 'q2', 'type': 'short', 'stem': 's', 'answer': '3'}, subjectId: 'm', subjectName: 'm');
      final at = await a.record(p, answer: '3', expected: '3', correct: true, timeMs: 1, mode: 'practice', inkDoc: _doc(['g1']));
      expect(a.notes.waiting, 3);
      expect(await a.notes.sync(), isTrue);
      expect(a.notes.waiting, 0);

      // 서버에서 되살린 기록에는 필기 표시가 없다
      b.seedAttempts([Attempt.fromJson({...at.toJson(), 'ink': false})]);
      expect(await b.notes.sync(), isTrue);
      expect(_ids(await b.notes.read(_page)), {'p1'});
      expect(_ids(await b.loadDraft('q1')), {'d1'});
      expect(b.attempts.single.hasInk, isTrue, reason: '필기 보기 단추가 나온다');
      expect(await b.notes.read('ink/${at.id}.json'), isNull, reason: '풀이 필기는 열어 볼 때 받는다');
      expect(_ids(await b.loadAttemptInk(at.id)), {'g1'});
      final calls = sv.calls;
      expect(_ids(await b.loadAttemptInk(at.id)), {'g1'});
      expect(await b.loadAttemptInk('없는풀이'), isNull);
      expect(sv.calls, calls, reason: '받은 뒤에는 다시 묻지 않는다');
    });

    test('동시에 쓴 것은 합쳐지고, 지운 것은 안 살아나고, 되돌린 것은 살아난다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await _write(a, _page, add: [_s('x'), _s('y'), _s('z')]);
      await a.notes.sync();
      await b.notes.sync();
      await _write(a, _page, add: [_s('a1')], erase: {'x'});
      await _write(b, _page, add: [_s('b1')], erase: {'y'});
      for (final d in [a, b, a]) {
        expect(await d.notes.sync(), isTrue);
      }
      expect(_ids(await a.notes.read(_page)), {'z', 'a1', 'b1'});
      expect(_ids(await b.notes.read(_page)), {'z', 'a1', 'b1'});

      // 화면을 연 채로 지웠다가 되돌리기
      final n = await a.notes.open(_page);
      final before = n.load();
      await n.save(InkDocument(strokes: [for (final s in before.strokes) if (s.id != 'z') s]));
      await a.notes.sync();
      await b.notes.sync();
      expect(_ids(await b.notes.read(_page)), {'a1', 'b1'});
      await n.save(before);
      n.close();
      await a.notes.sync();
      await b.notes.sync();
      expect(_ids(await b.notes.read(_page)), {'z', 'a1', 'b1'});
      // 더 바뀐 것이 없으면 주고받지 않는다
      final rev = sv.room('une').rev;
      await a.notes.sync();
      await b.notes.sync();
      expect(sv.room('une').rev, rev);
    });

    test('채점해서 치운 종이는 다른 기기에서도 치워지고, 거기서만 쓴 획은 남는다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await a.saveDraft('q', _doc(['1', '2']));
      await a.notes.sync();
      await b.notes.sync();
      expect(_ids(await b.loadDraft('q')), {'1', '2'});
      await b.saveDraft('q', _doc(['1', '2', 'late']));
      await a.deleteDraft('q');
      expect(await a.loadDraft('q'), isNull);
      for (final d in [a, b, a]) {
        await d.notes.sync();
      }
      expect(_ids(await b.loadDraft('q')), {'late'});
      expect(_ids(await a.loadDraft('q')), {'late'});
    });

    test('인터넷이 없으면 쌓아 두고, 앱을 껐다 켜도 남아서 다시 이어지면 보낸다', () async {
      final sv = _Server()..down = true;
      final disk = MemoryStorage();
      final a = await _device(sv, 'une', disk: disk);
      await _write(a, _page, add: [_s('off1')]);
      await _write(a, _page, add: [_s('off2')], erase: {'off1'});
      expect(await a.notes.sync(), isFalse);
      expect(_ids(await a.notes.read(_page)), {'off2'}, reason: '기기에는 바로 저장된다');
      a.notes.close();
      final again = await _device(sv, 'une', disk: disk);
      expect(await again.notes.sync(), isFalse);
      sv.down = false;
      expect(await again.notes.sync(), isTrue);
      expect(sv.room('une').live('c/c1%40p3'), {'off2'});
    });

    test('이 기능 이전에 기기에 있던 필기도 처음 한 번 올라간다', () async {
      final sv = _Server();
      final disk = MemoryStorage();
      const dir = 'profiles/a_une';
      disk.data['$dir/$_page'] = jsonEncode(_doc(['old1']).toJson());
      disk.data['$dir/drafts/q9.json'] = jsonEncode(_doc(['old2']).toJson());
      disk.data['$dir/ink/at1.json'] = jsonEncode(_doc(['old3']).toJson());
      final a = await _device(sv, 'une', disk: disk);
      await a.notes.sync();
      final r = sv.room('une');
      expect([r.live('c/c1%40p3'), r.live('d/q9'), r.live('a/at1')], [{'old1'}, {'old2'}, {'old3'}]);
      final rev = r.rev;
      final b = await _device(sv, 'une', disk: disk);
      await b.notes.sync();
      expect(r.rev, rev, reason: '다시 켜도 또 보내지 않는다');
    });

    test('계정마다 따로: 로그인 없이 쓴 것은 안 보내고, 바꿔 로그인해도 안 섞인다', () async {
      final sv = _Server();
      final free = await _device(sv, null);
      await _write(free, _page, add: [_s('free')]);
      expect(await free.notes.sync(), isFalse);
      expect(sv.calls, 0);
      expect(jsonDecode((free.storage as MemoryStorage).data['profiles/${free.profile.id}/$_page']!), isNot(contains('sync')));

      // 한 기기에 두 계정
      final disk = MemoryStorage();
      Map<String, Object> who(String u) =>
          {'id': 'a_$u', 'name': u, 'account': {'server': '', 'token': u, 'userId': u, 'role': 'teacher', 'name': u}};
      disk.data['profiles.json'] = jsonEncode({'current': 'a_kim', 'list': [who('kim'), who('lee')]});
      final d = await _device(sv, 'kim', disk: disk);
      final screen = await d.notes.open(_page); // kim 이 열어 둔 화면
      await screen.save(_doc(['k1']));
      final kim = d.notes;
      await d.switchProfile('a_lee');
      expect(await d.notes.read(_page), isNull, reason: 'lee 에게 kim 의 필기가 안 보인다');
      await screen.save(_doc(['k1', 'k2'])); // 바꾼 뒤 늦게 온 저장도 kim 의 것으로
      expect(await kim.sync(), isFalse, reason: '지금 계정이 아니면 보내지 않는다');
      await _write(d, _page, add: [_s('l1')]);
      await d.notes.sync();
      expect(sv.room('lee').live('c/c1%40p3'), {'l1'});
      expect(sv.room('kim').papers, isEmpty);
      await d.switchProfile('a_kim');
      await d.notes.sync();
      expect(sv.room('kim').live('c/c1%40p3'), {'k1', 'k2'});
    });

    test('로그아웃한 뒤 저장된 필기는 다시 로그인하면 올라간다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une');
      final acc = a.profile.account;
      a.profile.account = null; // 로그인이 끊김
      await _write(a, _page, add: [_s('later')]);
      expect(await a.notes.sync(), isFalse);
      expect(sv.calls, 0);
      a.profile.account = acc;
      await a.notes.sync();
      expect(sv.room('une').live('c/c1%40p3'), {'later'});
    });

    test('서버가 새로 만들어지면 기기에 있는 것을 다시 올린다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une');
      await _write(a, _page, add: [_s('p1')]);
      await a.notes.sync();
      sv.rooms.clear();
      sv.era++;
      expect(await a.notes.sync(), isTrue);
      expect(sv.room('une').live('c/c1%40p3'), {'p1'});
      // 백업에서 예전 것으로 되돌린 서버 (번호가 작아진다)
      await _write(a, _page, add: [_s('p2')]);
      await a.notes.sync();
      sv.rooms.clear();
      expect(await a.notes.sync(), isTrue);
      expect(sv.room('une').live('c/c1%40p3'), {'p1', 'p2'});
    });

    test('기록 초기화: 풀던 종이는 다른 기기에서도 지워진다', () async {
      final sv = _Server();
      final a = await _device(sv, 'une'), b = await _device(sv, 'une');
      await a.saveDraft('q', _doc(['1']));
      await _write(a, _page, add: [_s('note')]);
      await a.notes.sync();
      await b.notes.sync();
      await a.resetRecords();
      expect(await a.loadDraft('q'), isNull);
      await a.notes.sync();
      await b.notes.sync();
      expect(await b.loadDraft('q'), isNull);
      expect(_ids(await b.notes.read(_page)), {'note'}, reason: '개념 필기는 그대로');
    });
  });

  // 가짜 시계로: 저장 4초 뒤 보내기, 열 때 받기, 끊겼다 이어지면 다시 보내기
  testWidgets('저절로 맞추기', (t) async {
    final sv = _Server();
    final acc = Account(server: '', token: 'une', userId: 'une', loginId: 'une', role: 'student', name: 'une');
    NoteSync box() => NoteSync(storage: MemoryStorage(), dir: 'p', account: () => acc, tracked: () => true, api: sv.api);
    final a = box(), b = box();
    const key = 'c/c1%40p3';
    final n = await a.open(_page);
    await t.pump();
    await n.save(_doc(['1']));
    await t.pump(const Duration(seconds: 3));
    await n.save(_doc(['1', '2'])); // 계속 쓰고 있어도 미루지 않는다
    expect(sv.room('une').live(key), isEmpty);
    await t.pump(const Duration(seconds: 2));
    expect(sv.room('une').live(key), {'1', '2'});

    // 다른 기기가 종이를 연다 → 곧 화면으로 온다
    final m = await b.open(_page);
    var seen = m.load();
    m.onRemote = (put, drop, _) {
      seen = InkDocument(strokes: [for (final s in seen.strokes) if (!drop.contains(s.id)) s, ...put]);
      return true;
    };
    await t.pump();
    expect(_ids(seen), {'1', '2'});

    sv.down = true;
    await m.save(InkDocument(strokes: [...seen.strokes, _s('3')]));
    await t.pump(const Duration(seconds: 5));
    expect(b.waiting, 1);
    expect(sv.room('une').live(key), {'1', '2'});
    sv.down = false;
    await t.pump(const Duration(seconds: 16));
    expect(b.waiting, 0);
    expect(sv.room('une').live(key), {'1', '2', '3'});

    a.start(); // 앱을 다시 볼 때
    await t.pump();
    expect(_ids(await a.read(_page)), {'1', '2', '3'});
    a.close();
    b.close();
  });

  testWidgets('보내는 사이에 쓴 획도 잃지 않는다', (t) async {
    final sv = _Server()..gate = Future<void>.delayed(const Duration(seconds: 2));
    final acc = Account(server: '', token: 'une', userId: 'une', loginId: 'une', role: 'student', name: 'une');
    final a = NoteSync(storage: MemoryStorage(), dir: 'p', account: () => acc, tracked: () => true, api: sv.api);
    final n = await a.open(_page);
    await n.save(_doc(['1']));
    await t.pump(const Duration(seconds: 1));
    sv.gate = Future<void>.delayed(const Duration(seconds: 3));
    await t.pump(const Duration(milliseconds: 1500)); // 1 을 보내는 중
    await n.save(_doc(['2'])); // 그사이 1 을 지우고 2 를 썼다
    n.close();
    await t.pump(const Duration(seconds: 10));
    expect(sv.room('une').live('c/c1%40p3'), {'2'});
    expect(_ids(await a.read(_page)), {'2'});
    a.close();
  });

  group('화면', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    /// 화면(가짜 시계)과 저장소(진짜 시계)를 번갈아 돌리며 [f] 가 끝나기를 기다린다.
    Future<T> go<T>(WidgetTester t, Future<T> Function() f) async {
      final out = <T>[];
      f().then(out.add);
      for (var i = 0; out.isEmpty; i++) {
        if (i > 500) fail('끝나지 않아요');
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
        await t.pump();
      }
      return out.single;
    }

    InkController ink(WidgetTester t) => t.widget<InkCanvas>(find.byType(InkCanvas)).controller;
    void draw(InkController c, double x, double y) {
      c.pointerDown(Offset(x, y), .5);
      c.pointerMove(Offset(x + 41.37, y + 13.33), .5);
      c.pointerUp();
    }

    testWidgets('개념책: 펼침·한 쪽을 오가도 id 가 그대로고, 보는 중에 온 획이 바로 보인다', (t) async {
      PdfRasterizer.current = _Gray();
      addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1480, 924);
      addTearDown(t.view.reset);
      final concept = Concept.fromJson({
        'id': 'c1',
        'title': '개념',
        'body': '',
        'pdf': {'doc': 'd', 'pages': [3, 4], 'sizes': [[595.28, 841.89], [595.28, 841.89]]},
      });
      final sv = _Server();
      final (a, b) = (await t.runAsync(() async => (await _device(sv, 'une'), await _device(sv, 'une'))))!;
      await t.pumpWidget(AppScope(
          state: a, child: MaterialApp(theme: AppTheme.light(), home: ConceptBookScreen(concepts: [concept]))));
      await settle(t);
      draw(ink(t), 111.11, 200.2); // 3쪽
      draw(ink(t), 733.7, 300.3); // 4쪽
      final [left, right] = [for (final s in ink(t).strokes) s.id];
      await t.pump(const Duration(seconds: 1)); // 자동 저장
      expect(await go(t, a.notes.sync), isTrue);
      expect(sv.room('une').live('c/c1%40p3'), {left});
      expect(sv.room('une').live('c/c1%40p4'), {right});

      // 다른 기기가 같은 쪽에 쓰고, 이쪽 획을 하나 지운다
      await go(t, () async {
        await b.notes.sync();
        await _write(b, _page, add: [_s('far', x: 500)]);
        await _write(b, 'concept_notes/c1%40p4.json', erase: {right});
        await b.notes.sync();
      });
      draw(ink(t), 50, 50); // 아직 저장 안 된 획
      final fresh = ink(t).strokes.last.id;
      await go(t, a.notes.sync);
      await t.pump();
      expect({for (final s in ink(t).strokes) s.id}, {left, 'far', fresh});
      expect(ink(t).strokes.firstWhere((s) => s.id == 'far').points.first.x, closeTo(248, .01), reason: '펼침 자리로 옮겨 그린다');
      ink(t).undo();
      expect({for (final s in ink(t).strokes) s.id}, {left, 'far'});
      ink(t).redo();
      await t.pump(const Duration(seconds: 1));
      await go(t, a.notes.sync);

      // 자리를 바꿔 가며 다시 저장해도 "고친 획" 이 생기지 않는다
      final rev = sv.room('une').rev;
      for (final size in const [Size(924, 1480), Size(1480, 924)]) {
        t.view.physicalSize = size;
        await settle(t);
        expect({for (final s in ink(t).strokes) s.id}, {left, 'far', fresh});
        final c = ink(t);
        c.committed.value++; // 바뀐 것 없이 저장
        await t.pump(const Duration(seconds: 1));
      }
      await go(t, a.notes.sync);
      expect(sv.room('une').rev, rev);

      // 이쪽에서 막 지운(아직 저장 전) 획을 다른 기기가 옮겨도 지워진 채로 둔다
      await go(t, () async {
        await b.notes.sync();
        final n = await b.notes.open(_page);
        await n.save(InkDocument(strokes: [for (final s in n.load().strokes) s.id == left ? s.translated(40, 0) : s]));
        n.close();
        await b.notes.sync();
      });
      ink(t)
        ..selection.add(left)
        ..deleteSelection();
      await go(t, a.notes.sync);
      expect({for (final s in ink(t).strokes) s.id}, {'far', fresh});
      expect(sv.room('une').live('c/c1%40p3'), {'far', fresh});
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('풀이 화면: 푸는 중에 온 획이 합쳐지고, 내 저장이 그것을 지우지 않는다', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1480, 924);
      addTearDown(t.view.reset);
      final p = Problem.fromJson({'id': 'q', 'type': 'essay', 'stem': '풀어라', 'answer': '3'}, subjectId: 'm', subjectName: 'm');
      final sv = _Server();
      final (a, b) = (await t.runAsync(() async => (await _device(sv, 'une'), await _device(sv, 'une'))))!;
      await t.pumpWidget(
          AppScope(state: a, child: MaterialApp(theme: AppTheme.light(), home: SolveScreen(title: 't', problems: [p]))));
      await settle(t);
      draw(ink(t), 600, 500);
      final mine = ink(t).strokes.single.id;
      await go(t, () async {
        await b.saveDraft('q', _doc(['far']));
        await b.notes.sync();
        await a.notes.sync();
      });
      await t.pump();
      expect({for (final s in ink(t).strokes) s.id}, {mine, 'far'});
      draw(ink(t), 700, 600);
      await t.pump(const Duration(seconds: 3));
      await go(t, () async {
        await a.notes.sync();
        await b.notes.sync();
      });
      expect(_ids(await go(t, () => b.loadDraft('q'))), hasLength(3));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });

  // CI 가 띄운 진짜 서버로 (server/notes.js 와 앱이 같은 약속을 쓰는지)
  final server = Platform.environment['COMMUNITY_SERVER'];
  test('진짜 서버: 가입한 두 기기가 합치고, 새 기기가 풀이 필기를 되살리고, 남의 계정은 못 본다', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      Future<AppState> dev() async {
        final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
        await a.init();
        addTearDown(a.dispose);
        return a;
      }

      final a = await dev(), b = await dev(), other = await dev();
      await a.signup(server: server!, role: 'student', loginId: 'n$stamp', password: 'stud-pass', name: '가', grade: '한양대', studentCode: 'CI-HYU');
      await other.signup(server: server, role: 'student', loginId: 'o$stamp', password: 'stud-pass', name: '나', grade: '한양대', studentCode: 'CI-HYU');
      await _write(a, _page, add: [_s('x', width: 6.4516), _s('y')]);
      final p = Problem.fromJson({'id': 'q2', 'type': 'short', 'stem': 's', 'answer': '3'}, subjectId: 'm', subjectName: 'm');
      final at = await a.record(p, answer: '3', expected: '3', correct: true, timeMs: 1000, mode: 'practice', inkDoc: _doc(['g1']));
      expect(await a.syncRecords(), isTrue);
      expect(await a.notes.sync(), isTrue);
      expect(a.notes.waiting, 0);

      await b.login(server: server, loginId: 'n$stamp', password: 'stud-pass');
      expect(await b.notes.sync(), isTrue);
      expect(_ids(await b.notes.read(_page)), {'x', 'y'});
      expect(b.attempts.single.hasInk, isTrue);
      expect(_ids(await b.loadAttemptInk(at.id)), {'g1'});

      await _write(a, _page, add: [_s('a1')], erase: {'x'});
      await _write(b, _page, add: [_s('b1')], erase: {'y'});
      for (final d in [a, b, a]) {
        expect(await d.notes.sync(), isTrue);
      }
      expect(_ids(await a.notes.read(_page)), {'a1', 'b1'});
      expect(_ids(await b.notes.read(_page)), {'a1', 'b1'});

      expect(await other.notes.sync(), isTrue);
      expect(await other.notes.read(_page), isNull);
      await _write(a, _page, add: [_s('last')]);
      await a.logout(); // 나가기 전에 남은 필기를 보낸다
      await b.notes.sync();
      expect(_ids(await b.notes.read(_page)), {'a1', 'b1', 'last'});
    }, _RealHttp());
  }, skip: server == null ? 'COMMUNITY_SERVER not set' : false);
}

class _RealHttp extends HttpOverrides {}

class _Gray implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt) async {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 8, 8), ui.Paint());
    return rec.endRecording().toImageSync(8, 8);
  }
}
