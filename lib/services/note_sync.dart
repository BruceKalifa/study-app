import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app/storage.dart';
import '../ink/ink_model.dart';
import '../ink/note_paper.dart';
import 'account_api.dart';
import 'content_sync.dart';

/// 한 프로필의 필기 파일을 맡는다 — 먼저 기기에 적고, 계정이 있으면 잠깐 뒤 서버와 맞춘다 (docs/notes-api.md).
///
/// 화면은 [open] 으로 종이를 열고 [NoteSession.save] 로 저장만 하면 된다.
/// 인터넷이 없으면 보낼 종이를 적어 두었다가(앱을 껐다 켜도 남는다) 다시 이어지면 보낸다.
/// 프로필마다 따로 있어서 계정을 바꿔도 다른 사람 필기와 섞이지 않는다.
class NoteSync {
  NoteSync({
    required this.storage,
    required this.dir,
    required this.account,
    required this.tracked,
    this.auto = true,
    this.api = HttpNoteApi.new,
    this.onListed,
    this.onUnauthorized,
  });

  final Storage storage;

  /// 이 프로필의 폴더 (profiles/아이디).
  final String dir;

  /// 지금 로그인한 계정. 없으면 아무것도 보내지 않는다.
  final Account? Function() account;

  /// 계정이 있는 프로필인가 (로그아웃한 사이에 쓴 것도 다음 로그인 때 보내려고 적어 둔다).
  final bool Function() tracked;

  /// 저절로 맞춘다 (시험에서는 끄고 [sync] 를 직접 부른다).
  final bool auto;
  final NoteApi Function(Account a) api;

  /// 서버 목록을 새로 받았을 때.
  final void Function()? onListed;
  final void Function()? onUnauthorized;

  static const _dirs = {'c': 'concept_notes', 'd': 'drafts', 'a': 'ink'};
  static final _name = RegExp(r"^[A-Za-z0-9_~%!*'()-][A-Za-z0-9_.~%!*'()-]{0,399}$");

  /// 파일 이름 → 종이 열쇠 (`drafts/x.json` → `d/x`). 서버에 둘 수 없는 이름이면 null.
  static String? keyOf(String path) {
    for (final e in _dirs.entries) {
      if (path.startsWith('${e.value}/') && path.endsWith('.json')) {
        final name = path.substring(e.value.length + 1, path.length - 5);
        return _name.hasMatch(name) ? '${e.key}/$name' : null;
      }
    }
    return null;
  }

  static String? _pathOf(String key) {
    final d = key.length > 2 && key[1] == '/' ? _dirs[key[0]] : null;
    return d != null && _name.hasMatch(key.substring(2)) ? '$d/${key.substring(2)}.json' : null;
  }

  // ------------------------------------------------------------ 종이 열고 닫기
  final Map<String, _Slot> _slots = {}; // 파일 이름 → 열어 둔 종이
  bool _closed = false;
  bool _wiped = false;

  Future<_Slot> _hold(String path) async {
    final slot = _slots.putIfAbsent(path, () => _Slot(path, _read(path)));
    slot.users++;
    slot.paper = await slot.loading;
    return slot;
  }

  void _release(_Slot slot) {
    if (--slot.users == 0 && identical(_slots[slot.path], slot)) _slots.remove(slot.path);
  }

  Future<NotePaper> _read(String path) async {
    final raw = await storage.read('$dir/$path');
    if (raw != null) {
      try {
        return NotePaper.fromFile(jsonDecode(raw) as Map<String, dynamic>);
      } catch (e) {
        debugPrint('note $path broken: $e');
      }
    }
    return NotePaper();
  }

  Future<void> _write(_Slot slot) {
    if (_wiped) return Future.value();
    final p = slot.paper, keep = tracked();
    if (keep ? p.isBlank : p.isEmpty) return storage.delete('$dir/${slot.path}');
    return storage.write('$dir/${slot.path}', jsonEncode(p.toFile(tracked: keep)));
  }

  /// 종이를 연다. 기기에 있는 필기를 바로 주고, 서버에 새것이 있으면 뒤이어 [NoteSession.onRemote] 로 준다.
  Future<NoteSession> open(String path) async {
    final slot = await _hold(path);
    final s = NoteSession._(this, slot);
    slot.sessions.add(s);
    refresh(path);
    return s;
  }

  /// 기기에 저장된 필기 (없으면 null).
  Future<InkDocument?> read(String path) async {
    final slot = await _hold(path);
    _release(slot);
    return slot.paper.isEmpty ? null : slot.paper.toDocument();
  }

  /// 기기에 없으면 서버에서 받아서라도 읽는다 (다른 기기에서 푼 풀이).
  Future<InkDocument?> readOrFetch(String path) async {
    final doc = await read(path);
    final key = keyOf(path);
    if (doc != null || key == null || account() == null) return doc;
    await _ready;
    if (_listed && !onServer(key)) return null;
    await fetch(key).timeout(const Duration(seconds: 20), onTimeout: () {});
    return read(path);
  }

  /// 새 종이에 한 번에 적는다 (채점한 풀이).
  Future<void> put(String path, InkDocument doc) async {
    final slot = await _hold(path);
    final (_, changed) = slot.paper.absorb(const {}, doc);
    final done = changed ? _saved(slot) : null;
    _release(slot);
    await done;
  }

  Future<void> _saved(_Slot slot) {
    final key = keyOf(slot.path);
    if (tracked() && key != null) {
      _stuck.remove(key);
      if (_pending.add(key)) unawaited(_saveIndex());
      pushSoon();
    }
    return _write(slot);
  }

  /// 기록 초기화: 풀던 종이는 지우고(다른 기기에서도), 채점된 풀이는 이 기기에서만 치운다.
  Future<void> clearSolving() async {
    for (final f in await storage.list('$dir/drafts')) {
      final slot = await _hold('drafts/$f');
      final (_, changed) = slot.paper.absorb(slot.paper.content, InkDocument());
      if (changed) await _saved(slot);
      _release(slot);
    }
    await storage.deleteDir('$dir/ink');
    await _ready;
    _pending.removeWhere((k) => k.startsWith('a/'));
    await _saveIndex();
  }

  // ------------------------------------------------------------ 적어 두는 것 (notes_sync.json)
  String _era = '';
  int _turn = 0; // 같은 창고가 예전으로 되돌아간 횟수
  int _cursor = 0; // 서버 목록을 어디까지 봤나
  bool _scanned = false; // 이 기능 이전에 쓴 필기를 찾아 두었나
  final Set<String> _pending = {}; // 보낼 것이 있는 종이
  final Set<String> _behind = {}; // 서버에 새것이 있는 종이
  final Map<String, int> _have = {}; // 종이마다 받은 번호

  late final Future<void> _ready = _loadIndex();

  Future<void> _loadIndex() async {
    final raw = await storage.read('$dir/notes_sync.json');
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _era = '${j['era'] ?? ''}';
      _turn = (j['turn'] as num?)?.toInt() ?? 0;
      _cursor = (j['cursor'] as num?)?.toInt() ?? 0;
      _scanned = j['scanned'] == true;
      _pending.addAll([for (final k in j['pending'] as List) '$k']);
      _behind.addAll([for (final k in j['behind'] as List) '$k']);
      (j['have'] as Map).forEach((k, v) => _have.putIfAbsent('$k', () => (v as num).toInt()));
    } catch (e) {
      debugPrint('notes_sync.json broken: $e');
      _era = ''; // 처음부터 다시 맞춘다
      _cursor = 0;
      _scanned = false;
    }
  }

  Future<void> _saveIndex() async {
    await _ready; // 읽기 전에 덮어쓰지 않는다
    if (_wiped) return;
    await storage.write(
        '$dir/notes_sync.json',
        jsonEncode({
          'v': 1,
          'era': _era,
          'turn': _turn,
          'cursor': _cursor,
          'scanned': _scanned,
          'pending': [..._pending],
          'behind': [..._behind],
          'have': _have,
        }));
  }

  /// 아직 서버에 안 올라간 종이 수.
  int get waiting => _pending.length;

  /// 서버에 이 종이가 있나 (마지막으로 받은 목록 기준).
  bool onServer(String key) => _behind.contains(key) || (_have[key] ?? 0) > 0;

  // ------------------------------------------------------------ 언제 맞추나
  Timer? _soon;
  Timer? _retry;
  int _fails = 0;
  bool _listDue = false;
  bool _listed = false;
  final Map<String, Completer<void>> _want = {};
  final Set<String> _stuck = {}; // 서버가 거절한 종이 (너무 큼, 공간 없음) — 다시 쓰거나 앱을 새로 켤 때까지 보내지 않는다

  /// 앱을 켤 때·다시 볼 때·로그인했을 때: 바뀐 목록부터 받는다.
  void start() {
    if (!auto || account() == null) return;
    _listDue = true;
    unawaited(_kick());
  }

  /// 열어 본 종이를 받아 온다.
  void refresh(String path) {
    final key = keyOf(path);
    if (auto && key != null && account() != null) unawaited(fetch(key));
  }

  /// 저장하고 잠깐 뒤 보낸다. 계속 쓰고 있어도 미루지 않는다.
  void pushSoon([Duration wait = const Duration(seconds: 4)]) {
    if (!auto || _closed || account() == null || (_soon?.isActive ?? false)) return;
    _soon = Timer(wait, () => unawaited(_kick()));
  }

  /// 앱이 뒤로 갈 때 (화면들이 마지막 필기를 저장한 바로 뒤) 남은 것을 보낸다.
  void pushNow() {
    _soon?.cancel();
    pushSoon(const Duration(milliseconds: 150));
  }

  Future<void> fetch(String key) {
    final c = _want.putIfAbsent(key, Completer<void>.new);
    unawaited(_kick());
    return c.future;
  }

  /// 목록을 받고, 보낼 것을 보내고, 새것을 받는다. 다 맞췄으면 true.
  Future<bool> sync() {
    _listDue = true;
    _stuck.clear();
    return _kick();
  }

  /// 그만 맞춘다. [wipe]: 프로필을 지웠으니 늦게 온 저장도 하지 않는다.
  void close({bool wipe = false}) {
    _closed = true;
    _wiped = wipe;
    _soon?.cancel();
    _retry?.cancel();
    _endWants();
  }

  void _endWants() {
    for (final c in _want.values) {
      c.complete();
    }
    _want.clear();
  }

  // ------------------------------------------------------------ 맞추기
  Future<bool>? _running;

  Future<bool> _kick() => _running ??= _run().then((ok) {
        _running = null;
        // 끝나는 사이에 들어온 부탁
        if (ok && !_closed && (_listDue || _want.isNotEmpty)) return _kick();
        return ok;
      });

  Future<bool> _run() async {
    _retry?.cancel();
    await _ready;
    var restarts = 0;
    try {
      while (true) {
        final a = account();
        if (a == null || _closed) {
          _endWants();
          return false;
        }
        if (_listDue || _era.isEmpty) {
          _listDue = false;
          try {
            await _list(api(a));
          } catch (_) {
            _listDue = true;
            rethrow;
          }
          _listed = true;
          onListed?.call();
        }
        if (!_scanned) await _scan();
        final asks = await _nextBatch();
        if (asks.isEmpty) break;
        try {
          final replies = await api(a).sync(_era, [for (final x in asks) x.ask]);
          if (replies.length != asks.length) throw const ApiError('서버 응답을 읽지 못했어요');
          for (var i = 0; i < asks.length; i++) {
            _receive(asks[i], replies[i]);
          }
        } on ApiError catch (e) {
          if (e.status != 409 || ++restarts > 2) rethrow;
          _listDue = true; // 서버가 새로 만들어졌다 — 목록부터 다시
          continue;
        } finally {
          for (final x in asks) {
            _release(x.slot);
          }
        }
        await _saveIndex();
      }
      _fails = 0;
      return true;
    } catch (e) {
      debugPrint('note sync: $e');
      _endWants();
      final status = e is ApiError ? e.status : 0;
      if (status == 401) {
        onUnauthorized?.call();
      } else if (auto && !_closed && status != 404 && _pending.isNotEmpty) {
        _retry = Timer(Duration(seconds: math.min(600, 15 << math.min(_fails++, 6))), () => unawaited(_kick()));
      }
      return false;
    }
  }

  Future<void> _list(NoteApi api) async {
    while (true) {
      final l = await api.list(_cursor);
      if (l.era != _era || _cursor > l.rev) {
        // 처음 만났거나, 서버의 필기가 새로 만들어졌거나 예전으로 돌아갔다 → 가진 것을 전부 견준다
        if (l.era == _era) _turn++;
        _era = l.era;
        _have.clear();
        _behind.clear();
        _scanned = false;
        if (_cursor > 0) {
          _cursor = 0;
          continue;
        }
      }
      for (final (key, rev) in l.papers) {
        if (_pathOf(key) != null && rev > (_have[key] ?? 0)) _behind.add(key);
      }
      _cursor = l.next;
      if (!l.more) break;
    }
    await _saveIndex();
  }

  /// 기기에 있는 필기를 모두 보낼 목록에 올린다 (이미 보낸 것은 [_nextBatch] 가 조용히 뺀다).
  Future<void> _scan() async {
    for (final d in _dirs.values) {
      for (final f in await storage.list('$dir/$d')) {
        final key = keyOf('$d/$f');
        if (key != null) _pending.add(key);
      }
    }
    _scanned = true;
    await _saveIndex();
  }

  Future<List<_Ask>> _nextBatch() async {
    final out = <_Ask>[];
    var budget = 2 << 20;
    // 보고 있는 종이 → 보낼 종이 → 받을 종이. 채점된 풀이는 열어 볼 때만 받는다.
    final keys = {..._want.keys, ..._pending, ..._behind.where((k) => !k.startsWith('a/'))};
    var cleaned = false;
    for (final key in keys) {
      if (out.length >= 20 || budget <= 0) break;
      final path = _pathOf(key);
      final asked = _want.containsKey(key) || _behind.contains(key), stuck = _stuck.contains(key);
      if (path == null || (stuck && !asked)) {
        _want.remove(key)?.complete();
        continue;
      }
      final slot = await _hold(path);
      final p = slot.paper;
      if (p.era != '$_era.$_turn') p.rebase('$_era.$_turn');
      if (p.todo.isEmpty && !asked) {
        cleaned = _pending.remove(key) || cleaned;
        if (p.rev > 0) _have[key] = p.rev;
        _release(slot);
        continue;
      }
      final sent = stuck ? const <NoteEntry>[] : p.outgoing(budget);
      for (final e in sent) {
        budget -= 160 + (e.stroke?.points.length ?? 0) * 24;
      }
      out.add(_Ask(slot, NoteAsk(key, p.rev, p.meta, sent)));
    }
    if (cleaned && out.isEmpty) await _saveIndex();
    return out;
  }

  void _receive(_Ask x, NoteReply r) {
    final key = x.ask.key;
    if (r.later) return;
    if (r.error != null) {
      debugPrint('note $key refused: ${r.error}');
      if (!_stuck.add(key)) {
        // 받기만 하려 해도 거절한다
        _want.remove(key)?.complete();
        _behind.remove(key);
      }
      return;
    }
    final slot = x.slot;
    for (final s in slot.sessions.toList()) {
      s.beforeRemote?.call(); // 화면에 있는, 아직 저장 안 한 획부터 적는다
    }
    slot.paper.receive(r, x.ask.entries);
    unawaited(_write(slot));
    _have[key] = r.rev;
    _behind.remove(key);
    slot.paper.todo.isEmpty ? _pending.remove(key) : _pending.add(key);
    for (final s in slot.sessions.toList()) {
      s._show();
    }
    _want.remove(key)?.complete();
  }
}

class _Slot {
  _Slot(this.path, this.loading);
  final String path;
  final Future<NotePaper> loading;
  late NotePaper paper;
  int users = 0;
  final List<NoteSession> sessions = [];
}

class _Ask {
  _Ask(this.slot, this.ask);
  final _Slot slot;
  final NoteAsk ask;
}

/// 화면 하나가 열어 둔 종이. 화면이 무엇을 보고 있는지 기억해서, 화면이 모르는 획을 지우지 않는다.
class NoteSession {
  NoteSession._(this._box, this._slot) : _known = _slot.paper.content;
  final NoteSync _box;
  final _Slot _slot;
  Map<String, int> _known;
  bool _open = true;

  /// 다른 기기의 획을 합치기 직전 — 화면은 아직 저장 안 한 획을 [save] 한다.
  void Function()? beforeRemote;

  /// 다른 기기에서 온 변화: 넣거나 바꿀 획, 뺄 획 id, 종이 높이. 화면에 못 넣었으면 false.
  bool Function(List<InkStroke> put, Set<String> drop, double pageHeight)? onRemote;

  /// 지금 종이의 필기 전부 (이때부터 화면이 이것을 본다고 여긴다).
  InkDocument load() {
    _known = _slot.paper.content;
    return _slot.paper.toDocument();
  }

  /// 지금 종이의 배치 번호.
  int get sheet => _slot.paper.sheet;

  /// 아직 아무것도 못 본 화면 (저장된 필기를 읽는 중에 쓰기 시작했을 때).
  void seenNothing() => _known = {};

  Future<void> save(InkDocument doc) {
    final p = _slot.paper;
    final before = jsonEncode(p.meta);
    final (now, changed) = p.absorb(_known, doc);
    _known = now;
    if (changed) {
      final done = _box._saved(_slot);
      for (final s in _slot.sessions.toList()) {
        if (!identical(s, this)) s._show();
      }
      return done;
    }
    return p.isEmpty || jsonEncode(p.meta) == before ? Future.value() : _box._write(_slot);
  }

  void _show() {
    final f = onRemote;
    if (f == null) return;
    final now = _slot.paper.content;
    final put = [for (final s in _slot.paper.toDocument().strokes) if (_known[s.id] != now[s.id]) s];
    final drop = {for (final id in _known.keys) if (!now.containsKey(id)) id};
    if (put.isEmpty && drop.isEmpty) return;
    if (f(put, drop, _slot.paper.pageHeight)) _known = now;
  }

  void close() {
    if (!_open) return;
    _open = false;
    beforeRemote = null;
    onRemote = null;
    _slot.sessions.remove(this);
    _box._release(_slot);
  }
}

// ------------------------------------------------------------ 서버
class NoteList {
  const NoteList({required this.era, required this.rev, required this.next, this.more = false, this.papers = const []});

  /// 이 사람의 필기 창고가 만들어진 때마다 다른 값.
  final String era;
  final int rev, next;
  final bool more;
  final List<(String, int)> papers;
}

abstract class NoteApi {
  Future<NoteList> list(int since);

  /// [asks] 와 같은 순서로 답한다.
  Future<List<NoteReply>> sync(String era, List<NoteAsk> asks);
}

class HttpNoteApi implements NoteApi {
  HttpNoteApi(this.account);
  final Account account;

  Future<Map<String, dynamic>> _req(String method, String path, [Object? body]) async {
    final base = ContentSync.httpBase(account.server);
    if (base == null) throw const ApiError('서버 주소를 입력하세요');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.openUrl(method, Uri.parse('$base$path')).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${account.token}');
      if (body != null) {
        final data = gzip.encode(utf8.encode(jsonEncode(body)));
        req.headers.contentType = ContentType.json;
        req.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.headers.contentLength = data.length;
        req.add(data);
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      final text = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 60));
      Object? j;
      try {
        j = jsonDecode(text);
      } catch (_) {}
      if (res.statusCode >= 400) {
        throw ApiError(j is Map && j['error'] != null ? '${j['error']}' : '요청 실패 (${res.statusCode})', res.statusCode);
      }
      if (j is! Map) throw const ApiError('서버 응답을 읽지 못했어요');
      return j.cast<String, dynamic>();
    } on IOException {
      throw const ApiError('서버에 연결할 수 없어요');
    } on TimeoutException {
      throw const ApiError('서버 응답이 없어요');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<NoteList> list(int since) async {
    final j = await _req('GET', '/api/notes?since=$since');
    return NoteList(
      era: '${j['era']}',
      rev: (j['rev'] as num).toInt(),
      next: (j['next'] as num).toInt(),
      more: j['more'] == true,
      papers: [for (final p in j['papers'] as List) ('${(p as Map)['key']}', (p['rev'] as num).toInt())],
    );
  }

  @override
  Future<List<NoteReply>> sync(String era, List<NoteAsk> asks) async {
    final j = await _req('POST', '/api/notes/sync', {'era': era, 'papers': [for (final a in asks) a.toJson()]});
    return [for (final p in j['papers'] as List) NoteReply.fromJson((p as Map).cast<String, dynamic>())];
  }
}
