/// 답 글자("(√3)/2", "3π/4", "-2+3i") → 수식 조각 `$…$` ([MathText] 로 그린다).
///
/// 채점기([Grader])가 읽는 순서와 같게 옮긴다: 1/2π 는 (1/2)·π, 3π/2 는 (3π)/2.
/// 한글이 섞였거나 이미 `$` 가 든 답, 모르는 글자가 있는 답은 손대지 않는다.
String answerMath(String answer) {
  final a = answer.trim().replaceAll('sqrt', '√').replaceAll('pi', 'π');
  if (a.isEmpty || a.contains(r'$') || a.contains(r'\')) return answer.trim();
  if (!_known.hasMatch(a)) return answer.trim();
  return '\$${_expr(a.replaceAll(' ', ''))}\$';
}

final RegExp _known = RegExp(r'^[0-9A-Za-z+\-−*·×/^().,√πθ∞±∪≤≥<>=\[\]{}°\s]+$');

const Map<String, String> _symbols = {
  'π': r'\pi ', 'θ': r'\theta ', '∞': r'\infty ', '±': r'\pm ', '∪': r'\cup ', '≤': r'\le ', '≥': r'\ge ',
  '°': r'^{\circ}', '*': r'\cdot ', '·': r'\cdot ', '×': r'\times ', '−': '-', '{': r'\{', '}': r'\}',
};

const _open = '([{', _close = ')]}';

/// 부호·쉼표·등호처럼 항을 끊는 글자로 나눠 항마다 옮긴다.
String _expr(String s) {
  final out = StringBuffer();
  var start = 0, depth = 0;
  void flush(int end) {
    if (end > start) out.write(_term(s.substring(start, end)));
  }

  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (_open.contains(c)) depth++;
    if (_close.contains(c)) depth--;
    final afterPower = i > 0 && s[i - 1] == '^'; // e^-2 의 − 는 항을 끊지 않는다
    if (depth == 0 && '+-−±,=<>≤≥∪'.contains(c) && !afterPower) {
      flush(i);
      out.write(_symbols[c] ?? c);
      start = i + 1;
    }
  }
  flush(s.length);
  return out.toString();
}

/// 곱과 나눗셈만 있는 항: 나눗셈은 앞에 쓴 것 전부를 분자로, 바로 뒤 인수 하나를 분모로.
String _term(String s) {
  var done = '';
  var raw = ''; // 분자가 괄호 하나뿐이면 괄호를 벗긴다
  var i = 0;
  while (i < s.length) {
    if (s[i] == '/' && done.isNotEmpty && i + 1 < s.length) {
      final (den, next) = _factor(s, i + 1);
      if (next == i + 1) break;
      done = '\\frac{${raw.isNotEmpty ? raw : done}}{${_bare(s.substring(i + 1, next)) ?? den}}';
      raw = '';
      i = next;
      continue;
    }
    final (t, next) = _factor(s, i);
    raw = done.isEmpty ? (_bare(s.substring(i, next)) ?? '') : '';
    done += t;
    i = next;
  }
  return i < s.length ? '$done${s.substring(i)}' : done;
}

/// "(…)" 하나로 된 조각이면 괄호를 벗긴 속.
String? _bare(String s) =>
    s.length > 2 && s[0] == '(' && _match(s, 0) == s.length - 1 ? _expr(s.substring(1, s.length - 1)) : null;

/// 함수 이름은 곧은 글자로 (ln, sin …).
final RegExp _fnName = RegExp(r'(arcsin|arccos|arctan|sinh|cosh|tanh|sin|cos|tan|log|ln|exp)(?![a-z])');

/// [i] 에서 시작하는 인수 하나 (수 · 글자 · 괄호 묶음 · 루트, 뒤에 붙은 지수까지)와 그다음 자리.
(String, int) _factor(String s, int i) {
  var j = i;
  String t;
  final c = s[i];
  if (c == '√') {
    if (i + 1 >= s.length) return (r'\sqrt{\ }', i + 1);
    final (inner, next) = _factor(s, i + 1);
    return ('\\sqrt{${_bare(s.substring(i + 1, next)) ?? inner}}', next);
  } else if (_fnName.matchAsPrefix(s, i) case final m?) {
    t = '\\${m[1]} ';
    j = m.end;
  } else if (RegExp(r'[0-9.]').hasMatch(c)) {
    while (j < s.length && RegExp(r'[0-9.]').hasMatch(s[j])) {
      j++;
    }
    t = s.substring(i, j);
  } else if (_open.contains(c)) {
    final e = _match(s, i);
    if (e < 0) {
      t = _symbols[c] ?? c;
      j = i + 1;
    } else {
      final l = _symbols[c] ?? c, r = _symbols[s[e]] ?? s[e];
      t = '$l${_expr(s.substring(i + 1, e))}$r';
      j = e + 1;
    }
  } else {
    t = _symbols[c] ?? c;
    j = i + 1;
  }
  if (j < s.length && s[j] == '^' && j + 1 < s.length) {
    var k = j + 1;
    var sign = '';
    if (s[k] == '-' || s[k] == '−') {
      sign = '-';
      k++;
    }
    if (k < s.length) {
      final (p, next) = _factor(s, k);
      return ('$t^{$sign${_bare(s.substring(k, next)) ?? p}}', next);
    }
  }
  return (t, j);
}

/// 짝이 되는 닫는 괄호 자리 (구간 "[1,3)" 처럼 모양이 달라도 짝으로 본다), 없으면 -1.
int _match(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    if (_open.contains(s[i])) depth++;
    if (_close.contains(s[i]) && --depth == 0) return i;
  }
  return -1;
}
