// 답칸 필기를 기기 안에서 읽는 작은 모델 (숫자 · 분수 · √ · π · i · 짧은 식).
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
enum AnswerSymbols { numeric, complex, formula }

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
        'i' => symbols != AnswerSymbols.numeric,
        'e' || 'x' || 'y' || 't' || 'n' => symbols == AnswerSymbols.formula,
        _ => true,
      };

  /// 묶음 하나를 매긴다. 남은 것이 있으면 true.
  bool step() {
    if (_at >= groups.length) return false;
    final g = groups[_at++];
    page!.features(g, _x);
    final p = reader._net.run(_x);
    final labels = reader.labels;
    var mass = 0.0, comma = 0.0;
    for (var i = 0; i < p.length; i++) {
      if (_allowed(labels[i])) mass += p[i];
      if (labels[i] == ',') comma = p[i];
    }
    double lg(double v) => math.log(math.max(v / math.max(mass, 1e-6), 1e-5));
    final opts = <(String, double)>[];
    for (var i = 1; i < p.length; i++) {
      final l = labels[i];
      if (!_allowed(l) || (l == ',' && !list)) continue;
      // 여러 값 답이 아니면 아래로 삐친 점도 소수점이다
      final v = l == '.' && !list ? p[i] + comma : p[i];
      if (v > 0.001) opts.add((l, g.length * lg(v)));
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
    cands.add(_Cand(mask, g.length, b, opts.any((o) => o.$1 == '√') ? page!.roofOf(g) : b.x0, opts.first.$2, opts.length > 4 ? opts.sublist(0, 4) : opts));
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
        acc = next.length > 24 ? next.sublist(0, 24) : next;
      }
      for (final a in acc) {
        final items = [
          for (var i = 0; i < p.cands.length; i++)
            if (a.$2[i].isNotEmpty) LayoutItem(a.$2[i], p.cands[i].box.x0, p.cands[i].box.y0, p.cands[i].box.x1, p.cands[i].box.y1,
                  roof: p.cands[i].roof)
        ];
        if (items.isEmpty) continue;
        final (text, cost) = AnswerLayout.read(items, page!.ref);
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

  /// 기호들 → (채점기 형식의 글자, 자리가 어색한 만큼의 벌점). [ref]: 글자 높이 어림.
  static (String, double) read(List<LayoutItem> items, double ref) {
    final cost = _Cost();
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
      var a = _read(inside, ref, cost);
      if (a.isNotEmpty && !RegExp(r'^([0-9.]+|[πa-z])$').hasMatch(a)) a = '($a)';
      var x1 = r.x1, y0 = r.y0, y1 = r.y1;
      for (final s in inside) {
        x1 = math.max(x1, s.x1);
        y0 = math.min(y0, s.y0);
        y1 = math.max(y1, s.y1);
      }
      items = [
        for (final s in items)
          if (!identical(s, r) && !inside.contains(s)) s,
        LayoutItem('root', r.x0, y0, x1, y1, text: '√$a'),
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
            if (!side.any((o) => math.max(o.x0, s.x0) - math.min(o.x1, s.x1) < 0.6 * ref)) continue;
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
      if (!RegExp(r'^(√?[0-9.]+|√?[πa-z])$').hasMatch(den)) den = '($den)';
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

    var i = 0;
    while (i < items.length) {
      final s = items[i++];
      if (s.label == 'bar') cost.v += 2;
      final t = s.label == 'bar' ? '-' : s.text;
      put(s.label == 'frac' && RegExp(r'[0-9πa-z).]').hasMatch(last) ? '($t)' : t);
      if (!RegExp(r'^[0-9πa-z)]$').hasMatch(s.label)) continue;
      // 지수: 밑선이 앞 글자의 밑선보다 뚜렷이 위에 있는 작은 것들. 부호는 뒤에 오는 글자를 따라간다.
      final small = 'exnπ'.contains(s.label), hi = small ? s.h / 0.62 : s.h; // 보통 숫자의 키로 바꿔서
      final base = s.label == 'y' ? s.y1 - 0.33 * s.h : s.label == ')' ? s.y1 - 0.1 * s.h : s.y1;
      var j = i, k = i;
      while (k < items.length) {
        final e = items[k];
        if ('.,='.contains(e.label)) break;
        if (RegExp(r'^([+\-±]|bar)$').hasMatch(e.label)) {
          if (e.cy > base - (small ? 0.42 : 0.6) * hi) break;
          k++;
          continue; // 뒤에 지수 글자가 와야 들어간다 (n − 1 의 − 는 아니다)
        }
        // 숫자의 지수는 드무니 더 또렷해야 한다 (83 을 8³ 으로 읽지 않게)
        final digit = '0123456789'.contains(s.label);
        if (e.h > (digit ? 0.75 : 0.9) * hi || base - e.y1 < (small ? 0.2 : digit ? 0.5 : 0.33) * hi) break;
        j = ++k;
      }
      if (j == i) continue;
      final e = _read(items.sublist(i, j), ref, cost);
      put(RegExp(r'^([0-9]+|[πa-z])$').hasMatch(e) ? '^$e' : '^($e)');
      i = j;
    }
    return out.toString();
  }

  /// 답으로서 어색한 정도 (클수록 나쁘다): 식이 안 됨, 0 으로 시작하는 수, 부호로 끝남 …
  static double oddness(String text, {AnswerSymbols symbols = AnswerSymbols.numeric, bool list = false}) {
    var c = 0.0;
    var t = text;
    if (t.startsWith('=')) {
      t = t.substring(1);
      c += 0.5;
    }
    final parts = t.split(',');
    if (list && parts.length == 1) c += 2;
    for (final p in parts) {
      if (!_Grammar(p).ok()) c += 5;
    }
    c += 2.0 * RegExp(r'(^|[^0-9.])0[0-9]').allMatches(t).length;
    if (t.contains(RegExp(r'[a-zπ)][0-9]'))) c += 1.5; // x2, π3
    if (symbols == AnswerSymbols.complex && !t.contains('i')) c += 2;
    if (symbols == AnswerSymbols.formula && !t.contains(RegExp(r'[a-z]'))) c += 1;
    if (symbols != AnswerSymbols.formula) c += 1.5 * '^'.allMatches(t).length;
    return c;
  }
}

class _Cost {
  double v = 0;
}

/// 식 모양인지만 본다 (값은 계산하지 않는다).
class _Grammar {
  _Grammar(this.s);
  final String s;
  int p = 0;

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
      if (_is('/')) {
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
      final m = RegExp(r'[0-9]+(\.[0-9]+)?|[πa-z]').matchAsPrefix(s, p);
      if (m == null) return false;
      p = m.end;
    }
    if (_is('^')) {
      p++;
      return _factor();
    }
    return true;
  }
}
