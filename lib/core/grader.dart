// Grading of keypad / handwriting answers.
import 'dart:math' as math;

import 'complex_expr.dart';
import 'expr.dart';
import 'problem.dart';

class GradeResult {
  final bool correct;

  /// The answer as understood by the grader (normalized form), or the raw
  /// trimmed input when it could not be understood.
  final String given;

  /// The expected answer (choice number or value, without unit).
  final String expected;

  /// Optional explanation, e.g. why the input could not be read.
  final String? note;

  const GradeResult({
    required this.correct,
    required this.given,
    required this.expected,
    this.note,
  });

  @override
  String toString() =>
      'GradeResult(correct: $correct, given: $given, expected: $expected'
      '${note == null ? '' : ', note: $note'})';
}

class _Operand {
  final String text;
  final int end;
  const _Operand(this.text, this.end);
}

enum _K { number, ident, lparen, rparen, other }

class _Piece {
  final _K kind;
  final String text;
  const _Piece(this.kind, this.text);
}

const Set<String> _functionNames = <String>{
  'sqrt', 'abs', 'sin', 'cos', 'tan', 'log', 'ln', 'exp', //
  'min', 'max', 'round', 'floor', 'ceil', //
  'sinh', 'cosh', 'tanh', 'arcsin', 'arccos', 'arctan',
};

const String _fn = 'arcsin|arccos|arctan|sinh|cosh|tanh|sin|cos|tan|log|ln';

/// 각이 드는 함수: 채점할 때는 라디안으로 계산한다 (대학 교재의 답. expr.dart 의 sin 은 도 단위라 쓰지 않는다).
final RegExp _angle = RegExp(r'(?:sin|cos|tan|sinh|cosh|tanh)\(');

/// 괄호 없이 쓴 함수: ln2, ln√3, sinπ → ln(2), ln(√3), sin(π)
final RegExp _bareCall = RegExp('($_fn)(√?(?:\\d+(?:\\.\\d+)?|π)°?|√\\([^()]*\\))');

/// 각이 드는 함수 안의 도: sin(30°) → sin((30*pi/180))
final RegExp _degree = RegExp(r'(\d+(?:\.\d+)?)°');

/// 함수 앞에 붙여 쓴 상수: iln(2), πicos(1), esin(1)
final RegExp _constCall = RegExp('^((?:pi|i|e)+)($_fn|sqrt|exp)\$');

/// 미정계수의 아래첨자: c_1 = c₁ = c1
final RegExp _subscript = RegExp(r'(?<=[A-Za-z])_(?=\d)');

/// 붙여 쓴 상수 곱: "pii", "ipi", "ie" (π·i·e 만으로 이루어진 낱말).
final RegExp _constWord = RegExp(r'^(?:pi|i|e){2,}$');

final RegExp _letterRoot = RegExp(r'(\p{L})√', unicode: true);

const String _circled = '①②③④⑤⑥⑦⑧⑨';
const String _circledNeg = '❶❷❸❹❺❻❼❽❾';

bool _isDigitCh(String c) {
  final u = c.codeUnitAt(0);
  return u >= 48 && u <= 57;
}

bool _isLetterCh(String c) {
  final u = c.codeUnitAt(0);
  return (u >= 97 && u <= 122) || (u >= 65 && u <= 90) || u == 95;
}

bool _isSpaceRune(int r) =>
    r == 0x20 ||
    r == 0x09 ||
    r == 0x0A ||
    r == 0x0D ||
    r == 0xA0 ||
    r == 0x3000 ||
    (r >= 0x2000 && r <= 0x200B) ||
    r == 0x202F ||
    r == 0x205F ||
    r == 0xFEFF;

class Grader {
  Grader._();

  /// Grades [input] against problem [p].
  static GradeResult grade(Problem p, String input) {
    if (p.type == ProblemType.choice) return _gradeChoice(p, input);
    return _gradeShort(p, input);
  }

  static GradeResult _gradeChoice(Problem p, String input) {
    final expectedIdx = _parseChoice(p.answer);
    final expected = expectedIdx?.toString() ?? p.answer.trim();
    final raw = input.trim();
    if (raw.isEmpty) {
      return GradeResult(
          correct: false, given: '', expected: expected, note: '답을 입력하지 않았습니다');
    }
    final givenIdx = _parseChoice(raw);
    if (givenIdx == null) {
      return GradeResult(
        correct: false,
        given: raw,
        expected: expected,
        note: '선택지 번호(1~5)로 답하세요',
      );
    }
    final correct = expectedIdx != null
        ? givenIdx == expectedIdx
        : givenIdx.toString() == expected;
    return GradeResult(
        correct: correct, given: givenIdx.toString(), expected: expected);
  }

  static GradeResult _gradeShort(Problem p, String input) {
    final expectedRaw = _stripUnit(p.answer.trim(), p.answerUnit);
    final givenRaw = _stripUnit(input.trim(), p.answerUnit);
    final givenNorm = normalize(givenRaw);
    if (givenNorm == null) {
      return GradeResult(
        correct: false,
        given: '',
        expected: p.answer.trim(),
        note: '답을 입력하지 않았습니다',
      );
    }

    // 정답이 숫자·복소수(또는 그 식)이거나 ±·쉼표로 이은 여러 값이면 값으로 비교한다.
    final expItems = _items(expectedRaw);
    final expVals = [for (final x in expItems) _value(x)];
    if (expVals.isNotEmpty && expVals.every((v) => v != null)) {
      final givenItems = _items(givenRaw);
      final givenVals = [for (final x in givenItems) _value(x)];
      if (_wasText(expectedRaw) && _sameText(expectedRaw, givenRaw, split: false)) {
        return GradeResult(correct: true, given: givenNorm, expected: p.answer.trim());
      }
      if (givenVals.isEmpty || givenVals.any((v) => v == null)) {
        return GradeResult(
          correct: false,
          given: givenNorm,
          expected: p.answer.trim(),
          note: '숫자·복소수(또는 식)로 인식할 수 없습니다',
        );
      }
      final e = [for (final v in expVals) v!];
      final g = [for (final v in givenVals) v!];
      double tolFor(Cx x) => math.max(p.tolerance, 1e-9 * math.max(1.0, x.abs));
      bool same(Cx a, Cx b) => a.near(b, tolFor(a));
      bool correct;
      if (e.length == 1 && g.length == 1) {
        correct = same(g.first, e.first);
      } else {
        // 순서 상관없이 같은 값들인지 (중복은 하나로 본다)
        List<Cx> uniq(List<Cx> xs) {
          final out = <Cx>[];
          for (final x in xs) {
            if (!out.any((y) => same(x, y))) out.add(x);
          }
          return out;
        }

        final ue = uniq(e);
        final ug = uniq(g);
        correct = ue.length == ug.length && ue.every((x) => ug.any((y) => same(x, y)));
      }
      return GradeResult(correct: correct, given: givenNorm, expected: p.answer.trim());
    }

    // 그 밖의 답(구간 ( -∞, 3 ] · 집합 · 식 등)은 글자로 비교한다.
    final correct = _sameText(expectedRaw, givenRaw) || _sameText(expectedRaw, givenRaw, split: false);
    return GradeResult(correct: correct, given: givenNorm, expected: p.answer.trim());
  }

  static bool _sameText(String a, String b, {bool split = true}) =>
      _symbolic(a, split: split).toLowerCase() == _symbolic(b, split: split).toLowerCase();

  /// 붙여 쓴 π·i·e 때문에 값으로 못 읽고 글자로 비교하던 정답인가 (e^(πi) = e^πi 처럼 글자로 맞던 답을 그대로 맞게).
  static bool _wasText(String expectedRaw) => _items(expectedRaw).any((x) => _value(x, split: false) == null);

  static final RegExp _thousands = RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$');

  /// 답을 값 하나씩으로 쪼갠다: "±2" → ["2","-2"], "1, 3" → ["1","3"], "1,200" → ["1,200"], "1±√2" → ["1+√2","1-√2"].
  static List<String> _items(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return const [];
    final parts = <String>[];
    if (_thousands.hasMatch(t.replaceAll(RegExp(r'\s+'), ''))) {
      parts.add(t);
    } else {
      var depth = 0;
      var start = 0;
      for (var k = 0; k < t.length; k++) {
        final c = t[k];
        if (c == '(' || c == '（') depth++;
        if ((c == ')' || c == '）') && depth > 0) depth--;
        if ((c == ',' || c == '，') && depth == 0) {
          parts.add(t.substring(start, k));
          start = k + 1;
        }
      }
      parts.add(t.substring(start));
    }
    final out = <String>[];
    for (final x in parts) {
      final y = x.trim();
      if (y.isNotEmpty) out.addAll(_expandPm(y));
    }
    return out;
  }

  static List<String> _expandPm(String s) {
    final k = s.indexOf('±');
    if (k < 0) return [s];
    final rest = s.substring(k + 1);
    final head = s.substring(0, k);
    final plus = head.trim().isEmpty ? rest : '$head+$rest';
    final minus = head.trim().isEmpty ? '-($rest)' : '$head-($rest)';
    return [..._expandPm(plus), ..._expandPm(minus)];
  }

  /// 값 하나를 복소수로 읽는다 (실수는 허수부 0). 못 읽으면 null.
  static Cx? _value(String raw, {bool split = true}) {
    var n = normalize(raw, split: split);
    if (n == null) return null;
    if (_angle.hasMatch(n)) n = n.replaceAllMapped(_degree, (m) => '(${m[1]}*pi/180)');
    final r = _angle.hasMatch(n) ? null : _evalNumber(n);
    if (r != null) return Cx(r, 0);
    // I, ⅈ 와 전기과목의 j 도 허수 단위로 받는다
    return evalComplex(n.replaceAllMapped(RegExp(r'\b[Ij]\b'), (_) => 'i')) ?? switch (_evalNumber(n)) {
      final double x => Cx(x, 0),
      null => null,
    };
  }

  static final RegExp _symbolicHint = RegExp(r'[\[\]{}∞∪∩≤≥≦≧<>∈∉⊂]');

  /// 구간·집합처럼 괄호 모양이 뜻을 가르는 답: 공백만 지우고 괄호·쉼표는 그대로 둔다.
  /// 그런 기호가 없으면 예전처럼 [normalize] 로 비교한다 (2x = 2*x).
  static String _symbolic(String input, {bool split = true}) {
    final raw = plainBraces(input);
    if (!_symbolicHint.hasMatch(raw)) return _plainParens(normalize(raw, split: split) ?? raw.trim());
    final b = StringBuffer();
    for (final r in raw.runes) {
      if (_isSpaceRune(r)) continue;
      final ch = String.fromCharCode(r);
      switch (ch) {
        case '−':
        case '–':
        case '—':
        case '－':
          b.write('-');
        case '（':
          b.write('(');
        case '）':
          b.write(')');
        case '，':
          b.write(',');
        case '≦':
          b.write('≤');
        case '≧':
          b.write('≥');
        default:
          b.write(ch);
      }
    }
    return b.toString();
  }

  /// TeX 처럼 적은 지수·루트의 중괄호를 괄호로: e^{-t} → e^(-t), √{3} → √(3). 집합 { } 은 그대로 둔다.
  static String plainBraces(String s) {
    final open = RegExp(r'[\^√]\s*\{');
    var out = s;
    for (var from = 0;;) {
      final hits = open.allMatches(out, from);
      if (hits.isEmpty) return out;
      final at = hits.first.end - 1;
      var depth = 0, end = -1;
      for (var i = at; i < out.length; i++) {
        if (out[i] == '{') depth++;
        if (out[i] == '}' && --depth == 0) {
          end = i;
          break;
        }
      }
      if (end < 0) return out; // 짝이 없으면 손대지 않는다
      out = '${out.substring(0, at)}(${out.substring(at + 1, end)})${out.substring(end + 1)}';
      from = at + 1;
    }
  }

  /// 글자로 비교하는 식에서 뜻이 같은 괄호만 한 모양으로: x^(2) = x^2, e^-t = e^(-t), (e^(-x))/2 = e^(-x)/2.
  /// 항의 순서나 전개·인수분해는 건드리지 않는다.
  static String _plainParens(String s) {
    const atom = r'(?:\d+(?:\.\d+)?|[A-Za-z]\w*)';
    final minusExp = RegExp('\\^-($atom)(?![\\w.(^])');
    final single = RegExp('(^|[-+*/^(,])\\(($atom)\\)');
    // 나눗셈의 위: 더하기·빼기가 없는 곱·거듭제곱 묶음 (안쪽 괄호는 한 겹까지)
    final top = RegExp(r'(^|[-+(,])\(((?:[\w.*^]|(?<=[\^])\([^()]*\))+)\)(?=/)');
    var out = s.replaceAllMapped(minusExp, (m) => '^(-${m[1]})');
    for (var prev = ''; prev != out;) {
      prev = out;
      out = out.replaceAllMapped(single, (m) {
        // (ie)^2 는 ie^2 이 아니다
        final power = m.end < m.input.length && m.input[m.end] == '^';
        return power && _constWord.hasMatch(m[2]!) ? m[0]! : '${m[1]}${m[2]}';
      }).replaceAllMapped(top, (m) => '${m[1]}${m[2]}');
    }
    return out;
  }

  /// Parses a choice answer: "3", "③", "3번", " 3 ", "(3)", "3)".
  /// Letters are not accepted. Returns null when not a single digit 1-9.
  static int? parseChoice(String input) => _parseChoice(input);

  static int? _parseChoice(String input) {
    final buf = StringBuffer();
    for (final r in input.trim().runes) {
      final ch = String.fromCharCode(r);
      final ci = _circled.indexOf(ch);
      if (ci >= 0) {
        buf.write(ci + 1);
        continue;
      }
      final cn = _circledNeg.indexOf(ch);
      if (cn >= 0) {
        buf.write(cn + 1);
        continue;
      }
      if (r >= 0xFF10 && r <= 0xFF19) {
        buf.write(r - 0xFF10);
        continue;
      }
      if (_isSpaceRune(r) ||
          ch == '(' ||
          ch == ')' ||
          ch == '（' ||
          ch == '）' ||
          ch == '번' ||
          ch == '.') {
        continue;
      }
      buf.write(ch);
    }
    final t = buf.toString();
    if (t.length == 1 && _isDigitCh(t) && t != '0') return int.parse(t);
    return null;
  }

  /// Removes a trailing unit equal to [unit] (whitespace/case-insensitive,
  /// "^2" and "²" treated alike).
  static String _stripUnit(String s, String? unit) {
    if (unit == null) return s;
    final u0 = unit.replaceAll(RegExp(r'\s+'), '');
    if (u0.isEmpty) return s;
    final compact = s.replaceAll(RegExp(r'\s+'), '');
    final variants = <String>{
      u0,
      u0.replaceAll('²', '^2').replaceAll('³', '^3'),
      u0.replaceAll('^2', '²').replaceAll('^3', '³'),
      u0.replaceAll('·', '*').replaceAll('⋅', '*'),
    };
    final lower = compact.toLowerCase();
    for (final u in variants) {
      if (u.isEmpty) continue;
      if (lower.length > u.length && lower.endsWith(u.toLowerCase())) {
        return compact.substring(0, compact.length - u.length);
      }
    }
    return s;
  }

  /// Normalizes handwriting/keypad input to a parseable form; returns null
  /// if empty.
  ///
  /// [split]: 붙여 쓴 π·i·e 를 곱으로 푼다 ("4πi" → "4*pi*i"). false 면 예전처럼 한 낱말로 둔다.
  static String? normalize(String input, {bool split = true}) {
    final mapped = StringBuffer();
    for (final r in input.runes) {
      if (_isSpaceRune(r)) continue;
      final ch = String.fromCharCode(r);
      if (r >= 0xFF10 && r <= 0xFF19) {
        mapped.write(r - 0xFF10);
        continue;
      }
      switch (ch) {
        case '−':
        case '–':
        case '—':
        case '‐':
        case '‑':
        case '﹣':
        case '－':
          mapped.write('-');
        case '＋':
          mapped.write('+');
        case '×':
        case '✕':
        case '✖':
        case '·':
        case '⋅':
        case '∙':
        case '＊':
          mapped.write('*');
        case '÷':
        case '∕':
        case '／':
          mapped.write('/');
        case '．':
          mapped.write('.');
        case '，':
          mapped.write(',');
        case '（':
        case '[':
        case '{':
          mapped.write('(');
        case '）':
        case ']':
        case '}':
          mapped.write(')');
        case '²':
          mapped.write('^2');
        case '³':
          mapped.write('^3');
        case '₀' || '₁' || '₂' || '₃' || '₄' || '₅' || '₆' || '₇' || '₈' || '₉':
          mapped.write(r - 0x2080);
        case 'π':
        case 'Π':
          mapped.write(split ? 'π' : 'pi'); // 옆 글자와 한 낱말로 붙지 않게 기호로 두었다가 아래에서 pi 로
        case 'ⅈ':
          mapped.write('i');
        default:
          mapped.write(ch);
      }
    }
    var s = mapped.toString();
    if (s.isEmpty) return null;

    // Drop commas used as thousand separators (only outside parentheses so
    // that function arguments like max(1,2) survive).
    final noCommas = StringBuffer();
    var depth = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (c == '(') depth++;
      if (c == ')' && depth > 0) depth--;
      if (c == ',' && depth == 0) continue;
      noCommas.write(c);
    }
    s = noCommas.toString();
    if (s.isEmpty) return null;

    if (split) {
      s = s.replaceAll(_subscript, '');
      s = s.replaceAllMapped(_bareCall, (m) => '${m[1]}(${m[2]})');
    }
    if (s.contains('√')) {
      if (split) s = s.replaceAllMapped(_letterRoot, (m) => '${m[1]}*√'); // "i√π" 가 isqrt(…) 라는 한 낱말이 되지 않게
      s = _expandSqrt(s);
    }
    s = _insertImplicitMul(s, split);
    return s.isEmpty ? null : s;
  }

  /// Parses a number or simple expression ("-3/2", "2√3", "1,200").
  static double? parseNumber(String s) {
    final n = normalize(s);
    if (n == null) return null;
    return _evalNumber(n);
  }

  static double? _evalNumber(String normalized) {
    try {
      final v = Expr.eval(normalized);
      return v.isFinite ? v : null;
    } on ExprError {
      return null;
    } on FormatException {
      return null;
    }
  }

  // "√3" -> "sqrt(3)", "√(12)" -> "sqrt(12)", "√√16" -> "sqrt(sqrt(16))"
  static String _expandSqrt(String s) {
    final out = StringBuffer();
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == '√') {
        final op = _sqrtOperand(s, i + 1);
        if (op == null) {
          out.write(c);
          i++;
        } else {
          out.write(op.text);
          i = op.end;
        }
      } else {
        out.write(c);
        i++;
      }
    }
    return out.toString();
  }

  /// Parses the operand of a √ starting at [j]; returns "sqrt(...)" text.
  static _Operand? _sqrtOperand(String s, int j) {
    if (j >= s.length) return null;
    final c = s[j];
    if (c == '(') {
      final close = _matchParen(s, j);
      final inner = s.substring(j + 1, close < 0 ? s.length : close);
      final end = close < 0 ? s.length : close + 1;
      return _Operand('sqrt(${_expandSqrt(inner)})', end);
    }
    if (c == 'π') return _Operand('sqrt(π)', j + 1);
    if (_isDigitCh(c) || c == '.') {
      var k = j;
      while (k < s.length && (_isDigitCh(s[k]) || s[k] == '.')) {
        k++;
      }
      return _Operand('sqrt(${s.substring(j, k)})', k);
    }
    if (_isLetterCh(c)) {
      var k = j;
      while (k < s.length && (_isLetterCh(s[k]) || _isDigitCh(s[k]))) {
        k++;
      }
      var text = s.substring(j, k);
      if (k < s.length && s[k] == '(') {
        final close = _matchParen(s, k);
        final end = close < 0 ? s.length : close + 1;
        text = '$text(${_expandSqrt(s.substring(k + 1, close < 0 ? s.length : close))})';
        k = end;
      }
      return _Operand('sqrt($text)', k);
    }
    if (c == '√') {
      final inner = _sqrtOperand(s, j + 1);
      if (inner == null) return null;
      return _Operand('sqrt(${inner.text})', inner.end);
    }
    return null;
  }

  /// Index of the ')' matching the '(' at [open], or -1.
  static int _matchParen(String s, int open) {
    var depth = 0;
    for (var k = open; k < s.length; k++) {
      if (s[k] == '(') depth++;
      if (s[k] == ')') {
        depth--;
        if (depth == 0) return k;
      }
    }
    return -1;
  }

  /// Inserts '*' for implicit multiplication: "2pi" -> "2*pi",
  /// "2sqrt(3)" -> "2*sqrt(3)", "3(4)" -> "3*(4)", ")(" -> ")*(".
  static String _insertImplicitMul(String s, bool split) {
    final pieces = <_Piece>[];
    var i = 0;
    final n = s.length;
    while (i < n) {
      final c = s[i];
      if (_isDigitCh(c) || (c == '.' && i + 1 < n && _isDigitCh(s[i + 1]))) {
        final start = i;
        while (i < n && _isDigitCh(s[i])) {
          i++;
        }
        if (i < n && s[i] == '.') {
          i++;
          while (i < n && _isDigitCh(s[i])) {
            i++;
          }
        }
        if (i < n && (s[i] == 'e' || s[i] == 'E')) {
          var j = i + 1;
          if (j < n && (s[j] == '+' || s[j] == '-')) j++;
          if (j < n && _isDigitCh(s[j])) {
            i = j;
            while (i < n && _isDigitCh(s[i])) {
              i++;
            }
          }
        }
        pieces.add(_Piece(_K.number, s.substring(start, i)));
      } else if (c == 'π') {
        pieces.add(const _Piece(_K.ident, 'pi'));
        i++;
      } else if (_isLetterCh(c)) {
        final start = i;
        while (i < n && (_isLetterCh(s[i]) || _isDigitCh(s[i]))) {
          i++;
        }
        final word = s.substring(start, i);
        // "pie" 는 낱말로 본다 (π·e 로 읽히려면 πe 나 pi*e 로)
        if (split && word != 'pie' && _constWord.hasMatch(word)) {
          for (final m in RegExp('pi|i|e').allMatches(word)) {
            pieces.add(_Piece(_K.ident, m[0]!));
          }
          continue;
        }
        final call = split && i < n && s[i] == '(' && !_functionNames.contains(word.toLowerCase()) ? _constCall.firstMatch(word) : null;
        if (call != null) {
          for (final m in RegExp('pi|i|e').allMatches(call[1]!)) {
            pieces.add(_Piece(_K.ident, m[0]!));
          }
          pieces.add(_Piece(_K.ident, call[2]!));
          continue;
        }
        final lower = word.toLowerCase();
        final canonical =
            (_functionNames.contains(lower) || lower == 'pi') ? lower : word;
        pieces.add(_Piece(_K.ident, canonical));
      } else if (c == '(') {
        pieces.add(const _Piece(_K.lparen, '('));
        i++;
      } else if (c == ')') {
        pieces.add(const _Piece(_K.rparen, ')'));
        i++;
      } else {
        pieces.add(_Piece(_K.other, c));
        i++;
      }
    }
    final out = StringBuffer();
    for (var k = 0; k < pieces.length; k++) {
      final cur = pieces[k];
      if (k > 0 && _needsMul(pieces[k - 1], cur)) out.write('*');
      out.write(cur.text);
    }
    return out.toString();
  }

  static bool _needsMul(_Piece a, _Piece b) {
    final aIsValue = a.kind == _K.number ||
        a.kind == _K.rparen ||
        (a.kind == _K.ident && !_functionNames.contains(a.text.toLowerCase()));
    if (!aIsValue) return false;
    if (b.kind == _K.ident || b.kind == _K.lparen) return true;
    // "pi2" -> pi*2 ; "(2)3" -> (2)*3 ; number-number is never adjacent
    if (b.kind == _K.number) return a.kind != _K.number;
    return false;
  }
}
