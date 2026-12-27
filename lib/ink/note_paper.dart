import 'dart:math' as math;

import 'ink_model.dart';

/// 종이 한 장의 필기 — 여러 기기에서 쓴 획을 합친다 (약속: docs/notes-api.md).
///
/// 획마다 (c, n) 이 붙는다. c 가 홀수면 있는 획, 짝수면 지운 획. 큰 쪽이 이긴다.
///  - 새 획 (1,1) → 지우면 c+1 → 되돌리면 또 c+1. 옮기거나 색을 바꾸면 n+1.
///  - 그래서 한쪽에서 옮기는 사이 다른 쪽에서 지웠으면 지운 것이 남고, 시계가 틀린 기기도 문제가 없다.
class NotePaper {
  NotePaper();

  List<InkStroke> _strokes = [];
  final Map<String, int> _sig = {}; // 있는 획의 내용 지문
  final Map<String, (int, int)> _ver = {};

  /// 아직 서버에 안 보낸 획 (지운 것 포함).
  final Set<String> todo = {};

  /// 서버의 이 종이를 어디까지 받았나.
  int rev = 0;
  String era = '';

  double pageHeight = 1400;
  int sheet = 0;
  Set<String>? notAnswer;

  bool get isEmpty => _strokes.isEmpty;

  /// 지운 흔적도 없는 종이 (파일로 남길 것이 없다).
  bool get isBlank => _strokes.isEmpty && _ver.isEmpty;

  /// 지금 있는 획 → 내용 지문.
  Map<String, int> get content => Map.of(_sig);

  (int, int) versionOf(String id) => _ver[id] ?? (0, 0);

  InkDocument toDocument() => InkDocument(
      strokes: List.of(_strokes), pageHeight: pageHeight, sheet: sheet, notAnswer: notAnswer == null ? null : {...notAnswer!});

  // ------------------------------------------------------------ 파일
  static NotePaper fromFile(Map<String, dynamic> j) {
    final p = NotePaper();
    final doc = InkDocument.fromJson(j);
    p
      ..pageHeight = doc.pageHeight
      ..sheet = doc.sheet
      ..notAnswer = doc.notAnswer;
    for (var s in doc.strokes) {
      if (p._sig.containsKey(s.id)) s = s.copyWith(id: newInkId()); // 같은 id 가 둘이면 하나를 잃지 않게
      p._strokes.add(s);
      p._sig[s.id] = strokeSig(s);
      p._ver[s.id] = (1, 1);
    }
    final sync = j['sync'];
    if (sync is! Map) {
      p.todo.addAll(p._ver.keys); // 이 기능 이전에 쓴 필기 — 전부 처음 보낸다
      return p;
    }
    p
      ..rev = (sync['rev'] as num?)?.toInt() ?? 0
      ..era = '${sync['era'] ?? ''}';
    final ver = sync['ver'];
    if (ver is Map) {
      ver.forEach((id, v) {
        if (v is! List || v.length != 2) return;
        final c = (v[0] as num).toInt();
        if (c.isOdd == p._sig.containsKey(id)) p._ver['$id'] = (c, (v[1] as num).toInt());
      });
    }
    for (final id in (sync['todo'] as List? ?? const [])) {
      if (p._ver.containsKey(id)) p.todo.add('$id');
    }
    // 이미 보낸 지움 표시는 최근 것만 기억한다 (전부는 서버가 기억한다)
    final gone = [for (final e in p._ver.entries) if (e.value.$1.isEven && !p.todo.contains(e.key)) e.key];
    gone.take(math.max(0, gone.length - _keepGone)).forEach(p._ver.remove);
    return p;
  }

  /// [tracked] 가 아니면(계정 없이 쓰기) 예전과 똑같은 모양으로 적는다.
  Map<String, dynamic> toFile({required bool tracked}) => {
        ...toDocument().toJson(),
        if (tracked)
          'sync': {
            'era': era,
            'rev': rev,
            'todo': [...todo],
            'ver': {
              for (final e in _ver.entries)
                if (e.value != (1, 1)) e.key: [e.value.$1, e.value.$2]
            },
          },
      };

  // ------------------------------------------------------------ 이 기기에서 쓴 것
  /// 화면이 알고 있던 [known] 과 지금 화면의 [doc] 을 견주어 이 기기에서 바뀐 것만 반영한다.
  /// 화면이 모르는 획(다른 기기에서 막 받은 것)은 [doc] 에 없어도 지우지 않는다.
  /// 화면이 이제 알게 된 내용과, 획이 바뀌었는지를 돌려준다.
  (Map<String, int>, bool) absorb(Map<String, int> known, InkDocument doc) {
    final now = <String, int>{};
    final wasEmpty = _strokes.isEmpty;
    final byId = {for (final s in _strokes) s.id: s};
    var changed = false;
    void put(InkStroke s, int sig, int c, int n) {
      byId[s.id] = _tidy(s);
      _sig[s.id] = sig;
      _ver[s.id] = (c, n);
      todo.add(s.id);
      changed = true;
    }

    for (final s in doc.strokes) {
      final sig = strokeSig(s);
      final before = known[s.id];
      now[s.id] = sig;
      if (before == sig || _sig[s.id] == sig) continue;
      final (c, n) = versionOf(s.id);
      if (c == 0) {
        put(s, sig, 1, 1);
      } else if (c.isOdd) {
        put(s, sig, c, n + 1);
      } else if (before == null) {
        put(s, sig, c + 1, 1); // 되돌리기로 살렸다
      } // 그 밖에는 다른 기기에서 지운 획을 옮긴 것 — 지워진 채로 둔다
    }
    for (final id in known.keys) {
      if (now.containsKey(id) || !_sig.containsKey(id)) continue;
      byId.remove(id);
      _drop(id);
      todo.add(id);
      changed = true;
    }
    if (changed) {
      // 그린 순서는 화면을 따르고, 화면이 모르는 획은 쓴 시각 자리에 끼운다
      final seen = {for (final s in doc.strokes) s.id};
      _strokes = insertByStart(
          [for (final s in doc.strokes) if (byId[s.id] case final x?) x], [for (final s in byId.values) if (!seen.contains(s.id)) s]);
    }
    pageHeight = doc.pageHeight;
    sheet = wasEmpty ? doc.sheet : math.min(sheet, doc.sheet);
    if (wasEmpty || doc.notAnswer != null) notAnswer = doc.notAnswer;
    return (now, changed);
  }

  void _drop(String id) {
    _sig.remove(id);
    _ver[id] = (versionOf(id).$1 + 1, 1);
  }

  // ------------------------------------------------------------ 서버와 주고받기
  /// 다른 서버(또는 처음부터 다시 만든 서버)를 만났다 — 가진 것을 전부 다시 보낸다.
  void rebase(String newEra) {
    era = newEra;
    rev = 0;
    todo.addAll(_ver.keys);
  }

  /// 보낼 획 (약 [budget] 바이트까지, 적어도 하나).
  List<NoteEntry> outgoing(int budget) {
    final out = <NoteEntry>[];
    if (todo.isEmpty) return out;
    final byId = {for (final s in _strokes) s.id: s};
    var size = 0;
    for (final id in todo) {
      final s = byId[id];
      final cost = 160 + (s == null ? 0 : s.points.length * 24);
      if (out.isNotEmpty && size + cost > budget) break;
      size += cost;
      final (c, n) = versionOf(id);
      out.add(NoteEntry(id, c, n, s));
    }
    return out;
  }

  Map<String, dynamic> get meta =>
      {'pageHeight': pageHeight, 'sheet': sheet, if (notAnswer != null) 'notAnswer': [...notAnswer!]};

  /// 서버의 답을 합친다. 획이 바뀌었으면 true.
  bool receive(NoteReply r, List<NoteEntry> sent) {
    if (r.reset) todo.addAll(_ver.keys);
    for (final e in sent) {
      if (versionOf(e.id) == (e.c, e.n)) todo.remove(e.id); // 보내는 사이 또 바뀐 획은 남긴다
    }
    final wasEmpty = _strokes.isEmpty;
    final byId = {for (final s in _strokes) s.id: s};
    final added = <InkStroke>[];
    var changed = false;
    for (final e in r.entries) {
      final (c, n) = versionOf(e.id);
      final s = e.stroke;
      if (c > e.c || (c == e.c && s != null && n > e.n)) {
        todo.add(e.id); // 이쪽이 더 새것 — 다시 보낸다
        continue;
      }
      todo.remove(e.id);
      if (s == null) {
        if (c == 0) continue; // 본 적 없는 획의 지움 표시
        if (byId.remove(e.id) != null) changed = true;
        _sig.remove(e.id);
        _ver[e.id] = (e.c, 1);
        continue;
      }
      final sig = strokeSig(s);
      if (_sig[e.id] != sig) {
        changed = true;
        byId.containsKey(e.id) ? byId[e.id] = s : added.add(s);
        _sig[e.id] = sig;
      }
      _ver[e.id] = (e.c, e.n);
    }
    if (r.full) {
      final there = {for (final e in r.entries) e.id};
      for (final id in _sig.keys.toList()) {
        if (there.contains(id) || todo.contains(id)) continue;
        byId.remove(id);
        _drop(id);
        changed = true;
      }
    }
    if (changed) _strokes = insertByStart([for (final s in _strokes) if (byId[s.id] case final x?) x], added);
    final m = r.meta;
    if (m != null) {
      final h = (m['pageHeight'] as num?)?.toDouble() ?? pageHeight;
      final sh = (m['sheet'] as num?)?.toInt() ?? 0;
      final na = m['notAnswer'] is List ? {for (final x in m['notAnswer'] as List) '$x'} : null;
      if (wasEmpty) {
        pageHeight = h > 0 ? h : pageHeight;
        sheet = sh;
        notAnswer = na;
      } else {
        if (h > pageHeight) pageHeight = h;
        if (sh < sheet) sheet = sh;
        if (na != null) notAnswer = {...?notAnswer, ...na};
      }
    }
    rev = r.rev;
    return changed;
  }

  static const _keepGone = 2000;

  static InkStroke _tidy(InkStroke s) {
    final w = (s.width * 1000).roundToDouble() / 1000;
    return w == s.width ? s : s.copyWith(width: w);
  }
}

/// 획의 내용 지문. 저장할 때의 정밀도로 재므로, 쪽 좌표 ↔ 화면 좌표를 오가도 그대로다.
int strokeSig(InkStroke s) {
  var h = 0x2f2c0f5d;
  void add(int v) => h = ((h ^ v) * 0x100000001b3) & 0x7fffffffffffffff;
  add(s.tool == InkTool.highlighter ? 1 : 0);
  add(s.color);
  add((s.width * 1000).round());
  if (s.pen != PenKind.fountain) add(100 + s.pen.index); // 만년필은 예전 필기와 같은 지문
  for (final p in s.points) {
    add((p.x * 10).round());
    add((p.y * 10).round());
    add((p.p * 1000).round());
    add(p.t);
  }
  return h;
}

/// [base] 의 순서는 그대로 두고, [added] 를 쓴 시각에 맞는 자리에 끼운다.
List<InkStroke> insertByStart(List<InkStroke> base, Iterable<InkStroke> added) {
  if (added.isEmpty) return base;
  final out = List.of(base);
  for (final s in added) {
    var i = out.length;
    while (i > 0 && out[i - 1].startedAt > s.startedAt) {
      i--;
    }
    out.insert(i, s);
  }
  return out;
}

/// 주고받는 획 하나 (지운 획이면 [stroke] 가 없다).
class NoteEntry {
  const NoteEntry(this.id, this.c, this.n, this.stroke);
  final String id;
  final int c, n;
  final InkStroke? stroke;

  Map<String, dynamic> toJson() => {
        'id': id,
        'c': c,
        if (stroke case final s?) ...{'n': n, 's': s.toJson()},
      };

  static NoteEntry fromJson(Map<String, dynamic> j) {
    final s = j['s'];
    return NoteEntry('${j['id']}', (j['c'] as num).toInt(), (j['n'] as num?)?.toInt() ?? 1,
        s is Map ? InkStroke.fromJson(s.cast<String, dynamic>()) : null);
  }
}

/// 종이 하나를 맞추자는 요청.
class NoteAsk {
  const NoteAsk(this.key, this.since, this.meta, this.entries);
  final String key;
  final int since;
  final Map<String, dynamic> meta;
  final List<NoteEntry> entries;

  Map<String, dynamic> toJson() => {
        'key': key,
        'since': since,
        if (entries.isNotEmpty) ...{'meta': meta, 'entries': [for (final e in entries) e.toJson()]},
      };
}

/// 종이 하나에 대한 서버의 답.
class NoteReply {
  const NoteReply({this.rev = 0, this.full = false, this.reset = false, this.later = false, this.error, this.meta, this.entries = const []});
  final int rev;

  /// 바뀐 것만이 아니라 전부 — 여기 없는 획은 다른 기기에서 지운 것이다.
  final bool full;

  /// 서버가 예전 상태로 돌아갔다 — 가진 것을 모두 다시 보낸다.
  final bool reset;

  /// 답이 커서 이 종이는 다음 번에.
  final bool later;
  final String? error;
  final Map<String, dynamic>? meta;
  final List<NoteEntry> entries;

  static NoteReply fromJson(Map<String, dynamic> j) => NoteReply(
        rev: (j['rev'] as num?)?.toInt() ?? 0,
        full: j['full'] == true,
        reset: j['reset'] == true,
        later: j['later'] == true,
        error: j['error'] as String?,
        meta: j['meta'] is Map ? (j['meta'] as Map).cast<String, dynamic>() : null,
        entries: [for (final e in (j['entries'] as List? ?? const [])) NoteEntry.fromJson((e as Map).cast<String, dynamic>())],
      );
}
