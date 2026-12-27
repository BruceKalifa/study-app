import 'dart:math' as math;
import 'dart:ui';

import 'ink_model.dart';

/// 수식 한 줄을 읽어 값을 내는 아주 작은 계산기.
///
/// 쓸 수 있는 것: `+ - * / ^ ( )`, 암묵적 곱(`2x`, `3(x+1)`, `2sin x`),
/// `sin cos tan asin acos atan sinh cosh tanh sqrt abs ln log exp floor ceil round`,
/// 상수 `pi(π) e`, 변수 `x`. `log` 는 상용로그(밑 10), `ln` 은 자연로그.
class Expr {
  Expr._(this._root);
  final _Node _root;

  /// 수식 글귀 → [Expr]. 읽지 못하면 [FormatException].
  factory Expr.parse(String src) => Expr._(_Parser(src).parse());

  /// 읽지 못하면 null.
  static Expr? tryParse(String src) {
    try {
      return Expr.parse(src);
    } catch (_) {
      return null;
    }
  }

  double call(double x) => _root.eval(x);
}

/// `y = …`, `f(x) = …` 같은 머리말을 떼고 수식만 남긴다.
String stripFunctionPrefix(String src) {
  var s = src.trim();
  final m = RegExp(r'^\s*(y|f\s*\(\s*x\s*\)|g\s*\(\s*x\s*\)|h\s*\(\s*x\s*\))\s*=\s*', caseSensitive: false).firstMatch(s);
  if (m != null) s = s.substring(m.end);
  return s.trim();
}

// ───────────────────────── 파서 ─────────────────────────

abstract class _Node {
  double eval(double x);
}

class _Num implements _Node {
  _Num(this.v);
  final double v;
  @override
  double eval(double x) => v;
}

class _Var implements _Node {
  @override
  double eval(double x) => x;
}

class _Bin implements _Node {
  _Bin(this.op, this.a, this.b);
  final String op;
  final _Node a, b;
  @override
  double eval(double x) {
    final l = a.eval(x), r = b.eval(x);
    return switch (op) {
      '+' => l + r,
      '-' => l - r,
      '*' => l * r,
      '/' => l / r,
      '^' => math.pow(l, r).toDouble(),
      _ => double.nan,
    };
  }
}

class _Neg implements _Node {
  _Neg(this.a);
  final _Node a;
  @override
  double eval(double x) => -a.eval(x);
}

class _Fn implements _Node {
  _Fn(this.name, this.a);
  final String name;
  final _Node a;
  @override
  double eval(double x) {
    final v = a.eval(x);
    return switch (name) {
      'sin' => math.sin(v),
      'cos' => math.cos(v),
      'tan' => math.tan(v),
      'asin' => math.asin(v),
      'acos' => math.acos(v),
      'atan' => math.atan(v),
      'sinh' => (math.exp(v) - math.exp(-v)) / 2,
      'cosh' => (math.exp(v) + math.exp(-v)) / 2,
      'tanh' => v.abs() > 20 ? v.sign : (math.exp(2 * v) - 1) / (math.exp(2 * v) + 1),
      'sqrt' => math.sqrt(v),
      'abs' => v.abs(),
      'ln' => math.log(v),
      'log' => math.log(v) / math.ln10,
      'exp' => math.exp(v),
      'floor' => v.floorToDouble(),
      'ceil' => v.ceilToDouble(),
      'round' => v.roundToDouble(),
      _ => double.nan,
    };
  }
}

const _functions = {
  'sin', 'cos', 'tan', 'asin', 'acos', 'atan', 'sinh', 'cosh', 'tanh',
  'sqrt', 'abs', 'ln', 'log', 'exp', 'floor', 'ceil', 'round',
};

class _Parser {
  _Parser(String src) : _s = _clean(src);
  final String _s;
  int _i = 0;
  int _bars = 0; // 열려 있는 절댓값 기호 |

  static String _clean(String src) => src
      .replaceAll('−', '-') // 유니코드 빼기
      .replaceAll('×', '*')
      .replaceAll('·', '*')
      .replaceAll('÷', '/')
      .replaceAll('π', 'pi')
      .replaceAll('√', 'sqrt')
      .replaceAll('²', '^2')
      .replaceAll('³', '^3')
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();

  _Node parse() {
    if (_s.isEmpty) throw const FormatException('수식을 입력하세요');
    final n = _expr();
    if (_i < _s.length) throw FormatException('수식을 읽지 못했어요 (${_s.substring(_i)})');
    return n;
  }

  bool _eat(String c) {
    if (_i < _s.length && _s[_i] == c) {
      _i++;
      return true;
    }
    return false;
  }

  _Node _expr() {
    var n = _term();
    while (true) {
      if (_eat('+')) {
        n = _Bin('+', n, _term());
      } else if (_eat('-')) {
        n = _Bin('-', n, _term());
      } else {
        return n;
      }
    }
  }

  _Node _term() {
    var n = _power();
    while (true) {
      if (_eat('*')) {
        n = _Bin('*', n, _power());
      } else if (_eat('/')) {
        n = _Bin('/', n, _power());
      } else if (_i < _s.length && (_s[_i] == '(' || (_s[_i] == '|' && _bars == 0) || _isLetter(_s[_i]) || _isDigit(_s[_i]))) {
        // 암묵적 곱: 2x, 3(x+1), x sin x — 다만 숫자 바로 뒤 숫자는 아님
        n = _Bin('*', n, _power());
      } else {
        return n;
      }
    }
  }

  _Node _power() {
    final base = _unary();
    if (_eat('^')) return _Bin('^', base, _power()); // 오른쪽 결합
    return base;
  }

  // -x^2 는 -(x^2) 로 본다 (수학 관례)
  _Node _unary() {
    if (_eat('-')) return _Neg(_power());
    if (_eat('+')) return _power();
    return _atom();
  }

  _Node _atom() {
    if (_i >= _s.length) throw const FormatException('수식이 끝나지 않았어요');
    if (_eat('(')) {
      final n = _expr();
      if (!_eat(')')) throw const FormatException('괄호를 닫아 주세요');
      return n;
    }
    if (_eat('|')) {
      _bars++;
      final n = _expr();
      if (!_eat('|')) throw const FormatException('절댓값 기호 | 를 닫아 주세요');
      _bars--;
      return _Fn('abs', n);
    }
    if (_isDigit(_s[_i]) || _s[_i] == '.') {
      final start = _i;
      while (_i < _s.length && (_isDigit(_s[_i]) || _s[_i] == '.')) {
        _i++;
      }
      final v = double.tryParse(_s.substring(start, _i));
      if (v == null) throw FormatException('숫자를 읽지 못했어요 (${_s.substring(start, _i)})');
      return _Num(v);
    }
    if (_isLetter(_s[_i])) {
      final start = _i;
      while (_i < _s.length && _isLetter(_s[_i])) {
        _i++;
      }
      final run = _s.substring(start, _i).toLowerCase();
      // 공백이 없어도 읽히게 앞에서부터 가장 긴 이름을 떼어 낸다 (lne → ln·e, 2sinx → sin·x)
      for (var len = run.length; len >= 1; len--) {
        final name = run.substring(0, len);
        if (_functions.contains(name)) {
          _i = start + len;
          return _call(name);
        }
        if (name == 'pi') {
          _i = start + len;
          return _Num(math.pi);
        }
        if (len == 1 && (name == 'x' || name == 'e')) {
          _i = start + 1;
          return name == 'x' ? _Var() : _Num(math.e);
        }
      }
      throw FormatException('모르는 글자예요 (${run[0]})');
    }
    throw FormatException('수식을 읽지 못했어요 (${_s.substring(_i)})');
  }

  /// 함수 이름 뒤의 값. 괄호가 있으면 괄호까지만(sin(x)^2 = (sin x)²), 없으면 숫자가 곱해진
  /// 문자까지 함께(sin 2x = sin(2x), ln 2pi x) 읽는다. sin^2 x 는 (sin x)².
  _Node _call(String name) {
    if (_eat('^')) {
      final inverse = _s.startsWith('-1', _i) && _functions.contains('a$name'); // sin^-1 x = asin x
      final n = _unary();
      return inverse ? _call('a$name') : _Bin('^', _call(name), n);
    }
    if (_i < _s.length && (_s[_i] == '(' || _s[_i] == '|')) return _Fn(name, _atom());
    final from = _i;
    var arg = _power();
    if (name == 'sqrt') return _Fn(name, arg); // √2x 는 √2 · x 로 둔다
    var constant = !_s.substring(from, _i).contains('x');
    while (constant && _i < _s.length && _isLetter(_s[_i])) {
      final c = _s[_i].toLowerCase();
      final pi = _s.startsWith('pi', _i);
      if (c != 'x' && !pi && !(c == 'e' && !_s.startsWith('exp', _i))) break;
      final at = _i;
      arg = _Bin('*', arg, _power());
      constant = !_s.substring(at, _i).contains('x');
    }
    return _Fn(name, arg);
  }

  static bool _isDigit(String c) => c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;
  static bool _isLetter(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A);
  }
}

// ───────────────────────── 그리기 ─────────────────────────

/// 수학 좌표 ↔ 화면 좌표. [origin] 은 화면에서 원점이 놓이는 자리, [scale] 은 1 칸의 픽셀 수.
class PlotFrame {
  const PlotFrame({required this.origin, required this.scaleX, required this.scaleY});
  final Offset origin;
  final double scaleX, scaleY;

  Offset toScreen(double x, double y) => Offset(origin.dx + x * scaleX, origin.dy - y * scaleY);
  double xAt(double sx) => (sx - origin.dx) / scaleX;
}

/// 함수 그래프를 획으로 만든다. 정의되지 않는 곳·점근선·뛰는 곳에서 끊어 여러 획이 된다.
///
/// 굽은 곳·뾰족한 점·가파른 곳은 [samples] 보다 더 잘게 나누고, 정의역의 끝과 끊기는 자리는
/// 이분법으로 찾는다. [clip] 위아래로 나가는 자리에서는 테두리에서 꼭 맞게 자른다.
List<InkStroke> plotFunction(
  Expr f, {
  required PlotFrame frame,
  required Rect clip,
  required int color,
  required double width,
  int samples = 600,
  int startedAt = 0,
}) {
  // 이하 모두 화면 좌표. 값이 없거나 끝없이 크면 NaN.
  double at(double sx) {
    try {
      final y = f(frame.xAt(sx));
      if (!y.isFinite) return double.nan;
      final sy = frame.origin.dy - y * frame.scaleY;
      return sy.isFinite ? sy : double.nan;
    } catch (_) {
      return double.nan;
    }
  }

  final runs = <List<Offset>>[];
  var run = <Offset>[];
  void cut() {
    if (run.length >= 2) runs.add(run);
    run = <Offset>[];
  }

  void go(Offset p) {
    if (run.isEmpty || (p - run.last).distance > 0.02) run.add(p);
  }

  /// 이어진 조각 a → b 를 테두리 안쪽만 남겨 잇는다.
  void line(Offset a, Offset b) {
    final top = clip.top, bottom = clip.bottom;
    if ((a.dy < top && b.dy < top) || (a.dy > bottom && b.dy > bottom)) return cut();
    Offset edge(double y) => Offset(a.dx + (b.dx - a.dx) * (y - a.dy) / (b.dy - a.dy), y);
    final inA = a.dy >= top && a.dy <= bottom, inB = b.dy >= top && b.dy <= bottom;
    if (!inA) cut();
    go(inA ? a : edge(a.dy < top ? top : bottom));
    go(inB ? b : edge(b.dy < top ? top : bottom));
    if (!inB) cut();
  }

  bool sameSideOut(double y0, double y1) =>
      (y0 < clip.top && y1 < clip.top) || (y0 > clip.bottom && y1 > clip.bottom);

  void span(double x0, double y0, double x1, double y1, int depth) {
    if (y0.isNaN && y1.isNaN) return cut();
    if (y0.isNaN || y1.isNaN) {
      // 정의역의 끝을 찾는다
      var good = y0.isNaN ? x1 : x0, bad = y0.isNaN ? x0 : x1, yGood = y0.isNaN ? y1 : y0;
      final x = good, y = yGood;
      for (var i = 0; i < 40; i++) {
        final m = (good + bad) / 2, ym = at(m);
        if (ym.isNaN) {
          bad = m;
        } else {
          good = m;
          yGood = ym;
        }
      }
      if (y0.isNaN) {
        cut();
        if ((good - x).abs() > 1e-9) span(good, yGood, x, y, depth + 1);
      } else {
        if ((good - x).abs() > 1e-9) span(x, y, good, yGood, depth + 1);
        cut();
      }
      return;
    }
    if (sameSideOut(y0, y1) && depth > 2) return cut();
    final xm = (x0 + x1) / 2, ym = at(xm);
    final jump = (y1 - y0).abs();
    final flat = !ym.isNaN && jump <= 4 && (ym - (y0 + y1) / 2).abs() <= 0.12;
    if (flat && depth > 0) return line(Offset(x0, y0), Offset(x1, y1));
    if (depth >= 34 || xm <= x0 || xm >= x1) {
      // 아무리 좁혀도 벌어져 있으면 뛰는 곳(점근선·계단)이다
      return jump > 1 ? cut() : line(Offset(x0, y0), Offset(x1, y1));
    }
    if (ym.isNaN) {
      // 한 점만 빠진 곳(sin x / x 의 0)은 이어 준다
      const e = 1e-5;
      final l = at(xm - e), r = at(xm + e);
      if (!l.isNaN && !r.isNaN && (l - r).abs() < 0.5) {
        span(x0, y0, xm - e, l, depth + 1);
        line(Offset(xm - e, l), Offset(xm + e, r));
        span(xm + e, r, x1, y1, depth + 1);
        return;
      }
    }
    span(x0, y0, xm, ym, depth + 1);
    span(xm, ym, x1, y1, depth + 1);
  }

  // sin x / x 의 0 처럼 한 점만 빠진 자리가 칸의 경계에 놓이면 바로 옆에서 만나게 한다
  double grid(int i) => clip.left + clip.width * i / samples;
  var x0 = grid(0), y0 = at(x0);
  for (var i = 1; i <= samples; i++) {
    var x1 = grid(i), y1 = at(x1);
    if (y1.isNaN && i < samples && !at(x1 - 1e-5).isNaN && !at(x1 + 1e-5).isNaN) {
      x1 += 1e-5;
      y1 = at(x1);
    }
    span(x0, y0, x1, y1, 0);
    x0 = x1;
    y0 = y1;
  }
  cut();

  return [
    for (var k = 0; k < runs.length; k++)
      InkStroke(
        id: newInkId(),
        tool: InkTool.pen,
        color: color,
        width: width,
        startedAt: startedAt + k,
        points: [for (var i = 0; i < runs[k].length; i++) InkPoint(runs[k][i].dx, runs[k][i].dy, 0.55, i)],
      ),
  ];
}

/// x·y 축과 눈금. 한 칸은 가로 [step], 세로 [stepY] (정하지 않으면 가로와 같다).
List<InkStroke> plotAxes({
  required PlotFrame frame,
  required Rect clip,
  required int color,
  required double width,
  double step = 1,
  double? stepY,
  int startedAt = 0,
}) {
  final out = <InkStroke>[];
  var k = 0;
  InkStroke seg(Offset a, Offset b) => InkStroke(
        id: newInkId(),
        tool: InkTool.pen,
        color: color,
        width: width,
        startedAt: startedAt + k++,
        points: [InkPoint(a.dx, a.dy, 0.55, 0), InkPoint(b.dx, b.dy, 0.55, 1)],
      );
  final o = frame.origin;
  if (o.dy >= clip.top && o.dy <= clip.bottom) out.add(seg(Offset(clip.left, o.dy), Offset(clip.right, o.dy)));
  if (o.dx >= clip.left && o.dx <= clip.right) out.add(seg(Offset(o.dx, clip.bottom), Offset(o.dx, clip.top)));
  const tick = 5.0;
  // 눈금이 다닥다닥 붙어 까맣게 되지 않게 한다
  Iterable<int> marks(double lo, double hi, double gap) sync* {
    if (!(gap >= 4)) return;
    for (var i = (lo / gap - 1e-6).ceil(); i * gap <= hi + 1e-6 * gap; i++) {
      if (i != 0) yield i;
    }
  }

  final gx = step * frame.scaleX, gy = (stepY ?? step) * frame.scaleY;
  if (o.dy >= clip.top && o.dy <= clip.bottom) {
    for (final i in marks(clip.left - o.dx, clip.right - o.dx, gx)) {
      out.add(seg(Offset(o.dx + i * gx, o.dy - tick), Offset(o.dx + i * gx, o.dy + tick)));
    }
  }
  if (o.dx >= clip.left && o.dx <= clip.right) {
    for (final i in marks(clip.top - o.dy, clip.bottom - o.dy, gy)) {
      out.add(seg(Offset(o.dx - tick, o.dy + i * gy), Offset(o.dx + tick, o.dy + i * gy)));
    }
  }
  return out;
}

/// 눈금 간격 — 1·2·5 꼴로, [span] 안에 4~10칸이 들어가게.
double niceStep(double span) {
  final raw = span / 10;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final m in [1, 2, 5]) {
    if (raw <= mag * m * (1 + 1e-9)) return mag * m;
  }
  return mag * 10;
}
