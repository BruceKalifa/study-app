import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'ink_model.dart';

// 획을 그리는 순서 (저장된 점은 건드리지 않고 그릴 때만 계산한다)
//  1. 마디: 점마다 앞뒤 [_smooth]점을 **대칭으로** 섞어 손떨림을 던다. 모서리를 넘어 섞지 않고,
//     양 끝은 그대로라서 획의 끝이 늘 펜 자리에 있다 (뒤처지지 않는다).
//  2. 곡선: 마디를 지나는 3차 곡선. 점 간격이 고르지 않아도 부풀지 않게 접선은 짧은 쪽 구간을 따르고,
//     꺾인 자리(모서리)에서는 접선을 끊어 뾰족하게 둔다.
//  3. 굵기: 필압(앞뒤로 다듬은 것)·속도·붓끝 → 펜마다 다르다 ([_Nib]).
// 마디 i 의 값은 뒤로 [_look]점까지만 본다. 그래서 그리는 중에도 앞부분은 굳혀 두고 끝만 다시 만들고,
// 다 그린 획과 똑같은 모양이 나온다.

/// 앞뒤로 섞는 점 수(많아야)와 거리(종이 단위). 거리로 재므로 천천히 써서 점이 몰린 곳만 다듬어지고,
/// 빨리 써서 점이 성긴 곳은 쓴 그대로다.
const int _smooth = 12;
const double _smoothReach = 1.8;

/// 모서리를 찾을 때 앞뒤로 보는 점 수와 거리(종이 단위).
const int _cornerSpan = 10;
const double _cornerReach = 3.5;

/// 모서리는 앞뒤 이만큼의 점 가운데 가장 많이 꺾인 하나.
const int _cornerPeers = 5;

/// 마디 하나의 값이 정해지려면 뒤에 있어야 하는 점 수 (섞기 + 이웃 모서리 견주기 + 모서리).
const int _look = _smooth + _cornerPeers + _cornerSpan;

/// 마디를 솎을 때 반드시 남기는 간격 — 굳힌 부분과 새로 만드는 부분이 여기서 만난다.
const int _block = 8;

/// 이어 그릴 때 앞뒤로 더 보는 점 수 — 접선 하나에 옆 마디 셋까지 쓰이고, 마디는 [_block] 마다 꼭 있다.
const int _around = 3 * _block;

/// 곡선을 꺾은선으로 바꿀 때 허용하는 오차 (종이 단위. 4배로 확대해도 한 픽셀이 안 된다).
const double _flat = 0.03;

/// 다 그린 획의 모양.
class _Geometry {
  final Path path;
  _Geometry(this.path);
}

/// 그리고 있는 획: 정해진 앞부분은 [frozen] 에 쌓아 두고 끝만 매 프레임 다시 만든다.
class _Live {
  final Path frozen = Path();

  /// frozen 이 끝난 점 번호 ([_block] 의 배수).
  int upTo = 0;
  final _Track track = _Track();
}

/// 점 목록에서 미리 재 두는 것 (점이 늘면 이어서 잰다).
class _Track {
  /// 첫 점에서부터 잰 길이.
  final List<double> arc = [];
  InkPoint? first, last;

  /// 필압이 처음부터 끝까지 똑같다 = 맞춘 도형·그래프·필압을 끈 획. 붓끝과 속도를 넣지 않고 고르게 그린다.
  bool uniform = true;

  /// 예전에 잰 점들 뒤에 점이 더해지기만 했나.
  bool follows(List<InkPoint> pts) =>
      arc.isEmpty ||
      (pts.length >= arc.length && identical(pts.first, first) && identical(pts[arc.length - 1], last));

  void extend(List<InkPoint> pts) {
    for (var i = arc.length; i < pts.length; i++) {
      final p = pts[i];
      if (i == 0) {
        first = p;
        arc.add(0);
      } else {
        arc.add(arc.last + _d(pts[i - 1], p));
        if (p.p != first!.p) uniform = false;
      }
      last = p;
    }
  }
}

double _d(InkPoint a, InkPoint b) {
  final dx = a.x - b.x, dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}

/// 만년필의 필압 → 반지름. 예전 필기도 이 곡선이다.
double penRadius(double width, double pressure) {
  final p = pressure.clamp(0.0, 1.0);
  return width / 2 * (0.28 + 0.72 * math.pow(p, 0.8));
}

/// 펜 종류마다 필압 → 반지름 (붓끝·속도를 넣기 전).
double nibRadius(PenKind pen, double width, double pressure) {
  final p = pressure.clamp(0.0, 1.0);
  return switch (pen) {
    PenKind.fountain => penRadius(width, p),
    PenKind.ballpoint => width / 2 * (0.68 + 0.08 * p),
    PenKind.pencil => width / 2 * (0.62 + 0.30 * p),
    PenKind.brush => width / 2 * (0.10 + 1.08 * math.pow(p, 1.35)),
    PenKind.felt => width / 2 * (0.97 + 0.06 * p),
  };
}

/// 펜촉의 성격: 처음·끝이 가늘어지는 길이(굵기의 몇 배)와 가장 가는 비율, 속도가 굵기를 바꾸는 정도.
class _Nib {
  const _Nib({this.startLen = 0, this.startMin = 1, this.endLen = 0, this.endMin = 1, this.speed = 0, this.speedMid = 0.25});
  final double startLen, startMin, endLen, endMin, speed, speedMid;

  static const plain = _Nib();
  static _Nib of(PenKind k) => switch (k) {
        PenKind.fountain => const _Nib(startLen: 1.0, startMin: 0.75, endLen: 1.6, endMin: 0.55, speed: 0.24),
        PenKind.ballpoint => plain,
        PenKind.pencil => const _Nib(startLen: 0.6, startMin: 0.8, endLen: 0.8, endMin: 0.7, speed: 0.10),
        PenKind.brush => const _Nib(startLen: 1.4, startMin: 0.30, endLen: 3.2, endMin: 0.06, speed: 0.50, speedMid: 0.10),
        PenKind.felt => plain,
      };
}

/// 획 하나를 그리는 데 필요한 값.
class _Ink {
  _Ink(this.pts, this.width, this.pen, this.track)
      : n = pts.length,
        total = track.arc.last,
        nib = track.uniform ? _Nib.plain : _Nib.of(pen) {
    startLen = math.min(nib.startLen * width, total * 0.4);
    // 부분 지우개로 잘린 끝은 붓끝처럼 가늘어지지 않는다 (InkStroke.isCutEnd)
    if (pts.first.t > 0) startLen = 0;
    endLen = math.min(nib.endLen * width, total * 0.4);
    if (InkStroke.isCutEnd(pts)) endLen = 0;
    depth = math.min(1.0, total / (2 * width)); // 점·짧은 획은 덜 가늘게 (사라지지 않게)
  }

  final List<InkPoint> pts;
  final double width;
  final PenKind pen;
  final _Track track;
  final int n;
  final double total;
  final _Nib nib;
  late double startLen, endLen, depth;

  // ---- 모서리 ----
  /// i 에서 꺾인 각 (라디안). 가까운 점끼리의 떨림이 아니라 앞뒤 [_cornerReach] 의 방향을 견준다.
  double _turn(int i) {
    if (i <= 0 || i >= n - 1) return 0;
    final p = pts[i];
    var a = i - 1, b = i + 1;
    while (a > 0 && i - a < _cornerSpan && _d(pts[a], p) < _cornerReach) {
      a--;
    }
    while (b < n - 1 && b - i < _cornerSpan && _d(pts[b], p) < _cornerReach) {
      b++;
    }
    final ix = p.x - pts[a].x, iy = p.y - pts[a].y, ox = pts[b].x - p.x, oy = pts[b].y - p.y;
    if (ix * ix + iy * iy < 0.64 || ox * ox + oy * oy < 0.64) return 0;
    return math.atan2(ix * oy - iy * ox, ix * ox + iy * oy).abs();
  }

  /// [turns]: 점 [base] 부터의 꺾인 각.
  bool _corner(int i, Float64List turns, int base) {
    if (i <= 0 || i >= n - 1) return false;
    final a = pts[i - 1], p = pts[i], b = pts[i + 1];
    final la = _d(a, p), lb = _d(p, b);
    // 긴 변끼리 만나면 (맞춘 다각형·좌표축) 조금만 꺾여도 모서리
    if (la > 30 && lb > 30) {
      final t = math.atan2((p.x - a.x) * (b.y - p.y) - (p.y - a.y) * (b.x - p.x),
          (p.x - a.x) * (b.x - p.x) + (p.y - a.y) * (b.y - p.y));
      if (t.abs() > 0.35) return true;
    }
    final t = turns[i - base];
    if (t < 0.96) return false; // 55°
    for (var j = 1; j <= _cornerPeers; j++) {
      if (i - j >= 0 && _d(pts[i - j], p) < _cornerReach && turns[i - j - base] >= t) return false;
      if (i + j < n && _d(pts[i + j], p) < _cornerReach && turns[i + j - base] > t) return false;
    }
    return true;
  }

  // ---- 굵기 ----
  double _radius(int i) {
    final p = pts[i];
    var sum = 1.0, pr = p.p;
    if (!track.uniform) {
      for (var j = 1; j <= 4; j++) {
        final g = _pressureKernel[j];
        for (final k in [i - j, i + j]) {
          if (k < 0 || k >= n) continue;
          final d = (track.arc[k] - track.arc[i]) / 14;
          final w = g * math.exp(-d * d);
          pr += pts[k].p * w;
          sum += w;
        }
      }
    }
    var r = nibRadius(pen, width, pr / sum);
    if (nib.speed > 0) {
      final a = pts[math.max(0, i - 4)], b = pts[math.min(n - 1, i + 4)];
      final dt = b.t - a.t;
      if (dt > 0) {
        // 굵기의 몇 배를 1ms 에 가나 — 크기를 바꿔 옮겨 그려도 같은 값
        final v = _d(a, b) / dt / math.max(0.1, width);
        r *= 1 + nib.speed * (0.4 - v / (v + nib.speedMid));
      }
    }
    if (startLen > 0) r *= _tip(track.arc[i] / startLen, nib.startMin);
    if (endLen > 0) r *= _tip((total - track.arc[i]) / endLen, nib.endMin);
    return math.max(r, 0.12);
  }

  double _tip(double f, double least) {
    if (f >= 1) return 1;
    final rest = 1 - math.max(0.0, f);
    return 1 - (1 - least) * depth * rest * math.sqrt(rest);
  }

  static const _pressureKernel = [1.0, 0.81, 0.44, 0.16, 0.04];

  /// [a, b] 의 마디를 만들고 솎는다. a 는 [_block] 의 배수.
  _Knots knots(int a, int b) {
    final lo = math.max(0, a - _smooth), hi = math.min(n - 1, b + _smooth);
    final base = math.max(0, lo - _cornerPeers), top = math.min(n - 1, hi + _cornerPeers);
    final turns = Float64List(top - base + 1);
    for (var i = base; i <= top; i++) {
      turns[i - base] = _turn(i);
    }
    final corner = Uint8List(hi - lo + 1);
    for (var i = lo; i <= hi; i++) {
      if (_corner(i, turns, base)) corner[i - lo] = 1;
    }
    final k = _Knots(b - a + 1);
    for (var i = a; i <= b; i++) {
      final p = pts[i];
      final isCorner = corner[i - lo] == 1;
      var x = p.x, y = p.y;
      if (!isCorner) {
        final h = math.min(_smooth, math.min(i, n - 1 - i));
        // 많이 도는 곳일수록 덜 섞는다 (굽이가 둥글어지지 않게): 35° 까지는 그대로, 65° 부터는 섞지 않는다
        final calm = (1 - (turns[i - base] - 0.6) / 0.55).clamp(0.0, 1.0);
        var sum = 1.0;
        for (var j = 1; j <= h && calm > 0; j++) {
          final u = pts[i - j], v = pts[i + j];
          final d = math.max(_d(u, p), _d(v, p)) / _smoothReach;
          if (d > 2.2) break;
          final w = math.exp(-d * d) * 0.5 * calm;
          x += (u.x + v.x) * w;
          y += (u.y + v.y) * w;
          sum += 2 * w;
          if (corner[i - j - lo] == 1 || corner[i + j - lo] == 1) break; // 모서리 너머와는 섞지 않는다
        }
        x /= sum;
        y /= sum;
      }
      final must = i % _block == 0 || i == n - 1;
      final r = _radius(i);
      if (k.length > 0) {
        final q = k.length - 1;
        final dx = x - k.x[q], dy = y - k.y[q];
        final d2 = dx * dx + dy * dy;
        final least = (r * 0.3).clamp(0.15, 1.0);
        if (!must && !isCorner && d2 < least * least) continue;
        // 양 끝에 바짝 붙은 마디는 끝의 방향을 흐트러뜨린다 (끝이 혹처럼 보인다)
        final near = 0.7 * r * r;
        if (k.at[q] == 0 && !must && !isCorner && d2 < near) continue;
        if (i == n - 1) {
          while (k.length > 1 && !k.keep[k.length - 1] && _far2(k, x, y) < near) {
            k.length--;
          }
        } else if (d2 < least * least * 0.25 && !k.keep[q] && k.length > 1) {
          k.length--; // 꼭 남길 마디 바로 앞의 마디도
        }
      }
      k.add(i, x, y, r, isCorner, must || isCorner);
    }
    return k;
  }

  static double _far2(_Knots k, double x, double y) {
    final dx = x - k.x[k.length - 1], dy = y - k.y[k.length - 1];
    return dx * dx + dy * dy;
  }
}

/// 솎은 마디들.
class _Knots {
  _Knots(int cap)
      : x = Float64List(cap),
        y = Float64List(cap),
        r = Float64List(cap),
        at = Int32List(cap),
        corner = List<bool>.filled(cap, false),
        keep = List<bool>.filled(cap, false);
  final Float64List x, y, r;
  final Int32List at;
  final List<bool> corner, keep;
  int length = 0;

  // 접선 (들어오는 쪽·나가는 쪽)
  late final Float64List inX = Float64List(x.length), inY = Float64List(x.length);
  late final Float64List outX = Float64List(x.length), outY = Float64List(x.length);

  void add(int i, double px, double py, double pr, bool c, bool k) {
    final n = length++;
    at[n] = i;
    x[n] = px;
    y[n] = py;
    r[n] = pr;
    corner[n] = c;
    keep[n] = k;
  }

  void tangents() {
    double ux = 1, uy = 0, ul = 0; // 바로 앞 구간의 방향과 길이
    for (var i = 0; i < length; i++) {
      double vx = ux, vy = uy, vl = 0;
      if (i + 1 < length) {
        final dx = x[i + 1] - x[i], dy = y[i + 1] - y[i];
        vl = math.sqrt(dx * dx + dy * dy);
        if (vl > 1e-9) {
          vx = dx / vl;
          vy = dy / vl;
        }
      }
      if (i == 0) {
        ux = vx;
        uy = vy;
      }
      var ix = ux, iy = uy, ox = vx, oy = vy;
      if (!corner[i] && i > 0 && i + 1 < length && ul > 1e-9 && vl > 1e-9) {
        // 짧은 구간의 방향에 더 붙는다 (긴 구간이 짧은 구간을 부풀리지 않게)
        final p = math.sqrt(vl), q = math.sqrt(ul);
        final tx = ux * p + vx * q, ty = uy * p + vy * q;
        final l = math.sqrt(tx * tx + ty * ty);
        if (l > (p + q) * 0.2) {
          ix = ox = tx / l;
          iy = oy = ty / l;
        }
      }
      inX[i] = ix;
      inY[i] = iy;
      outX[i] = ox;
      outY[i] = oy;
      ux = vx;
      uy = vy;
      ul = vl;
    }
    _skippedCorners();
  }

  /// 구간마다 두 조절점까지의 거리 (0 = 아직 안 정함 → [handles]).
  late final Float64List _h0 = Float64List(x.length), _h1 = Float64List(x.length);

  double _bend(int i) {
    if (i <= 0 || i >= length - 1) return 0;
    final ax = x[i] - x[i - 1], ay = y[i] - y[i - 1], bx = x[i + 1] - x[i], by = y[i + 1] - y[i];
    return math.atan2(ax * by - ay * bx, ax * bx + ay * by);
  }

  /// 빨리 꺾으면 점이 모서리를 건너뛰어 두 점에 반씩 꺾인 모양이 된다. 곧게 와서 두 점에서만 꺾이고 다시
  /// 곧게 가면 (원처럼 고르게 도는 것이 아니면) 두 직선이 만나는 쪽으로 채워, ㄱ·ㄹ 이 둥글어지지 않게 한다.
  void _skippedCorners() {
    for (var i = 1; i + 2 < length; i++) {
      if (corner[i] || corner[i + 1]) continue;
      final b = _bend(i), c = _bend(i + 1), sum = b + c;
      if (b * c <= 0 || b.abs() < 0.3 || c.abs() < 0.3 || sum.abs() < 0.9 || sum.abs() > 2.3) continue;
      if (math.max(_bend(i - 1).abs(), _bend(i + 2).abs()) > 0.15 * sum.abs()) continue;
      final dx = x[i + 1] - x[i], dy = y[i + 1] - y[i];
      final l = math.sqrt(dx * dx + dy * dy);
      if (l < 1) continue;
      void aim(int k, int from, int to) {
        final ux = x[to] - x[from], uy = y[to] - y[from], ul = math.sqrt(ux * ux + uy * uy);
        inX[k] = outX[k] = ux / ul;
        inY[k] = outY[k] = uy / ul;
      }

      aim(i, i - 1, i);
      aim(i + 1, i + 1, i + 2);
      // 두 직선이 만나는 점까지의 거리
      final k = l / math.sin(sum.abs());
      _h0[i] = math.min(1.3 * l, 0.8 * k * math.sin(c.abs()));
      _h1[i] = math.min(1.3 * l, 0.8 * k * math.sin(b.abs()));
    }
  }

  /// 마디 i → i+1 의 두 조절점까지 거리. 아주 긴 구간은 곧게 편다 (다각형의 변·고속 직선이 휘지 않게).
  (double, double) handles(int i) {
    if (_h0[i] > 0) return (_h0[i], _h1[i]);
    final dx = x[i + 1] - x[i], dy = y[i + 1] - y[i];
    final l = math.sqrt(dx * dx + dy * dy);
    final h = l / 3 * (l > 30 ? (30 / l) * (30 / l) : 1);
    return (h, h);
  }
}

/// 굵기가 변하는 띠를 [out] 에 쌓는다. 완만한 곳은 양옆 선을 이은 띠 하나로, 띠가 접힐 만큼 급히 도는 곳은
/// 조각과 원으로 잇는다. 모두 같은 방향으로 감아서 겹쳐도 구멍이 나지 않는다.
class _Ribbon {
  _Ribbon(this.out);
  final Path out;
  final List<Offset> _left = [], _right = [];
  double _x = 0, _y = 0, _nx = 0, _ny = 0, _r = 0;

  void disc(double x, double y, double r) => out.addOval(Rect.fromCircle(center: Offset(x, y), radius: r));

  void _push(double x, double y, double nx, double ny, double r) {
    _left.add(Offset(x + nx * r, y + ny * r));
    _right.add(Offset(x - nx * r, y - ny * r));
    _x = x;
    _y = y;
    _nx = nx;
    _ny = ny;
    _r = r;
  }

  /// (tx, ty) = 가는 방향 (길이 1).
  void start(double x, double y, double tx, double ty, double r) {
    flush();
    _push(x, y, -ty, tx, r);
  }

  void to(double x, double y, double tx, double ty, double r) {
    final nx = -ty, ny = tx;
    final dx = x - _x, dy = y - _y;
    final s = math.sqrt(dx * dx + dy * dy);
    if (s < 1e-9) return;
    final turn = math.atan2(_nx * ny - _ny * nx, _nx * nx + _ny * ny).abs();
    if (turn < 0.6 && turn * math.max(_r, r) < s * 0.9) {
      _push(x, y, nx, ny, r);
      return;
    }
    final px = _x, py = _y, pr = _r;
    flush();
    disc(px, py, pr);
    final cx = -dy / s, cy = dx / s;
    out.addPolygon([
      Offset(px - cx * pr, py - cy * pr),
      Offset(x - cx * r, y - cy * r),
      Offset(x + cx * r, y + cy * r),
      Offset(px + cx * pr, py + cy * pr),
    ], true);
    disc(x, y, r);
    _push(x, y, nx, ny, r);
  }

  /// 모서리: 둥근 이음을 놓고 새 방향으로.
  void bend(double tx, double ty) {
    final x = _x, y = _y, r = _r;
    flush();
    disc(x, y, r);
    _push(x, y, -ty, tx, r);
  }

  void flush() {
    if (_left.length > 1) out.addPolygon([..._right, ..._left.reversed], true);
    _left.clear();
    _right.clear();
  }
}

class StrokeRenderer {
  StrokeRenderer._();

  static final Paint _fill = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  static final Paint _hl = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  static final Expando<_Live> _live = Expando<_Live>('liveInk');

  /// 그리는 중인 획의 점을 통째로 바꿨을 때 (도형 맞추기) 쌓아 둔 모양을 버린다.
  static void resetLive(InkStroke s) => _live[s] = null;

  // ---------------- 연필 결 ----------------
  static ImageShader? _grain;
  static Future<void>? _grainLoading;
  static bool get grainReady => _grain != null;

  /// 연필 결 무늬를 만든다 (처음 한 번). 끝나기 전에는 결 없이 옅게 그린다.
  static Future<void> loadGrain() => _grainLoading ??= _makeGrain();

  static Future<void> _makeGrain() async {
    const n = 128;
    final rand = math.Random(7);
    final base = Float64List(n * n);
    for (var i = 0; i < base.length; i++) {
      base[i] = rand.nextDouble();
    }
    double at(int x, int y) => base[(y % n) * n + x % n];
    final px = Uint8List(n * n * 4);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // 종이 결: 이웃과 섞은 큰 알갱이 + 잔 알갱이
        final soft = (at(x, y) * 2 + at(x + 1, y) + at(x, y + 1) + at(x + n - 1, y) + at(x, y + n - 1)) / 6;
        final v = ((soft - 0.5) * 2.6 + 0.5).clamp(0.0, 1.0) * 0.75 + at(x + 40, y + 17) * 0.25;
        final a = ((0.34 + 0.62 * v) * 255).round().clamp(0, 255);
        final i = (y * n + x) * 4;
        px[i] = px[i + 1] = px[i + 2] = px[i + 3] = a; // 흰색 × 알파 (미리 곱한 값)
      }
    }
    final done = Completer<Image>();
    decodeImageFromPixels(px, n, n, PixelFormat.rgba8888, done.complete);
    final img = await done.future;
    const s = 0.62; // 알갱이 하나의 크기 (종이 단위)
    _grain = ImageShader(img, TileMode.repeated, TileMode.repeated,
        Float64List.fromList([s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
        filterQuality: FilterQuality.low);
  }

  static void _inkPaint(InkStroke s, Color color) {
    _fill
      ..shader = null
      ..colorFilter = null
      ..color = color;
    if (s.pen != PenKind.pencil) return;
    final g = _grain;
    if (g == null) {
      unawaited(loadGrain());
      _fill.color = color.withValues(alpha: color.a * 0.66);
    } else {
      _fill
        ..shader = g
        ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn);
    }
  }

  /// Paint every stroke: highlighters first (under), then pens.
  static void paintAll(Canvas canvas, Iterable<InkStroke> strokes, {Rect? cull, Set<String>? dimmed}) {
    for (final s in strokes) {
      if (s.tool != InkTool.highlighter) continue;
      if (cull != null && !cull.overlaps(s.bounds)) continue;
      paint(canvas, s, dim: dimmed?.contains(s.id) ?? false);
    }
    for (final s in strokes) {
      if (s.tool == InkTool.highlighter) continue;
      if (cull != null && !cull.overlaps(s.bounds)) continue;
      paint(canvas, s, dim: dimmed?.contains(s.id) ?? false);
    }
  }

  /// [live]: the stroke is still growing (its geometry is not cached as final).
  /// [predicted]: where the pen will probably be a moment from now — drawn as a short thinning
  /// tail so the line keeps up with the pen tip (replaced by the real points as they arrive).
  static void paint(Canvas canvas, InkStroke s, {bool dim = false, bool live = false, Offset? predicted}) {
    if (s.points.isEmpty) return;
    var color = Color(s.color);
    if (dim) color = color.withValues(alpha: color.a * 0.35);

    if (s.tool == InkTool.highlighter) {
      if (s.points.length == 1) {
        _fill
          ..shader = null
          ..colorFilter = null
          ..color = color;
        canvas.drawCircle(s.points.first.offset, s.width / 2, _fill);
        return;
      }
      var g = live ? null : s.renderCache as _Geometry?;
      if (g == null) {
        g = _Geometry(_centreLine(s));
        if (!live) s.renderCache = g;
      }
      _hl
        ..color = color
        ..strokeWidth = s.width;
      canvas.drawPath(g.path, _hl);
      return;
    }

    _inkPaint(s, color);
    if (!live) {
      var g = s.renderCache as _Geometry?;
      if (g == null) {
        final ink = _Ink(s.points, s.width, s.pen, _Track()..extend(s.points));
        final out = Path();
        _emit(ink, 0, ink.n - 1, out);
        g = _Geometry(out);
        s.renderCache = g;
      }
      canvas.drawPath(g.path, _fill);
      return;
    }

    // ── 그리는 중 ──
    var c = _live[s];
    if (c == null || !c.track.follows(s.points)) c = _live[s] = _Live();
    final wasUniform = c.track.uniform;
    c.track.extend(s.points);
    if (wasUniform && !c.track.uniform && c.upTo > 0) {
      c = _live[s] = _Live()..track.extend(s.points); // 고른 획인 줄 알았는데 아니었다
    }
    final ink = _Ink(s.points, s.width, s.pen, c.track);
    final nib = ink.nib;
    // 여기까지는 점이 더 와도 바뀌지 않는다
    if (ink.total >= math.max(2 * s.width, math.max(nib.startLen, nib.endLen) * s.width / 0.4)) {
      final arc = c.track.arc, settled = ink.total - nib.endLen * s.width;
      var f = c.upTo;
      while (f + _block + _around + _look < ink.n && arc[f + _block + _around] <= settled) {
        f += _block;
      }
      if (f > c.upTo) {
        _emit(ink, c.upTo, f, c.frozen);
        c.upTo = f;
      }
    }
    final tail = Path();
    final tip = _emit(ink, c.upTo, ink.n - 1, tail);
    if (predicted != null && ink.n >= 2) {
      final last = s.points.last;
      final d = predicted - last.offset, l = d.distance;
      if (l > 0.3) {
        final nx = -d.dy / l, ny = d.dx / l, end = tip * 0.4;
        tail.addPolygon([
          Offset(last.x - nx * tip, last.y - ny * tip),
          Offset(predicted.dx - nx * end, predicted.dy - ny * end),
          Offset(predicted.dx + nx * end, predicted.dy + ny * end),
          Offset(last.x + nx * tip, last.y + ny * tip),
        ], true);
        tail.addOval(Rect.fromCircle(center: predicted, radius: end));
      }
    }
    if (color.a < 1 || s.pen == PenKind.pencil) {
      // 비치는 잉크는 한 번에 칠한다 (겹친 이음새가 진해지지 않게)
      if (c.upTo > 0) tail.addPath(c.frozen, Offset.zero);
    } else if (c.upTo > 0) {
      canvas.drawPath(c.frozen, _fill);
    }
    canvas.drawPath(tail, _fill);
  }

  /// 점 [from]..[to] 사이의 모양을 [out] 에 더하고 끝 마디의 반지름을 돌려준다.
  static double _emit(_Ink ink, int from, int to, Path out) {
    final rib = _Ribbon(out);
    if (ink.n == 1) {
      final p = ink.pts.first, r = nibRadius(ink.pen, ink.width, p.p);
      rib.disc(p.x, p.y, r);
      return r;
    }
    final k = ink.knots(math.max(0, from - _around), math.min(ink.n - 1, to + _around))..tangents();
    var last = 0.0;
    var open = false;
    for (var i = 0; i < k.length && k.at[i] <= to; i++) {
      if (k.at[i] < from) continue;
      last = k.r[i];
      if (!open) {
        rib.disc(k.x[i], k.y[i], k.r[i]);
        rib.start(k.x[i], k.y[i], k.outX[i], k.outY[i], k.r[i]);
        open = true;
      } else {
        _curveTo(rib, k, i - 1);
        if (k.at[i] < to && (k.inX[i] != k.outX[i] || k.inY[i] != k.outY[i])) rib.bend(k.outX[i], k.outY[i]);
      }
    }
    rib.flush();
    if (to == ink.n - 1) rib.disc(k.x[k.length - 1], k.y[k.length - 1], last);
    return last;
  }

  /// 마디 i → i+1.
  static void _curveTo(_Ribbon rib, _Knots k, int i) {
    final j = i + 1;
    final x0 = k.x[i], y0 = k.y[i], x3 = k.x[j], y3 = k.y[j];
    final t0x = k.outX[i], t0y = k.outY[i], t1x = k.inX[j], t1y = k.inY[j];
    final dx = x3 - x0, dy = y3 - y0;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-9) return;
    final bend = math.atan2(t0x * dy - t0y * dx, t0x * dx + t0y * dy).abs() +
        math.atan2(t1x * dy - t1y * dx, t1x * dx + t1y * dy).abs();
    final steps = bend < 0.01 ? 1 : math.sqrt(len * bend / (8 * _flat)).ceil().clamp(1, 16);
    if (steps > 1) {
      final (h, g) = k.handles(i);
      final x1 = x0 + t0x * h, y1 = y0 + t0y * h, x2 = x3 - t1x * g, y2 = y3 - t1y * g;
      for (var q = 1; q < steps; q++) {
        final t = q / steps, u = 1 - t;
        final a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
        final gx = u * u * (x1 - x0) + 2 * u * t * (x2 - x1) + t * t * (x3 - x2);
        final gy = u * u * (y1 - y0) + 2 * u * t * (y2 - y1) + t * t * (y3 - y2);
        final gl = math.sqrt(gx * gx + gy * gy);
        if (gl < 1e-9) continue;
        rib.to(a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3, gx / gl, gy / gl,
            k.r[i] + (k.r[j] - k.r[i]) * t);
      }
    }
    rib.to(x3, y3, t1x, t1y, k.r[j]);
  }

  static Path _centreLine(InkStroke s) {
    final ink = _Ink(s.points, s.width, PenKind.felt, _Track()..extend(s.points));
    final k = ink.knots(0, ink.n - 1)..tangents();
    final line = Path()..moveTo(k.x[0], k.y[0]);
    for (var i = 0; i + 1 < k.length; i++) {
      final (h, g) = k.handles(i);
      line.cubicTo(k.x[i] + k.outX[i] * h, k.y[i] + k.outY[i] * h, k.x[i + 1] - k.inX[i + 1] * g,
          k.y[i + 1] - k.inY[i + 1] * g, k.x[i + 1], k.y[i + 1]);
    }
    return line;
  }

  /// 그려지는 가운데 선과 반지름을 촘촘히 (시험에서 모양을 재는 데 쓴다).
  @visibleForTesting
  static List<(Offset, double)> trace(InkStroke s) {
    final ink = _Ink(s.points, s.width, s.pen, _Track()..extend(s.points));
    final k = ink.knots(0, ink.n - 1)..tangents();
    final out = [(Offset(k.x[0], k.y[0]), k.r[0])];
    for (var i = 0; i + 1 < k.length; i++) {
      final (h, g) = k.handles(i);
      final p0 = Offset(k.x[i], k.y[i]), p3 = Offset(k.x[i + 1], k.y[i + 1]);
      final p1 = p0 + Offset(k.outX[i], k.outY[i]) * h, p2 = p3 - Offset(k.inX[i + 1], k.inY[i + 1]) * g;
      for (var q = 1; q <= 8; q++) {
        final t = q / 8, u = 1 - t;
        out.add((p0 * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + p3 * (t * t * t),
            k.r[i] + (k.r[i + 1] - k.r[i]) * t));
      }
    }
    return out;
  }
}
