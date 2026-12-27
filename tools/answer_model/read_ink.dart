// 필기 → 읽은 답. 실제 필기나 합성한 답으로 맞는 비율을 잰다 (화면·네이티브 없이 순수 Dart).
//
//   dart run tools/answer_model/read_ink.dart 파일… [--model assets/answer_model/model.bin] [--wrong 20] [--all]
//
// 파일 한 개 = JSON 하나 또는 줄마다 JSON 하나:
//   {"answer": "-3/4", "strokes": [...]}                 정답 글자와 답칸의 획들 (answer 가 없으면 읽은 것만 보여 준다)
//   {"answer": "...", "ink": {"strokes": [...]}}         앱의 InkDocument 그대로
//   획 하나는 앱의 {"points": [[x, y, 압력, 시간], …]} 또는 [x0, y0, x1, y1, …].
//   "box": [왼쪽, 위, 오른쪽, 아래] 를 주면 그 안에 가운데가 든 획만 쓴다 (한 쪽 전체 필기에서 답칸만).
// 정답은 맞았는지 볼 때와 답의 생김새(숫자 / i 포함 / 식 / e·ln·sin 이 든 수, 여러 값)를 정할 때만 쓴다 — 앱과 같다.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:study_app/services/answer_reader.dart';

AnswerSymbols symbolsOf(String a) {
  final t = a.replaceAll(RegExp(AnswerLayout.functions.join('|')), '');
  bool only(String letters) => RegExp('^[0-9+\\-*×/^().,√π±$letters]*\$').hasMatch(t);
  if (t == a && only('')) return AnswerSymbols.numeric;
  if (t == a && only('ij')) return AnswerSymbols.complex;
  if (only('e')) return AnswerSymbols.constant;
  return only('eij') ? AnswerSymbols.complexConstant : AnswerSymbols.formula;
}

/// 채점기가 같은 답으로 보는 것: c 와 C, 허수단위 i 와 j.
bool same(String a, String b) => _plain(a) == _plain(b);
String _plain(String t) => t.replaceAll('C', 'c').replaceAll('j', 'i');

List<List<double>> strokesOf(Map<String, dynamic> j) {
  final raw = (j['strokes'] ?? (j['ink'] as Map?)?['strokes'] ?? const []) as List;
  final out = <List<double>>[];
  for (final s in raw) {
    if (s is Map) {
      if (s['tool'] == 'highlighter') continue;
      out.add([for (final p in s['points'] as List) ...[((p as List)[0] as num).toDouble(), (p[1] as num).toDouble()]]);
    } else {
      out.add([for (final v in s as List) (v as num).toDouble()]);
    }
  }
  final box = (j['box'] as List?)?.cast<num>();
  if (box == null) return out;
  return [
    for (final s in out)
      if (s.isNotEmpty && _inside(s, box)) s
  ];
}

bool _inside(List<double> s, List<num> b) {
  var x = 0.0, y = 0.0;
  for (var i = 0; i < s.length; i += 2) {
    x += s[i];
    y += s[i + 1];
  }
  x /= s.length / 2;
  y /= s.length / 2;
  return x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3];
}

void main(List<String> args) {
  var model = 'assets/answer_model/model.bin', wrong = 20;
  var all = false;
  final files = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--model':
        model = args[++i];
      case '--wrong':
        wrong = int.parse(args[++i]);
      case '--all':
        all = true;
      default:
        files.add(args[i]);
    }
  }
  final bytes = File(model).readAsBytesSync();
  final reader = AnswerReader.fromBytes(ByteData.sublistView(bytes));
  final n = <String, int>{}, one = <String, int>{}, three = <String, int>{};
  final conf = <(double, bool)>[];
  final misses = <String>[];
  final times = <int>[];
  for (final f in files) {
    final text = File(f).readAsStringSync();
    List<Map<String, dynamic>> rows;
    try {
      final j = json.decode(text);
      rows = j is List ? j.cast<Map<String, dynamic>>() : [j as Map<String, dynamic>];
    } on FormatException {
      rows = [for (final l in const LineSplitter().convert(text)) if (l.trim().isNotEmpty) json.decode(l) as Map<String, dynamic>];
    }
    for (final j in rows) {
      final want = (j['answer'] as String?)?.replaceAll(' ', '');
      final strokes = strokesOf(j);
      final w = Stopwatch()..start();
      final got = reader.readSync(strokes,
          symbols: j['shape'] != null ? AnswerSymbols.values.byName(j['shape'] as String) : symbolsOf(want ?? ''),
          list: j['list'] as bool? ?? (want ?? '').contains(','));
      times.add(w.elapsedMicroseconds);
      if (want == null || all) stdout.writeln('${want ?? '?'}\t${got.join('  ')}');
      if (want == null) continue;
      final k = j['kind'] as String? ?? '답';
      final hit = got.isNotEmpty && same(got.first.text, want);
      for (final key in [k, '전체']) {
        n[key] = (n[key] ?? 0) + 1;
        if (hit) one[key] = (one[key] ?? 0) + 1;
        if (got.take(3).any((g) => same(g.text, want))) three[key] = (three[key] ?? 0) + 1;
      }
      conf.add((got.isEmpty ? 0 : got.first.confidence, hit));
      if (!hit) misses.add('$k\t$want\t→ ${got.take(3).join('  ')}');
    }
  }
  for (final k in n.keys.toList()..sort()) {
    String pc(int? v) => '${((v ?? 0) * 100 / n[k]!).toStringAsFixed(1)}%';
    stdout.writeln('$k\t${n[k]}개\t첫 후보 ${pc(one[k])}\t세 후보 안 ${pc(three[k])}');
  }
  if (conf.isNotEmpty) {
    for (final t in const [0.5, 0.7, 0.8, 0.9, 0.95]) {
      final hi = conf.where((c) => c.$1 >= t);
      stdout.writeln('확신 ≥ $t: ${hi.length}/${conf.length}, 그중 맞음 ${hi.isEmpty ? '-' : (hi.where((c) => c.$2).length * 100 / hi.length).toStringAsFixed(1)}%');
    }
  }
  times.sort();
  if (times.isNotEmpty) {
    stdout.writeln('시간: 가운데 ${times[times.length ~/ 2] / 1000} ms, 95% ${times[(times.length * 0.95).floor()] / 1000} ms, 가장 김 ${times.last / 1000} ms');
  }
  for (final m in misses.take(wrong)) {
    stdout.writeln(m);
  }
}
