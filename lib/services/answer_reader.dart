// 답칸 필기를 기기 안에서 읽는 작은 모델 (숫자 · 분수 · √ · π · i · e · ln sin cos … · 그리스 문자 · 짧은 식).
//
// 1) 가까운 획끼리 묶어 보고 (1~3획) 묶음마다 "어떤 기호인지 / 기호가 아닌지" 를 작은 신경망으로 매긴다.
// 2) 모든 획을 한 번씩만 쓰는 묶음 조합 가운데 점수가 좋은 것을 고른다.
// 3) 기호들의 자리로 분수 · 루트 안 · 지수를 풀어 채점기가 읽는 글자로 만든다.
//
// 순수 Dart 계산이라 flutter test 와 명령줄에서도 똑같이 돈다. 학습 코드와 자료 출처: tools/answer_model/,
// assets/answer_model/README.md. 그림 만드는 법(_Page)은 tools/answer_model/features.py 와 같아야 한다.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// 어떤 기호까지 나올 수 있는 답인가 (정답 값이 아니라 생김새만).
/// 수 / i 가 든 수 / 문자가 든 식 / e · ln · sin … 이 든 수 / i 와 e · ln · sin … 이 든 수.
enum AnswerSymbols {
  numeric,
  complex,
  formula,
  constant,
  complexConstant;

  /// 허수단위가 나올 수 있는가
  bool get hasI => this != numeric && this != constant;

  /// 함수 이름(ln, sin …)이 나올 수 있는가
  bool get hasWords => this == constant || this == complexConstant;
}

/// 읽은 답 하나: [text] 는 채점기 형식, [confidence] 는 후보들 사이의 비중 (0~1).
class AnswerGuess {
  const AnswerGuess(this.text, this.confidence);
  final String text;
  final double confidence;
  @override
  String toString() => '$text (${confidence.toStringAsFixed(2)})';
}

class AnswerReader {
  AnswerReader._(this._net);

  /// [bytes]: assets/answer_model/model.bin
  factory AnswerReader.fromBytes(ByteData bytes) => AnswerReader._(_Net(bytes));

  final _Net _net;
  List<String> get labels => _net.labels;

  /// 이보다 획이 많으면 읽지 않는다 (답 하나로 보기 어렵다).
  static const int maxStrokes = 30;

  /// 획마다 [x0, y0, x1, y1, …]. 후보를 좋은 것부터 돌려준다 (못 읽으면 빈 목록).
  List<AnswerGuess> readSync(List<List<double>> strokes, {AnswerSymbols symbols = AnswerSymbols.numeric, bool list = false}) {
    final job = _Job(this, strokes, symbols, list);
    while (job.step()) {}
    return job.finish();
  }

  /// [readSync] 와 같지만 [slice] 마다 쉬어 화면이 끊기지 않게 한다.
  Future<List<AnswerGuess>> read(List<List<double>> strokes,
      {AnswerSymbols symbols = AnswerSymbols.numeric, bool list = false, Duration slice = const Duration(milliseconds: 6)}) async {
    final job = _Job(this, strokes, symbols, list);
    final w = Stopwatch()..start();
    while (job.step()) {
      if (w.elapsed >= slice) {
        await Future<void>.delayed(Duration.zero);
        w.reset();
      }
    }
    return job.finish();
  }

  /// 시험용: 획 묶음 하나의 그림·숫자와 신경망 출력 (Python 과 비교).
  (Float32List, Float32List) debugGroup(List<List<double>> strokes, List<int> group) {
    final x = Float32List(_kInput + 4);
    _Page(strokes).features(group, x);
    return (x, Float32List.fromList(_net.run(x)));
  }

  static List<List<int>> debugCandidates(List<List<double>> strokes) => _Page(strokes).candidates();
}

// ------------------------------------------------------------------ 그림 만들기

const int _n = 24; // 그림 한 변
const int _ch = 8; // 획 방향 4 · 끝점 · 이웃 획 · 멀리서 본 이 묶음 · 멀리서 본 이웃
const int _kInput = _n * _n * _ch;

class _Page {
  _Page(List<List<double>> raw) {
    final n = raw.length;
    box = [for (final s in raw) _bounds(s)];
    final hs = [for (final b in box) b.y1 - b.y0]..sort();
    final ms = [for (final b in box) math.max(b.y1 - b.y0, b.x1 - b.x0)]..sort();
    final k = math.min(n - 1, (n * 0.75).floor());
    ref = math.max(math.max(hs[k], 0.35 * ms[k]), 1e-3);
    pts = [for (final s in raw) _resample(s, 0.04 * ref)];
  }

  late final List<_Box> box;
  late final double ref; // 글자 높이 어림
  late final List<Float64List> pts;

  static _Box _bounds(List<double> s) {
    var x0 = s[0], x1 = s[0], y0 = s[1], y1 = s[1];
    for (var i = 2; i < s.length; i += 2) {
      x0 = math.min(x0, s[i]);
      x1 = math.max(x1, s[i]);
      y0 = math.min(y0, s[i + 1]);
      y1 = math.max(y1, s[i + 1]);
    }
    return _Box(x0, y0, x1, y1);
  }

  /// 점 간격을 고르게 하고 살짝 다듬는다.
  static Float64List _resample(List<double> p, double step) {
    final m = p.length ~/ 2;
    final c = Float64List(m);
    for (var i = 1; i < m; i++) {
      final dx = p[2 * i] - p[2 * i - 2], dy = p[2 * i + 1] - p[2 * i - 1];
      c[i] = c[i - 1] + math.sqrt(dx * dx + dy * dy);
    }
    final total = c[m - 1];
    if (total < 1e-6) return Float64List.fromList([p[0], p[1]]);
    final n = math.min(400, math.max(1, (total / step - 1e-9).ceil()));
    final q = Float64List(2 * (n + 1));
    var j = 0;
    for (var k = 0; k <= n; k++) {
      final t = total * k / n;
      while (j < m - 2 && c[j + 1] <= t) {
        j++;
      }
      final span = c[j + 1] - c[j];
      final f = span <= 0 ? 0.0 : ((t - c[j]) / span).clamp(0.0, 1.0);
      q[2 * k] = p[2 * j] + (p[2 * j + 2] - p[2 * j]) * f;
      q[2 * k + 1] = p[2 * j + 1] + (p[2 * j + 3] - p[2 * j + 1]) * f;
    }
    if (n < 3) return q;
    final r = Float64List.fromList(q);
    for (var i = 2; i < q.length - 2; i++) {
      r[i] = 0.25 * q[i - 2] + 0.5 * q[i] + 0.25 * q[i + 2];
    }
    return r;
  }

  /// 빨리 쓰면 i 의 점이 옆으로 멀리 찍힌다. 기둥 위쪽에 뜬 작은 점을 가장 가까운 기둥 쪽으로 당겨 놓고 본다.
  /// 소수점은 기둥 아래쪽에 있어 걸리지 않고, 사이에 분수 줄이 있으면 건드리지 않는다.
  void pullDots() {
    for (var i = 0; i < box.length; i++) {
      final d = box[i];
      if (math.max(d.w, d.h) > 0.22 * ref) continue;
      var stem = -1;
      var far = double.infinity;
      for (var j = 0; j < box.length; j++) {
        final b = box[j];
        final gap = b.y0 - d.y1;
        if (j == i || b.h < 0.3 * ref || b.w > 0.5 * b.h || gap < 0.02 * ref || gap > 0.6 * math.max(ref, b.h)) continue;
        final off = (d.cx - (b.x0 + b.x1) / 2).abs();
        if (off < far) (stem, far) = (j, off);
      }
      if (stem < 0 || far <= 0.12 * ref || far > 0.55 * math.max(ref, box[stem].h)) continue;
      final b = box[stem];
      final barred = box.any((o) => o.w > 0.3 * ref && o.h < 0.3 * o.w && o.cy > d.cy && o.cy < b.y0 + 0.1 * ref && o.x0 < b.x1 && o.x1 > b.x0);
      if (barred) continue;
      final dx = (d.cx > b.cx ? -1 : 1) * (far - 0.1 * ref);
      box[i] = _Box(d.x0 + dx, d.y0, d.x1 + dx, d.y1);
      for (var k = 0; k < pts[i].length; k += 2) {
        pts[i][k] += dx;
      }
    }
  }

  /// 한 기호일 수 있는 획 묶음들.
  List<List<int>> candidates({int cap = 160}) {
    final n = box.length;
    bool near(int i, int j) {
      final a = box[i], b = box[j];
      final far = math.min(math.max(a.w, a.h), math.max(b.w, b.h)) < 0.3 * ref; // i 의 점은 멀리 찍히기도 한다
      return math.max(a.x0, b.x0) - math.min(a.x1, b.x1) <= (far ? 0.35 : 0.2) * ref &&
          math.max(a.y0, b.y0) - math.min(a.y1, b.y1) <= (far ? 1.1 : 0.5) * ref;
    }

    final adj = [for (var i = 0; i < n; i++) [for (var j = 0; j < n; j++) near(i, j)]];
    final out = <List<int>>[for (var i = 0; i < n; i++) [i]];
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        if (adj[i][j]) out.add([i, j]);
      }
    }
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        for (var k = j + 1; k < n; k++) {
          if ((adj[i][j] ? 1 : 0) + (adj[j][k] ? 1 : 0) + (adj[i][k] ? 1 : 0) >= 2) out.add([i, j, k]);
        }
      }
    }
    return out.length > cap ? out.sublist(0, cap) : out;
  }

  /// √ 묶음에서 지붕이 시작하는 x (그 오른쪽이 루트 안).
  double roofOf(List<int> group) {
    final b = boxOf(group);
    var lowX = b.x0, lowY = -double.infinity;
    for (final g in group) {
      for (var i = 0; i < pts[g].length; i += 2) {
        if (pts[g][i + 1] > lowY) {
          lowY = pts[g][i + 1];
          lowX = pts[g][i];
        }
      }
    }
    var x = double.infinity;
    for (final g in group) {
      for (var i = 0; i < pts[g].length; i += 2) {
        if (pts[g][i] > lowX && pts[g][i + 1] < b.y0 + 0.25 * b.h) x = math.min(x, pts[g][i]);
      }
    }
    return x.isFinite ? x : lowX;
  }

  _Box boxOf(List<int> group) {
    var b = box[group.first];
    for (final g in group.skip(1)) {
      b = b.union(box[g]);
    }
    return b;
  }

  /// [out]: 그림 (행, 열, 채널 순) 뒤에 숫자 4개.
  void features(List<int> group, Float32List out) {
    out.fillRange(0, out.length, 0);
    final b = boxOf(group);
    final w = b.x1 - b.x0, h = b.y1 - b.y0, cx = b.cx, cy = b.cy;
    final side = math.max(math.max(w, h), 0.28 * ref);
    final s1 = 18 / side, s2 = 24 / math.max(2.4 * side, 2.6 * ref);
    for (var k = 0; k < pts.length; k++) {
      final p = pts[k];
      final mine = group.contains(k);
      _ink(out, p, cx, cy, s1, mine ? -1 : 5);
      _ink(out, p, cx, cy, s2, mine ? 6 : 7);
      for (final e in [0, p.length - 2]) {
        final x = p[e] - cx, y = p[e + 1] - cy;
        _splat(out, x * s1 + 11.5, y * s1 + 11.5, mine ? 1 : 0.5, mine ? 4 : 5);
        _splat(out, x * s2 + 11.5, y * s2 + 11.5, 0.5, mine ? 6 : 7);
      }
    }
    for (var i = 0; i < _kInput; i++) {
      if (out[i] > 1) out[i] = 1;
    }
    double lg(double v) => math.log(v) / math.ln2;
    out[_kInput] = lg(w / ref + 0.05);
    out[_kInput + 1] = lg(h / ref + 0.05);
    out[_kInput + 2] = lg((w + 0.05 * ref) / (h + 0.05 * ref));
    out[_kInput + 3] = group.length / 3;
  }

  /// [ch] < 0 이면 획 방향 넷(채널 0~3)에 나눠 그린다.
  static void _ink(Float32List im, Float64List p, double cx, double cy, double s, int ch) {
    final n = p.length ~/ 2;
    for (var i = 0; i + 1 < n; i++) {
      final ax = p[2 * i], ay = p[2 * i + 1], vx = p[2 * i + 2] - ax, vy = p[2 * i + 3] - ay;
      final len = math.sqrt(vx * vx + vy * vy) * s;
      final m = math.max(1, (len / 0.6 - 1e-9).ceil());
      final wt = len / m * 1.3;
      var c0 = ch, c1 = ch;
      var f = 0.0;
      if (ch < 0) {
        final e = math.min(i + 2, n - 1), a = math.max(i - 1, 0);
        final th = (math.atan2(p[2 * e + 1] - p[2 * a + 1], p[2 * e] - p[2 * a]) / math.pi * 4 + 8) % 4;
        final b = th.floor();
        f = th - b;
        c0 = b % 4;
        c1 = (b + 1) % 4;
      }
      for (var j = 0; j < m; j++) {
        final t = (j + 0.5) / m;
        final x = (ax + vx * t - cx) * s + 11.5, y = (ay + vy * t - cy) * s + 11.5;
        if (ch < 0) {
          _splat(im, x, y, wt * (1 - f), c0);
          _splat(im, x, y, wt * f, c1);
        } else {
          _splat(im, x, y, wt, ch);
        }
      }
    }
  }

  static void _splat(Float32List im, double x, double y, double w, int c) {
    if (x <= -1 || y <= -1 || x >= _n || y >= _n) return;
    final xi = x.floor(), yi = y.floor();
    final fx = x - xi, fy = y - yi;
    final at = (yi * _n + xi) * _ch + c;
    final l = xi >= 0, r = xi + 1 < _n;
    if (yi >= 0) {
      if (l) im[at] += w * (1 - fx) * (1 - fy);
      if (r) im[at + _ch] += w * fx * (1 - fy);
    }
    if (yi + 1 < _n) {
      if (l) im[at + _n * _ch] += w * (1 - fx) * fy;
      if (r) im[at + _n * _ch + _ch] += w * fx * fy;
    }
  }
}

class _Box {
  const _Box(this.x0, this.y0, this.x1, this.y1);
  final double x0, y0, x1, y1;
  double get w => x1 - x0;
  double get h => y1 - y0;
  double get cx => (x0 + x1) / 2;
  double get cy => (y0 + y1) / 2;
  _Box union(_Box o) => _Box(math.min(x0, o.x0), math.min(y0, o.y0), math.max(x1, o.x1), math.max(y1, o.y1));
}

// ------------------------------------------------------------------ 신경망

/// 3×3 합성곱 셋 + 완전연결 둘. 0 인 입력은 건너뛴다 (그림 대부분이 빈칸이라 빠르다).
class _Net {
  _Net(ByteData d) {
    if (d.getUint32(0, Endian.little) != 0x314d4153) throw const FormatException('answer model: 모르는 파일'); // "SAM1"
    final n = d.getUint32(4, Endian.little);
    final head = json.decode(utf8.decode(d.buffer.asUint8List(d.offsetInBytes + 8, n))) as Map<String, dynamic>;
    labels = (head['labels'] as List).cast<String>();
    final c = (head['channels'] as List).cast<int>();
    final h = head['hidden'] as int;
    var at = 8 + n;
    Float32x4List take(int count) {
      // 4의 배수로 올림해 0 을 채운다
      final f = Float32List((count + 3) ~/ 4 * 4);
      for (var i = 0; i < count; i++) {
        f[i] = d.getFloat32(at, Endian.little);
        at += 4;
      }
      return f.buffer.asFloat32x4List();
    }

    _c1 = _Conv(_ch, c[0], 2, _n, take(_ch * 9 * c[0]), take(c[0]));
    _c2 = _Conv(c[0], c[1], 1, 12, take(c[0] * 9 * c[1]), take(c[1]));
    _c3 = _Conv(c[1], c[2], 1, 6, take(c[1] * 9 * c[2]), take(c[2]));
    _f1 = _Dense(c[2] * 9 + 4, h, take((c[2] * 9 + 4) * h), take(h));
    final outPad = (labels.length + 3) ~/ 4 * 4;
    _f2 = _Dense(h, outPad, take(h * outPad), take(outPad));
    if (at != d.lengthInBytes) throw const FormatException('answer model: 크기가 맞지 않음');
    _flat = Float32List(c[2] * 9 + 4);
    _p2 = Float32List(36 * c[1]);
    _p3 = Float32List(9 * c[2]);
  }

  late final List<String> labels;
  late final _Conv _c1, _c2, _c3;
  late final _Dense _f1, _f2;
  late final Float32List _flat, _p2, _p3;

  /// 기호별 확률.
  List<double> run(Float32List x) {
    final a = _c1.run(x);
    _pool(_c2.run(a), 12, _c2.outCh, _p2);
    _pool(_c3.run(_p2), 6, _c3.outCh, _p3);
    // PyTorch 의 펼친 순서(채널, 행, 열)
    final c = _c3.outCh;
    for (var i = 0; i < 9; i++) {
      for (var k = 0; k < c; k++) {
        _flat[k * 9 + i] = _p3[i * c + k];
      }
    }
    for (var i = 0; i < 4; i++) {
      _flat[9 * c + i] = x[_kInput + i];
    }
    final o = _f2.run(_f1.run(_flat, relu: true), relu: false);
    var top = -double.infinity;
    for (var i = 0; i < labels.length; i++) {
      top = math.max(top, o[i]);
    }
    var sum = 0.0;
    final p = List<double>.filled(labels.length, 0);
    for (var i = 0; i < p.length; i++) {
      p[i] = math.exp(o[i] - top);
      sum += p[i];
    }
    for (var i = 0; i < p.length; i++) {
      p[i] /= sum;
    }
    return p;
  }

  static void _pool(Float32List x, int n, int ch, Float32List out) {
    final m = n ~/ 2;
    for (var y = 0; y < m; y++) {
      for (var i = 0; i < m; i++) {
        final a = (2 * y * n + 2 * i) * ch, b = a + n * ch, o = (y * m + i) * ch;
        for (var c = 0; c < ch; c++) {
          var v = x[a + c];
          if (x[a + ch + c] > v) v = x[a + ch + c];
          if (x[b + c] > v) v = x[b + c];
          if (x[b + ch + c] > v) v = x[b + ch + c];
          out[o + c] = v;
        }
      }
    }
  }
}

class _Conv {
  _Conv(this.inCh, this.outCh, this.stride, this.inSize, this.w, this.bias)
      : outSize = inSize ~/ stride,
        _out = Float32List((inSize ~/ stride) * (inSize ~/ stride) * outCh);
  final int inCh, outCh, stride, inSize, outSize;

  /// [입력 채널][3×3 칸][출력 채널]
  final Float32x4List w, bias;
  final Float32List _out;

  Float32List run(Float32List x) {
    final q = outCh ~/ 4, m = outSize;
    final o = _out.buffer.asFloat32x4List();
    for (var i = 0; i < m * m; i++) {
      for (var k = 0; k < q; k++) {
        o[i * q + k] = bias[k];
      }
    }
    for (var y = 0; y < inSize; y++) {
      for (var xx = 0; xx < inSize; xx++) {
        final at = (y * inSize + xx) * inCh;
        for (var c = 0; c < inCh; c++) {
          final v = x[at + c];
          if (v == 0) continue;
          final vv = Float32x4.splat(v);
          for (var ky = 0; ky < 3; ky++) {
            final ty = y + 1 - ky;
            if (ty < 0 || ty % stride != 0 || ty ~/ stride >= m) continue;
            for (var kx = 0; kx < 3; kx++) {
              final tx = xx + 1 - kx;
              if (tx < 0 || tx % stride != 0 || tx ~/ stride >= m) continue;
              final to = (ty ~/ stride * m + tx ~/ stride) * q;
              final wa = (c * 9 + ky * 3 + kx) * q;
              for (var k = 0; k < q; k++) {
                o[to + k] += w[wa + k] * vv;
              }
            }
          }
        }
      }
    }
    final zero = Float32x4.zero();
    for (var i = 0; i < o.length; i++) {
      o[i] = o[i].max(zero);
    }
    return _out;
  }
}

class _Dense {
  _Dense(this.inN, this.outN, this.w, this.bias) : _out = Float32List(outN);
  final int inN, outN;
  final Float32x4List w, bias; // [입력][출력]
  final Float32List _out;

  Float32List run(Float32List x, {required bool relu}) {
    final q = outN ~/ 4;
    final o = _out.buffer.asFloat32x4List();
    for (var k = 0; k < q; k++) {
      o[k] = bias[k];
    }
    for (var i = 0; i < inN; i++) {
      if (x[i] == 0) continue;
      final vv = Float32x4.splat(x[i]);
      for (var k = 0; k < q; k++) {
        o[k] += w[i * q + k] * vv;
      }
    }
    if (relu) {
      final zero = Float32x4.zero();
      for (var k = 0; k < q; k++) {
        o[k] = o[k].max(zero);
      }
    }
    return _out;
  }
}

// ------------------------------------------------------------------ 묶음 고르기

class _Cand {
  _Cand(this.mask, this.count, this.box, this.roof, this.best, this.options);
  final int mask, count;
  final _Box box;
  final double roof; // √ 일 때 지붕이 시작하는 x
  final double best; // 가장 좋은 기호의 점수
  final List<(String, double)> options; // (기호, 점수), 좋은 것부터. 기호가 '' 이면 버리는 획
}

class _Part {
  const _Part(this.score, this.cands);
  final double score;
  final List<_Cand> cands;
}

class _Job {
  _Job(this.reader, List<List<double>> raw, this.symbols, this.list) {
    final ss = [for (final s in raw) if (s.length >= 2) s];
    if (ss.isEmpty || ss.length > AnswerReader.maxStrokes) return;
    // 왼쪽 획부터 (조합을 왼쪽부터 채운다)
    final x0 = [for (final s in ss) _Page._bounds(s).x0];
    final order = [for (var i = 0; i < ss.length; i++) i]
      ..sort((a, b) => x0[a] != x0[b] ? x0[a].compareTo(x0[b]) : a.compareTo(b));
    page = _Page([for (final i in order) ss[i]]);
    if (symbols.hasI && symbols != AnswerSymbols.formula) page!.pullDots();
    groups = page!.candidates();
  }

  final AnswerReader reader;
  final AnswerSymbols symbols;
  final bool list;
  _Page? page;
  List<List<int>> groups = const [];
  final List<_Cand> cands = [];
  final Float32List _x = Float32List(_kInput + 4);
  int _at = 0;

  bool _allowed(String l) => switch (l) {
        'e' => symbols != AnswerSymbols.numeric,
        'j' => symbols == AnswerSymbols.complex || symbols == AnswerSymbols.complexConstant,
        'i' => symbols != AnswerSymbols.numeric, // sin 의 i 도 있다
        'l' || 'o' || 'g' || 'h' => symbols.hasWords,
        'n' || 's' || 'c' || 't' || 'a' || 'r' => symbols.hasWords || symbols == AnswerSymbols.formula,
        'x' || 'y' || 'z' || 'p' || 'θ' || 'ω' || 'λ' || 'μ' || 'α' || 'β' || 'φ' => symbols == AnswerSymbols.formula && l != 'p',
        _ => true,
      };

  /// 묶음 하나를 매긴다. 남은 것이 있으면 true.
  bool step() {
    if (_at >= groups.length) return false;
    final g = groups[_at++];
    page!.features(g, _x);
    final p = reader._net.run(_x);
    final labels = reader.labels;
    var mass = 0.0;
    final of = <String, double>{};
    for (var i = 0; i < p.length; i++) {
      if (_allowed(labels[i])) mass += p[i];
      of[labels[i]] = p[i];
    }
    // 모양이 같거나 거의 같은 글자는 앞뒤로 가린다: ln 의 l 과 1, log 의 o 와 0, 허수단위 i 와 j
    double like(String a, String b, double part) => symbols.hasWords ? part * (of[b] ?? 0) : 0;
    final comma = of[','] ?? 0;
    double lg(double v) => math.log(math.max(v / math.max(mass, 1e-6), 1e-5));
    final opts = <(String, double)>[];
    for (var i = 1; i < p.length; i++) {
      final l = labels[i];
      if (!_allowed(l) || (l == ',' && !list)) continue;
      // 여러 값 답이 아니면 아래로 삐친 점도 소수점이다
      final v = switch (l) {
        '.' when !list => p[i] + comma,
        // 함수 이름의 글자는 낱말이 될 때만 살아남으므로(oddness) 닮은 숫자의 몫을 조금 나눠 받아도 된다
        'l' => p[i] + like(l, '1', 0.5),
        '1' => p[i] + like(l, 'l', 0.5),
        'o' => p[i] + like(l, '0', 0.5),
        '0' => p[i] + like(l, 'o', 0.5),
        's' => p[i] + like(l, '5', 0.1),
        '5' => p[i] + like(l, 's', 0.1),
        'g' => p[i] + like(l, '9', 0.1),
        '9' => p[i] + like(l, 'g', 0.1),
        'c' => p[i] + like(l, '(', 0.05),
        'i' when _allowed('j') && p[i] >= of['j']! => p[i] + of['j']! + like(l, '(', 0.05),
        'j' when p[i] > of['i']! => p[i] + of['i']!,
        _ => p[i],
      };
      if (v > 0.001) opts.add((l, g.length * lg(v)));
    }
    // 숫자 답의 × 는 4.79×10^7 꼴에서만 쓴다 (다른 자리면 oddness 가 버린다)
    final cross = of['x'] ?? 0;
    if (symbols == AnswerSymbols.numeric && cross > 0.02) {
      opts.add(('x', g.length * math.log(cross / math.max(mass + cross, 1e-6))));
    }
    final b = page!.boxOf(g);
    if (g.length == 1) {
      // 잘못 찍힌 점 · 답 밑의 밑줄 같은 것은 큰 값을 치르고 버릴 수 있다
      final r = page!.ref;
      final speck = math.max(b.w, b.h) < 0.12 * r, line = b.w > 1.2 * r && b.h < 0.2 * b.w;
      if ((speck || line) && page!.box.length > 1) opts.add(('', math.min(speck ? -5.0 : -3.5, lg(p[0]) - 3)));
    }
    if (opts.isEmpty) return true;
    opts.sort((a, b) => b.$2.compareTo(a.$2));
    var mask = 0;
    for (final i in g) {
      mask |= 1 << i;
    }
    cands.add(_Cand(mask, g.length, b, opts.any((o) => o.$1 == '√') ? page!.roofOf(g) : b.x0, opts.first.$2, opts.length > 5 ? opts.sublist(0, 5) : opts));
    return true;
  }

  List<AnswerGuess> finish() {
    final n = page?.box.length ?? 0;
    if (n == 0) return const [];
    final by = [for (var i = 0; i < n; i++) <_Cand>[]]; // 가장 왼쪽 획 번호별
    for (final c in cands) {
      by[_low(c.mask)].add(c);
    }
    // 덮은 획 수가 적은 것부터 넓혀 간다
    final levels = List.generate(n + 1, (_) => <int, List<_Part>>{});
    levels[0][0] = const [_Part(0, [])];
    for (var c = 0; c < n; c++) {
      final masks = levels[c].keys.toList()..sort((a, b) => levels[c][b]!.first.score.compareTo(levels[c][a]!.first.score));
      for (final m in masks.take(64)) {
        // 아직 안 쓴 가장 왼쪽 획을 포함하는 묶음만 (같은 조합을 두 번 만들지 않게)
        var low = 0;
        while (m & (1 << low) != 0) {
          low++;
        }
        for (final g in by[low]) {
          if (g.mask & m != 0) continue;
          final to = levels[c + g.count].putIfAbsent(m | g.mask, () => []);
          for (final p in levels[c][m]!) {
            final s = p.score + g.best;
            if (to.length >= 6 && s <= to.last.score) break;
            var k = to.length;
            while (k > 0 && to[k - 1].score < s) {
              k--;
            }
            to.insert(k, _Part(s, [...p.cands, g]));
            if (to.length > 6) to.removeLast();
          }
        }
      }
    }
    final full = levels[n].values.expand((e) => e).toList()..sort((a, b) => b.score.compareTo(a.score));
    final scores = <String, double>{};
    for (final p in full.take(6)) {
      // 묶음은 그대로 두고 기호만 바꾼 조합들
      var acc = <(double, List<String>)>[(0, const [])];
      for (final c in p.cands) {
        final next = [
          for (final a in acc)
            for (final o in c.options) (a.$1 + o.$2, [...a.$2, o.$1])
        ]..sort((a, b) => b.$1.compareTo(a.$1));
        acc = next.length > 40 ? next.sublist(0, 40) : next;
      }
      for (final a in acc) {
        final items = [
          for (var i = 0; i < p.cands.length; i++)
            if (a.$2[i].isNotEmpty) LayoutItem(a.$2[i], p.cands[i].box.x0, p.cands[i].box.y0, p.cands[i].box.x1, p.cands[i].box.y1,
                  roof: p.cands[i].roof)
        ];
        if (items.isEmpty) continue;
        final (text, cost) = AnswerLayout.read(items, page!.ref, words: symbols.hasWords);
        if (text.isEmpty) continue;
        final s = a.$1 - cost - AnswerLayout.oddness(text, symbols: symbols, list: list);
        if (s > (scores[text] ?? -double.infinity)) scores[text] = s;
      }
    }
    if (scores.isEmpty) return const [];
    final out = scores.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = out.first.value;
    var sum = 0.0;
    for (final e in out) {
      sum += math.exp(e.value - top);
    }
    // 1등의 점수 자체가 나쁘면 (어느 기호와도 닮지 않은 것) 확신을 낮춘다
    final fit = math.exp(math.min(0, top / math.max(1, n)));
    return [for (final e in out.take(6)) AnswerGuess(e.key, math.exp(e.value - top) / sum * fit)];
  }

  static int _low(int mask) {
    var k = 0;
    while (mask & (1 << k) == 0) {
      k++;
    }
    return k;
  }
}

// ------------------------------------------------------------------ 자리로 식 읽기

/// 기호 하나와 그 자리. 분수·루트를 풀면 [text] 가 식이 된 덩어리로 바뀐다.
class LayoutItem {
  LayoutItem(this.label, this.x0, this.y0, this.x1, this.y1, {String? text, double? roof})
      : text = text ?? label,
        roof = roof ?? x0 + math.min(0.25 * (x1 - x0), 0.4 * (y1 - y0));
  final String label; // 덩어리는 'frac' · 'root'
  final String text;
  final double x0, y0, x1, y1;

  /// √ 의 지붕이 시작하는 x
  final double roof;
  double get w => x1 - x0;
  double get h => y1 - y0;
  double get cx => (x0 + x1) / 2;
  double get cy => (y0 + y1) / 2;
}

class AnswerLayout {
  AnswerLayout._();

  /// 글자 하나짜리 이름 (정규식 [ ] 안에 넣는다)
  static const String _v = 'πa-zCθωλμαβφ';

  static const List<String> functions = ['arctan', 'arcsin', 'arccos', 'sinh', 'cosh', 'tanh', 'sin', 'cos', 'tan', 'log', 'ln'];

  /// 기호들 → (채점기 형식의 글자, 자리가 어색한 만큼의 벌점). [ref]: 글자 높이 어림.
  /// [words]: ln · sin 같은 함수 이름이 나올 수 있다.
  static (String, double) read(List<LayoutItem> items, double ref, {bool words = false}) {
    final cost = _Cost(words);
    final t = _read(items, ref, cost);
    return (t, cost.v);
  }

  static bool _under(LayoutItem root, LayoutItem s, double ref) {
    if (s.label == ',' || s.cx < root.roof - 0.02 * ref || s.cx > root.x1 + 0.05 * ref) return false;
    if (s.cy < root.y0 - 0.05 * root.h || s.y0 < root.y0 - 0.35 * root.h) return false;
    // 분수 줄·분모가 루트 바로 아래에 붙어 있어도 안으로 넣지 않는다
    if (s.label == 'bar' || s.label == '-') return s.cy < root.y1 - 0.12 * root.h && s.x0 > root.roof - 0.15 * ref;
    return s.cy < root.y0 + 0.88 * root.h || s.label == '.';
  }

  static final RegExp _plainAtom = RegExp('^([0-9.]+|[$_v])\$');
  static final RegExp _plainDen = RegExp('^(√?[0-9.]+|√?[$_v])\$');
  static final RegExp _plainPower = RegExp('^([0-9]+|[$_v])\$');
  static final RegExp _beforeFrac = RegExp('[0-9$_v).]\$');
  static final RegExp _powerBase = RegExp('^[0-9$_v)]\$');
  static final RegExp _sci = RegExp(r'([0-9.])x10(?=\^)');

  /// 글자가 서 있는 밑선 (y · g 의 꼬리는 밑으로 내려간다)
  static double _line(LayoutItem s) =>
      s.y1 - switch (s.label) { 'y' || 'g' || 'p' || 'j' => 0.33, 'μ' => 0.3, 'β' || 'φ' => 0.15, ')' || '(' => 0.1, _ => 0.0 } * s.h;

  /// [i] 에서 시작하는 함수 이름 (나란히 붙은 글자들). 없으면 null.
  static String? _wordAt(List<LayoutItem> items, int i, double ref) {
    if (!'lscta'.contains(items[i].label)) return null;
    for (final name in functions) {
      if (i + name.length > items.length) continue;
      var ok = true;
      for (var k = 0; ok && k < name.length; k++) {
        final s = items[i + k];
        ok = s.label == name[k] &&
            (k == 0 || s.x0 - items[i + k - 1].x1 < 1.1 * ref && (s.cy - items[i + k - 1].cy).abs() < 0.75 * ref);
      }
      if (ok) return name;
    }
    return null;
  }

  /// [i] 부터 이어지는, 밑선 [base] 보다 뚜렷이 위에 있는 작은 것들(지수)의 끝. 부호는 뒤에 오는 글자를 따라간다.
  static int _raised(List<LayoutItem> items, int i, double base, double hi, {String of = '', bool small = false, bool digit = false, double sign = 0.6}) {
    var j = i, k = i;
    while (k < items.length) {
      final e = items[k];
      if ('.,='.contains(e.label)) break;
      if (RegExp(r'^([+\-±]|bar)$').hasMatch(e.label)) {
        if (e.cy > base - sign * hi) break;
        k++;
        continue; // 뒤에 지수 글자가 와야 들어간다 (n − 1 의 − 는 아니다)
      }
      // 숫자의 지수는 드무니 더 또렷해야 한다 (83 을 8³ 으로 읽지 않게). 문자 뒤의 숫자는 거의 지수다 (2 는 x 앞에 쓴다).
      var tall = e.label == 'frac' ? 2.6 : digit ? 0.75 : '/()√root'.contains(e.label) ? 1.2 : 0.9;
      var up = e.label == 'frac' ? 0.12 : small ? 0.2 : digit ? 0.5 : 0.33;
      if (!digit && j == i && '0123456789'.contains(e.label)) {
        up = math.min(up, 0.1);
        tall = 1.05;
      }
      if (k > j) up = math.max(up, 0.3); // 부호 뒤
      if (j == i && k == i && 'ij'.contains(e.label)) {
        if (of == 'π') break; // πi 의 i 가 조금 올라간 것
        if (of == 'e') up = 0.12; // e^{iπ}
      }
      if (j > i && k == j) up = 0.5 * up; // 이미 지수 안이면 조금 처져도 된다
      if (e.h > tall * hi || base - e.y1 < up * hi) break;
      j = ++k;
    }
    return j;
  }

  static String _read(List<LayoutItem> input, double ref, _Cost cost) {
    var items = [...input];
    // 1. 루트: 가장 큰 것부터, 지붕 아래 있는 것을 안으로
    while (true) {
      LayoutItem? root;
      for (final s in items) {
        if (s.label == '√' && (root == null || s.w * s.h > root.w * root.h)) root = s;
      }
      if (root == null) break;
      final r = root;
      final inside = [
        for (final s in items)
          if (!identical(s, r) && _under(r, s, ref)) s
      ];
      // ∛ 의 3: 꺾인 자리 위에 작게 얹힌 숫자
      LayoutItem? index;
      for (final s in items) {
        if (inside.contains(s) || !'3456'.contains(s.label) || s.h > 0.6 * r.h) continue;
        // 5/√3 의 분자는 루트보다 위에 있다
        if (s.y1 < r.y0 + 0.1 * r.h || s.y0 < r.y0 - 0.4 * r.h) continue;
        if (s.x1 > r.x0 - 0.12 * ref && s.cx > r.x0 - 0.3 * ref && s.cx < r.roof && s.y1 < r.y0 + 0.65 * r.h) index = s;
      }
      var a = _read(inside, ref, cost);
      if (index != null) {
        a = '($a)^(1/${index.label})';
      } else {
        if (a.isNotEmpty && !_plainAtom.hasMatch(a)) a = '($a)';
        a = '√$a';
      }
      var x1 = r.x1, y0 = r.y0, y1 = r.y1;
      for (final s in inside) {
        x1 = math.max(x1, s.x1);
        y0 = math.min(y0, s.y0);
        y1 = math.max(y1, s.y1);
      }
      items = [
        for (final s in items)
          if (!identical(s, r) && !identical(s, index) && !inside.contains(s)) s,
        LayoutItem('root', r.x0, y0, x1, y1, text: a),
      ];
    }
    // 2. 분수: 위아래에 무언가 있는 가로줄, 넓은 것부터
    final bars = [for (final s in items) if (s.label == 'bar' || s.label == '-') s]..sort((a, b) => b.w.compareTo(a.w));
    for (final b in bars) {
      if (!items.contains(b)) continue;
      final up = <LayoutItem>[], down = <LayoutItem>[], rest = <LayoutItem>[];
      for (final s in items) {
        if (identical(s, b) || s.label == ',') continue; // 쉼표는 값과 값 사이에만 온다
        if (s.cx < b.x0 || s.cx > b.x1) {
          rest.add(s);
        } else {
          (s.cy < b.cy ? up : down).add(s);
        }
      }
      // 줄보다 넓게 쓴 분자·분모: 이미 든 것 바로 옆에 있고 줄에 걸치지 않은 것도 넣는다
      for (var grew = true; grew;) {
        grew = false;
        for (final s in rest) {
          if (s.label == '.') continue;
          for (final (side, clear) in [(up, b.cy - s.y1), (down, s.y0 - b.cy)]) {
            if (side.isEmpty || clear < ('-+±'.contains(s.label) ? 0.35 : -0.12) * ref || (s.cy - b.cy).abs() < 0.28 * ref) continue;
            // 같은 줄에 선 것만: 지수에 쓴 분수(e^{π/4})가 밑 글자를, ln(2/9) 의 분모가 n 을 끌어들이지 않게
            if (!'-+±'.contains(s.label) && (_line(s) - side.map(_line).reduce(math.max)).abs() > 0.4 * s.h) continue;
            if (!side.any((o) => math.max(o.x0, s.x0) - math.min(o.x1, s.x1) < 0.75 * ref)) continue;
            side.add(s);
            rest.remove(s);
            grew = true;
            break;
          }
          if (grew) break;
        }
      }
      if (up.isEmpty || down.isEmpty) continue;
      if (b.label == '-') cost.v += 2;
      var num = _read(up, ref, cost), den = _read(down, ref, cost);
      if (num.contains(RegExp(r'[+\-/±,=]'))) num = '($num)';
      if (!_plainDen.hasMatch(den)) den = '($den)';
      var x0 = b.x0, x1 = b.x1, y0 = b.y0, y1 = b.y1;
      for (final s in [...up, ...down]) {
        x0 = math.min(x0, s.x0);
        x1 = math.max(x1, s.x1);
        y0 = math.min(y0, s.y0);
        y1 = math.max(y1, s.y1);
      }
      items = [
        for (final s in items)
          if (!identical(s, b) && !up.contains(s) && !down.contains(s)) s,
        LayoutItem('frac', x0, y0, x1, y1, text: '$num/$den'),
      ];
    }
    // 3. 한 줄: 왼쪽부터, 앞 글자보다 위로 올라간 작은 것은 지수
    items.sort((a, b) => a.cx.compareTo(b.cx));
    final out = StringBuffer();
    var last = '';
    void put(String t) {
      out.write(t);
      if (t.isNotEmpty) last = t[t.length - 1];
    }

    String power(String e) => _plainPower.hasMatch(e) ? '^$e' : '^($e)';

    var i = 0;
    while (i < items.length) {
      var s = items[i];
      final word = cost.words ? _wordAt(items, i, ref) : null;
      if (word != null) {
        final base = s.y1;
        i += word.length;
        final up = _raised(items, i, base, ref, digit: true); // sin²x
        final pow = up > i ? power(_read(items.sublist(i, up), ref, cost)) : '';
        i = up;
        var close = -1;
        if (i < items.length && items[i].label == '(') {
          var depth = 0;
          for (var k = i; k < items.length && close < 0; k++) {
            if (items[k].label == '(') depth++;
            if (items[k].label == ')' && --depth == 0) close = k;
          }
        }
        if (close > i + 1) {
          put('$word(${_read(items.sublist(i + 1, close), ref, cost)})$pow');
          i = close + 1;
          if (pow.isNotEmpty) continue;
          s = items[close]; // 닫는 괄호 뒤의 지수는 아래에서
        } else {
          // 괄호 없이 쓴 것: 부호 · 쉼표 · / · 다음 함수 앞까지 (ln2+1 은 ln(2)+1, ln2 i 는 ln(2)i)
          var k = i;
          while (k < items.length && !const ['+', '-', 'bar', '±', '=', ',', '/', '(', ')'].contains(items[k].label)) {
            if (k > i && ('ij'.contains(items[k].label) || _wordAt(items, k, ref) != null)) break;
            k++;
          }
          if (k == i) {
            cost.v += 3;
            put(word);
          } else {
            put('$word(${_read(items.sublist(i, k), ref, cost)})$pow');
          }
          i = k;
          continue;
        }
      } else {
        i++;
        if (s.label == 'bar') cost.v += 2;
        // 큰 C 와 작은 c 는 키로만 가린다 (채점은 둘을 같게 본다)
        final big = s.label == 'c' && s.h > 0.8 * ref && (i == items.length || items[i].cy < s.y1 - 0.45 * s.h);
        final t = s.label == 'bar' ? '-' : big ? 'C' : s.text;
        put(s.label == 'frac' && _beforeFrac.hasMatch(last) ? '($t)' : t);
        // 아래첨자: c₁, x₂ (숫자 뒤의 x10 은 ×10 이다)
        if ('cxya'.contains(s.label)) {
          var k = i;
          while (k < items.length &&
              '0123456789'.contains(items[k].label) &&
              items[k].h < math.max(0.72 * ref, 1.1 * s.h) &&
              items[k].cy > s.y1 - 0.45 * s.h &&
              (s.label == 'c' || items[k].y1 > s.y1 + 0.05 * ref)) {
            k++;
          }
          final n = items.sublist(i, k).map((e) => e.label).join();
          final ten = s.label == 'x' && i + 1 < items.length && items[i].label == '1' && items[i + 1].label == '0';
          if (n.isNotEmpty && !ten) {
            put('_$n');
            i = k;
            continue;
          }
        }
      }
      if (!_powerBase.hasMatch(s.label)) continue;
      // 지수: 밑선이 앞 글자의 밑선보다 뚜렷이 위에 있는 작은 것들
      final small = 'exnπscoarzωα'.contains(s.label);
      final hi = small ? s.h / 0.62 : s.h; // 보통 숫자의 키로 바꿔서
      final base = _line(s);
      final ten = s.label == '0' && RegExp(r'[0-9.]x10$').hasMatch(out.toString()); // 1.2×10⁻³
      final j = _raised(items, i, base, hi, of: s.label, small: small || ten, digit: !ten && '0123456789'.contains(s.label), sign: s.label == 'e' || ten ? 0.3 : small ? 0.42 : 0.6);
      if (j == i) continue;
      put(power(_read(items.sublist(i, j), ref, cost)));
      i = j;
    }
    return out.toString().replaceAllMapped(_sci, (m) => '${m[1]}×10');
  }

  /// 답으로서 어색한 정도 (클수록 나쁘다): 식이 안 됨, 0 으로 시작하는 수, 부호로 끝남 …
  static double oddness(String text, {AnswerSymbols symbols = AnswerSymbols.numeric, bool list = false}) {
    var c = 0.0;
    var t = text;
    if (t.startsWith('=')) {
      t = t.substring(1);
      c += 0.5;
    }
    if (list && !t.contains(',')) c += 2;
    for (final p in _splitTop(t)) {
      final tuple = p.startsWith('(') && p.endsWith(')') ? _splitTop(p.substring(1, p.length - 1)) : const <String>[];
      for (final x in tuple.length > 1 ? tuple : [p]) {
        if (!_Grammar(x, symbols).ok()) c += 5;
      }
    }
    c += 2.0 * RegExp(r'(^|[^0-9.])0[0-9]').allMatches(t).length;
    if (t.contains(RegExp('[$_v)][0-9]'))) c += 1.5; // x2, π3
    if (t.contains(RegExp('(^|[^0-9._])1[$_v√]'))) c += 1; // 1x, 1π (계수 1 은 쓰지 않는다)
    final units = RegExp('[ij]').allMatches(t.replaceAll('sin', '')).length, imaginary = units > 0;
    if (symbols.hasI && units > 1 && RegExp('[ij][^+±,(-]*[ij]').hasMatch(t.replaceAll('sin', ''))) c += 1.5; // 한 항에 i 가 둘
    switch (symbols) {
      case AnswerSymbols.numeric:
        break;
      case AnswerSymbols.complex:
        if (!imaginary) c += 2;
        // 극형식으로 쓴 것(e^{iπ/4})만 받는다
        for (final m in RegExp('e').allMatches(t)) {
          c += t.startsWith('^', m.end) ? 1 : 4;
        }
      case AnswerSymbols.constant || AnswerSymbols.complexConstant:
        if (symbols == AnswerSymbols.complexConstant && !imaginary) c += 2;
        if (!t.contains(RegExp('e|[a-z]{2}'))) c += 1;
      case AnswerSymbols.formula:
        if (!t.contains(RegExp('[${_v.substring(1)}]'))) c += 1;
        // 문자가 든 식에 허수단위나 a 가 함께 나오는 일은 드물다 (C · t · α 를 잘못 본 것이 많다)
        c += 1.5 * 'i'.allMatches(t).length + 0.7 * 'a'.allMatches(t).length;
    }
    if (symbols != AnswerSymbols.formula) {
      // 숫자의 지수는 드물다. π² 는 흔하고, 10 과 e 의 지수는 당연하다.
      for (final m in RegExp(r'(×10|e|π|.)\^').allMatches(t)) {
        c += switch (m[1]) { '×10' || 'e' => 0, 'π' => 0.4, ')' => 1, _ => 1.5 };
      }
    }
    return c;
  }

  /// 괄호 밖의 쉼표로 나눈다: "(1,2),3" → ["(1,2)", "3"]
  static List<String> _splitTop(String t) {
    final out = <String>[];
    var depth = 0, from = 0;
    for (var i = 0; i < t.length; i++) {
      if (t[i] == '(') depth++;
      if (t[i] == ')') depth--;
      if (t[i] == ',' && depth == 0) {
        out.add(t.substring(from, i));
        from = i + 1;
      }
    }
    return out..add(t.substring(from));
  }
}

class _Cost {
  _Cost(this.words);
  final bool words;
  double v = 0;
}

/// 식 모양인지만 본다 (값은 계산하지 않는다).
class _Grammar {
  _Grammar(this.s, AnswerSymbols symbols)
      : _atom = RegExp('[0-9]+(\\.[0-9]+)?|${switch (symbols) {
          AnswerSymbols.numeric => 'π',
          AnswerSymbols.constant => '[πe]',
          AnswerSymbols.complex || AnswerSymbols.complexConstant => '[πeij]',
          AnswerSymbols.formula => '[cCxya]_[0-9]+|[πeixytnrzcCsaθωλμαβφ]',
        }}');
  final String s;
  final RegExp _atom;
  int p = 0;

  static final RegExp _call = RegExp('(${AnswerLayout.functions.join('|')})\\(');

  bool ok() => s.isNotEmpty && _expr() && p == s.length;

  bool _is(String cs) => p < s.length && cs.contains(s[p]);

  bool _expr() {
    if (_is('+-±')) p++;
    if (!_term()) return false;
    while (_is('+-±')) {
      p++;
      if (!_term()) return false;
    }
    return true;
  }

  bool _term() {
    if (!_factor()) return false;
    while (true) {
      if (_is('/×')) {
        p++;
        if (!_factor()) return false;
      } else if (p < s.length && !_is('+-±)')) {
        if (!_factor()) return false;
      } else {
        return true;
      }
    }
  }

  bool _factor() {
    if (p >= s.length) return false;
    if (_is('√')) {
      p++;
      return _factor();
    }
    if (_is('(')) {
      p++;
      if (!_expr() || !_is(')')) return false;
      p++;
    } else {
      final f = _call.matchAsPrefix(s, p);
      if (f != null) {
        p = f.end;
        if (!_expr() || !_is(')')) return false;
        p++;
      } else {
        final m = _atom.matchAsPrefix(s, p);
        if (m == null) return false;
        p = m.end;
      }
    }
    if (_is('^')) {
      p++;
      return _factor();
    }
    return true;
  }
}
