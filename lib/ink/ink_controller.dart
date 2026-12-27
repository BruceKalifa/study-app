import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'ink_model.dart';
import 'note_paper.dart' show insertByStart;
import 'shape_snap.dart';
import 'stroke_renderer.dart';

/// Receives ink changes for live sharing (implemented by LiveSync).
abstract class InkSyncSink {
  void strokeBegin(InkStroke s);
  void strokePoints(String id, List<InkPoint> pts);
  void strokeEnd(String id);
  void erase(List<String> ids);
  void restore(List<InkStroke> all);
  void clear();
}

enum EraserMode { stroke, area }

enum PaperStyle { blank, lines, grid, dots }

/// User-adjustable ink preferences (persisted by AppState).
class InkSettings {
  PenKind penKind;
  int penColor;

  /// 펜 종류마다 마지막으로 쓴 굵기 (종이 단위). [penWidth] 는 이 가운데 지금 펜의 것.
  final Map<PenKind, double> penWidths;
  int highlighterColor;
  double highlighterWidth;
  EraserMode eraserMode;
  /// 지우개 지름. **화면 크기**(논리 픽셀)라서 확대해도 손에 보이는 크기가 같다.
  double eraserSize;
  static const double eraserMin = 8, eraserMax = 96;
  bool fingerDraws;
  bool pressure;
  bool holdToStraighten;

  /// 손으로 그린 원·삼각형·사각형 따위를 손을 떼면 반듯하게 맞춘다.
  bool shapeSnap;
  bool twoFingerUndo;
  PaperStyle paper;
  List<int> palette;

  /// 사용자가 만든 펜 색 (최근 것이 앞, 최대 [maxCustomColors]).
  List<int> customColors;
  static const int maxCustomColors = 12;

  static const Map<PenKind, double> defaultPenWidths = {
    PenKind.fountain: 3.2,
    PenKind.ballpoint: 2.4,
    PenKind.pencil: 2.8,
    PenKind.brush: 7,
    PenKind.felt: 5,
  };

  /// 지금 펜([penKind])의 굵기.
  double get penWidth => penWidths[penKind] ?? defaultPenWidths[penKind]!;
  set penWidth(double w) => penWidths[penKind] = w;

  /// 만든 색을 맨 앞에 둔다 (이미 있으면 앞으로 옮긴다).
  void addCustomColor(int color) =>
      customColors = [color, for (final c in customColors) if (c != color) c].take(maxCustomColors).toList();

  void removeCustomColor(int color) => customColors = [for (final c in customColors) if (c != color) c];

  InkSettings({
    this.penKind = PenKind.fountain,
    this.penColor = 0xFF1B2A4A,
    double? penWidth,
    Map<PenKind, double>? penWidths,
    this.highlighterColor = 0x66FFD54A,
    this.highlighterWidth = 22,
    this.eraserMode = EraserMode.stroke,
    this.eraserSize = 22,
    this.fingerDraws = false,
    this.pressure = true,
    this.holdToStraighten = true,
    this.shapeSnap = true,
    this.twoFingerUndo = true,
    this.paper = PaperStyle.grid,
    List<int>? palette,
    List<int>? customColors,
  })  : palette = palette ?? List<int>.of(defaultPalette),
        customColors = customColors ?? <int>[],
        penWidths = {...defaultPenWidths, ...?penWidths, if (penWidth != null) penKind: penWidth};

  static const List<int> defaultPalette = [
    0xFF1B2A4A, // ink navy
    0xFF111111, // black
    0xFF2F6BFF, // blue
    0xFFE5484D, // red
    0xFF16A34A, // green
    0xFF8B5CF6, // violet
    0xFFF97316, // orange
    0xFFC98A00, // amber
    0xFFD6488F, // pink
    0xFF0E8A9C, // teal
    0xFF8A5A3B, // brown
    0xFF6B7280, // grey
  ];

  /// 색을 늘리기 전의 기본 색 — 저장된 설정이 이대로면 고친 적이 없는 것이라 새 기본 색으로 바꾼다.
  static const List<int> _oldPalette = [0xFF1B2A4A, 0xFF111111, 0xFF2F6BFF, 0xFFE5484D, 0xFF16A34A, 0xFF8B5CF6, 0xFFF97316];

  static const List<int> highlighterPalette = [
    0x66FFD54A,
    0x5539E39B,
    0x55FF7AB6,
    0x5560A5FA,
    0x55FB923C,
    0x55A78BFA,
    0x5522D3EE,
    0x55F87171,
    0x669CA3AF,
  ];

  Map<String, dynamic> toJson() => {
        'penKind': penKind.name,
        'penColor': penColor,
        'penWidth': penWidth,
        'penWidths': {for (final e in penWidths.entries) e.key.name: e.value},
        'highlighterColor': highlighterColor,
        'highlighterWidth': highlighterWidth,
        'eraserMode': eraserMode.name,
        'eraserSize': eraserSize,
        'fingerDraws': fingerDraws,
        'pressure': pressure,
        'holdToStraighten': holdToStraighten,
        'shapeSnap': shapeSnap,
        'twoFingerUndo': twoFingerUndo,
        'paper': paper.name,
        'palette': palette,
        'customColors': customColors,
      };

  static InkSettings fromJson(Map<String, dynamic> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    double d(Object? v, double f) => v is num ? v.toDouble() : f;
    int i(Object? v, int f) => v is num ? v.toInt() : f;
    bool b(Object? v, bool f) => v is bool ? v : f;
    List<int>? colors(Object? v) => v is List ? [for (final c in v) if (c is num) c.toInt()] : null;
    var pal = colors(j['palette']);
    if (pal != null && (pal.isEmpty || listEquals(pal, _oldPalette))) pal = null;
    final widths = <PenKind, double>{};
    if (j['penWidths'] case final Map m) {
      for (final k in PenKind.values) {
        if (m[k.name] case final num w when w > 0) widths[k] = w.toDouble();
      }
    }
    final kind = penKindOf(j['penKind']);
    return InkSettings(
      penKind: kind,
      penColor: i(j['penColor'], 0xFF1B2A4A),
      penWidth: widths[kind] ?? (j['penWidth'] is num ? d(j['penWidth'], 3.2) : null), // 예전 설정에는 굵기가 하나뿐
      penWidths: widths,
      highlighterColor: i(j['highlighterColor'], 0x66FFD54A),
      highlighterWidth: d(j['highlighterWidth'], 22),
      eraserMode: pick(EraserMode.values, j['eraserMode'], EraserMode.stroke),
      eraserSize: d(j['eraserSize'], 22).clamp(eraserMin, eraserMax).toDouble(),
      fingerDraws: b(j['fingerDraws'], false),
      pressure: b(j['pressure'], true),
      holdToStraighten: b(j['holdToStraighten'], true),
      shapeSnap: b(j['shapeSnap'], true),
      twoFingerUndo: b(j['twoFingerUndo'], true),
      paper: pick(PaperStyle.values, j['paper'], PaperStyle.grid),
      palette: pal,
      customColors: colors(j['customColors'])?.take(maxCustomColors).toList(),
    );
  }
}

/// Owns a page of ink and every editing operation on it.
/// All coordinates are page coordinates (width [kPageWidth]).
class InkController extends ChangeNotifier {
  InkController({InkDocument? document, InkSettings? settings, this.autoExtend = true})
      : settings = settings ?? InkSettings(),
        _strokes = List<InkStroke>.of(document?.strokes ?? const []),
        pageHeight = document?.pageHeight ?? 1400;

  InkSettings settings;
  final bool autoExtend;
  InkSyncSink? sink;

  List<InkStroke> _strokes;
  List<InkStroke> get strokes => _strokes;
  double pageHeight;

  InkTool _tool = InkTool.pen;
  InkTool get tool => _tool;
  set tool(InkTool t) {
    if (_tool == t) return;
    _tool = t;
    if (t != InkTool.lasso) {
      clearSelection(notify: false);
      activeTick.value++;
      committed.value++;
    }
    notifyListeners();
  }

  /// Bumps whenever committed strokes change (drives the committed layer).
  final ValueNotifier<int> committed = ValueNotifier<int>(0);

  /// Bumps for every live change (active stroke, lasso, cursor).
  final ValueNotifier<int> activeTick = ValueNotifier<int>(0);

  // ---------- active gesture state ----------
  InkStroke? active;
  InkTool? _gestureTool;
  InkTool? get gestureTool => _gestureTool;
  int _strokeStart = 0;
  List<Offset>? lassoPath;
  Offset? eraserCursor;
  /// 종이 1 단위가 화면에서 몇 픽셀인가 (캔버스가 확대·축소 때마다 알려 준다).
  double viewScale = 1;

  /// 지우개 반지름 (종이 단위). 확대하면 종이에서는 작아져 화면에서 같은 크기로 보인다.
  double get eraserRadius => settings.eraserSize / 2 / (viewScale <= 0 ? 1 : viewScale);

  // straighten / 멈추면 도형으로
  Timer? _holdTimer;
  bool _straightened = false;
  Offset? _holdAnchor;

  /// 펜을 멈춰서 맞춘 도형과, 맞춘 순간의 펜 자리 (펜을 떼지 않고 끌면 여기서부터 크기를 바꾼다).
  SnappedShape? _heldShape;
  Offset? _heldPen;
  List<InkPoint>? _heldOriginal;

  // 펜 이벤트 시각 (ms) — 획 안의 시간과 끝 예측에 쓴다
  int? _evStart;

  /// 펜 끝이 곧 갈 자리 (그리는 중인 획 끝에 짧게 이어 그려 지연을 숨긴다). 펜이 멈추면 사라진다.
  Offset? predicted;
  Timer? _predictTimer;

  // eraser gesture bookkeeping
  bool _eraseSnapshotTaken = false;
  Offset? _lastErasePos;

  // live point batching
  final List<InkPoint> _pendingLive = [];
  int _lastLiveFlush = 0;

  // ---------- selection ----------
  final Set<String> selection = <String>{};
  Offset selectionOffset = Offset.zero;
  bool _draggingSelection = false;
  bool get draggingSelection => _draggingSelection;
  Offset? _dragStart;

  Rect? get selectionBounds {
    if (selection.isEmpty) return null;
    Rect? r;
    for (final s in _strokes) {
      if (!selection.contains(s.id)) continue;
      r = r == null ? s.bounds : r.expandToInclude(s.bounds);
    }
    return r?.shift(selectionOffset);
  }

  // ---------- undo / redo (snapshot based; strokes are immutable once committed) ----------
  final List<List<InkStroke>> _undo = [];
  final List<List<InkStroke>> _redo = [];
  static const int _maxUndo = 120;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void _snapshot() {
    _undo.add(List<InkStroke>.of(_strokes));
    if (_undo.length > _maxUndo) _undo.removeAt(0);
    _redo.clear();
  }

  void _commitChanged() {
    committed.value++;
    notifyListeners();
  }

  void undo() {
    if (!canUndo || active != null) return;
    _redo.add(_strokes);
    _strokes = _undo.removeLast();
    clearSelection(notify: false);
    sink?.restore(_strokes);
    _commitChanged();
  }

  void redo() {
    if (!canRedo || active != null) return;
    _undo.add(_strokes);
    _strokes = _redo.removeLast();
    clearSelection(notify: false);
    sink?.restore(_strokes);
    _commitChanged();
  }

  void clearAll() {
    if (_strokes.isEmpty) return;
    _snapshot();
    _strokes = [];
    clearSelection(notify: false);
    sink?.clear();
    _commitChanged();
  }

  /// Replace the whole document (e.g. loading a saved attempt).
  void load(InkDocument doc) {
    _strokes = List<InkStroke>.of(doc.strokes);
    pageHeight = doc.pageHeight;
    _undo.clear();
    _redo.clear();
    clearSelection(notify: false);
    _commitChanged();
  }

  /// 다른 기기에서 온 획을 지금 종이에 합친다. 쓰고 있는 획과 고른 획은 건드리지 않고,
  /// 되돌리기 기록에도 똑같이 넣어서 되돌리기가 다른 기기의 필기를 지우거나 되살리지 않게 한다.
  void mergeRemote(List<InkStroke> put, Set<String> drop, {double? pageHeight}) {
    if (pageHeight != null && pageHeight > this.pageHeight) this.pageHeight = pageHeight;
    final here = {for (final s in _strokes) s.id};
    final byId = {for (final s in put) s.id: s};
    final fresh = [for (final s in put) if (!here.contains(s.id)) s];
    List<InkStroke> merge(List<InkStroke> l) {
      final ids = {for (final s in l) s.id};
      return insertByStart([for (final s in l) if (!drop.contains(s.id)) byId[s.id] ?? s],
          [for (final s in fresh) if (!ids.contains(s.id)) s]);
    }

    _strokes = merge(_strokes);
    for (final h in [_undo, _redo]) {
      for (var i = 0; i < h.length; i++) {
        h[i] = merge(h[i]);
      }
    }
    selection.removeAll(drop);
    sink?.restore(_strokes);
    activeTick.value++;
    _commitChanged();
  }

  InkDocument toDocument() => InkDocument(strokes: List<InkStroke>.of(_strokes), pageHeight: pageHeight);

  bool get isEmpty => _strokes.isEmpty;

  // =====================================================================
  // Pointer API (called by InkCanvas with page coordinates)
  // =====================================================================

  /// Starts a gesture. [forceEraser] = S Pen side button / eraser tip.
  void pointerDown(Offset pos, double pressure, {bool forceEraser = false, int? timeMs}) {
    _cancelHold();
    final t = forceEraser ? InkTool.eraser : _tool;

    // Selection dragging takes precedence when touching inside the selection.
    final sb = selectionBounds;
    if (!forceEraser && sb != null) {
      if (sb.inflate(12).contains(pos)) {
        _draggingSelection = true;
        _dragStart = pos;
        _gestureTool = InkTool.lasso;
        activeTick.value++;
        committed.value++;
        return;
      }
      clearSelection();
    }

    _gestureTool = t;
    switch (t) {
      case InkTool.pen:
      case InkTool.highlighter:
        _beginStroke(pos, pressure, t, timeMs);
        break;
      case InkTool.eraser:
        _eraseSnapshotTaken = false;
        _lastErasePos = pos;
        eraserCursor = pos;
        _eraseAt(pos);
        activeTick.value++;
        break;
      case InkTool.lasso:
        lassoPath = [pos];
        activeTick.value++;
        break;
    }
  }

  void pointerMove(Offset pos, double pressure, {int? timeMs}) {
    final g = _gestureTool;
    if (g == null) return;
    if (_draggingSelection) {
      selectionOffset = pos - (_dragStart ?? pos);
      activeTick.value++;
      return;
    }
    switch (g) {
      case InkTool.pen:
      case InkTool.highlighter:
        _extendStroke(pos, pressure, timeMs);
        break;
      case InkTool.eraser:
        final last = _lastErasePos ?? pos;
        final d = (pos - last).distance;
        final step = math.max(0.5, eraserRadius * 0.5);
        final n = (d / step).ceil().clamp(1, 120);
        for (var i = 1; i <= n; i++) {
          _eraseAt(Offset.lerp(last, pos, i / n)!);
        }
        _lastErasePos = pos;
        eraserCursor = pos;
        activeTick.value++;
        break;
      case InkTool.lasso:
        final lp = lassoPath;
        if (lp != null && (lp.isEmpty || (lp.last - pos).distance > 2)) {
          lp.add(pos);
          activeTick.value++;
        }
        break;
    }
  }

  /// [pos]: 펜을 뗀 자리. 마지막 움직임 뒤로 조금 더 갔으면 거기까지 잇는다 (획 끝이 짧아지지 않게).
  void pointerUp({Offset? pos, int? timeMs}) {
    final g = _gestureTool;
    final s = active;
    if (pos != null && s != null && !_straightened && s.points.length > 1 && !_draggingSelection) {
      final last = s.points.last;
      if ((pos - last.offset).distance * viewScale < 12) _extendStroke(pos, last.p, timeMs);
    }
    _cancelHold();
    _clearPrediction();
    _gestureTool = null;
    if (_draggingSelection) {
      _finishSelectionDrag();
      return;
    }
    if (g == null) return;
    switch (g) {
      case InkTool.pen:
      case InkTool.highlighter:
        _endStroke();
        break;
      case InkTool.eraser:
        eraserCursor = null;
        _lastErasePos = null;
        activeTick.value++;
        if (_eraseSnapshotTaken) _commitChanged();
        _eraseSnapshotTaken = false;
        break;
      case InkTool.lasso:
        _finishLasso();
        break;
    }
  }

  void pointerCancel() {
    _cancelHold();
    _clearPrediction();
    _heldShape = null;
    _heldOriginal = null;
    if (active != null) {
      sink?.erase([active!.id]);
      active = null;
    }
    _gestureTool = null;
    lassoPath = null;
    eraserCursor = null;
    _draggingSelection = false;
    selectionOffset = Offset.zero;
    activeTick.value++;
    if (_eraseSnapshotTaken) _commitChanged();
    _eraseSnapshotTaken = false;
  }

  /// Switch tool mid-gesture (S Pen button pressed/released while touching).
  void switchGestureTool(Offset pos, double pressure, {required bool eraser}) {
    final g = _gestureTool;
    if (g == null) return;
    final isEraser = g == InkTool.eraser;
    if (isEraser == eraser) return;
    final s = active;
    if (eraser && s != null && s.durationMs < 120 && s.bounds.longestSide - 2 * s.width < 6 / viewScale) {
      pointerCancel(); // 버튼 신호가 닿은 뒤에야 온 것 — 점을 남기지 않는다
    } else {
      pointerUp();
    }
    pointerDown(pos, pressure, forceEraser: eraser);
  }

  // ---------------- strokes ----------------
  void _beginStroke(Offset pos, double pressure, InkTool t, int? timeMs) {
    _strokeStart = DateTime.now().millisecondsSinceEpoch;
    _evStart = timeMs;
    _straightened = false;
    _heldShape = null;
    _heldOriginal = null;
    predicted = null;
    final s = InkStroke(
      id: newInkId(),
      tool: t,
      color: t == InkTool.highlighter ? settings.highlighterColor : settings.penColor,
      width: t == InkTool.highlighter ? settings.highlighterWidth : settings.penWidth,
      startedAt: _strokeStart,
      pen: t == InkTool.pen ? settings.penKind : PenKind.fountain,
      points: [InkPoint(pos.dx, pos.dy, _firstPressure(pressure, t), 0)],
    );
    active = s;
    _pendingLive.clear();
    _lastLiveFlush = _strokeStart;
    sink?.strokeBegin(s);
    _armHold(pos);
    activeTick.value++;
  }

  /// 필압을 모르는 입력(손가락·마우스)은 빠르기로 굵기를 흉내 낸다: 천천히 누르면 굵게, 빨리 그으면 가늘게.
  /// 필압을 끈 사람에게는 고른 굵기를 준다 (붓펜만은 붓처럼). null = 흉내 내지 않는다.
  double? _feel;

  double _firstPressure(double pressure, InkTool t) {
    final known = settings.pressure && pressure != kNoPressure;
    final kind = settings.penKind;
    final varies = kind == PenKind.brush || (settings.pressure && (kind == PenKind.fountain || kind == PenKind.pencil));
    _feel = !known && varies && t == InkTool.pen ? 0.46 : null;
    return _feel ?? (known ? pressure.clamp(0.0, 1.0) : kNoPressure);
  }

  double _nextPressure(double pressure, double moved, int dt) {
    final f = _feel;
    if (f == null) return settings.pressure ? pressure.clamp(0.0, 1.0) : kNoPressure;
    if (dt <= 0) return f;
    final v = moved * viewScale / dt; // 화면 픽셀 / ms
    final target = 0.70 - 0.40 * v / (v + 0.8);
    return _feel = f + (target - f) * (1 - math.exp(-dt / 28));
  }

  /// 점으로 남기는 가장 짧은 움직임 (종이 단위). 화면에서 약 0.3 픽셀 — 확대해서 쓰면 그만큼 촘촘히 받는다.
  double get _minMove => (0.3 / (viewScale <= 0 ? 1 : viewScale)).clamp(0.1, 0.35).toDouble();

  void _extendStroke(Offset pos, double pressure, int? timeMs) {
    final s = active;
    if (s == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_straightened) {
      _dragHeld(s, pos);
      return;
    }
    final last = s.points.last;
    final moved = (last.offset - pos).distance;
    if (moved < _minMove) return;
    final ev = _evStart;
    final t = timeMs != null && ev != null ? math.max(last.t, timeMs - ev) : now - _strokeStart;
    final pt = InkPoint(pos.dx, pos.dy, _nextPressure(pressure, moved, t - last.t), t);
    s.points.add(pt);
    if (s.tool == InkTool.pen) _predict(s);
    s.invalidate();
    _pendingLive.add(pt);
    if (now - _lastLiveFlush >= 50) _flushLive(now);
    if (_holdMoved(pos)) _armHold(pos);
    if (autoExtend && pos.dy > pageHeight - 260) extendPage();
    activeTick.value++;
  }

  // ---------------- 끝 예측 (지연 숨기기) ----------------
  // 곧게 가고 있을 때만, 화면 한두 프레임만큼만 앞을 그린다. 방향이 도는 중이거나 느려지는 중
  // (글씨의 꺾임·끝)에는 내다보지 않는다 — 틀린 꼬리가 튀었다 사라지면 획이 끌리는 것처럼 보인다.
  static const _predictAheadMs = 9.0;
  static const _predictMaxPx = 9.0; // 화면 픽셀
  static const _predictRunPx = 36.0; // 이만큼 곧게 온 뒤에만 (글씨의 짧은 획에서는 쓰지 않는다)

  void _predict(InkStroke s) {
    _clearPrediction();
    final pts = s.points;
    final last = pts.last;
    // 최근 ~8ms 의 속도와, 그 앞 ~10ms 의 속도
    int back(int from, int ms) {
      var i = from - 1;
      while (i > 0 && pts[from].t - pts[i].t < ms) {
        i--;
      }
      return i;
    }

    final n = pts.length;
    if (n < 3) return;
    // 한동안 곧게 온 뒤에만
    var c = n - 1;
    while (c > 0 && last.t - pts[c].t < 90 && (pts[c].offset - last.offset).distance * viewScale < _predictRunPx) {
      c--;
    }
    final run = last.offset - pts[c].offset, len = run.distance;
    if (len * viewScale < _predictRunPx) return;
    for (var i = c + 1; i < n - 1; i++) {
      final q = pts[i].offset - pts[c].offset;
      if ((q.dx * run.dy - q.dy * run.dx).abs() / len * viewScale > 1.2) return;
    }
    final a = back(n - 1, 8);
    if (a <= 0) return;
    final b = back(a, 10);
    final dt1 = last.t - pts[a].t, dt0 = pts[a].t - pts[b].t;
    if (dt1 <= 0 || dt0 <= 0 || dt1 > 14 || dt0 > 40) return; // 점이 성기면 (60Hz 손가락) 내다보지 않는다
    final v1 = (last.offset - pts[a].offset) / dt1.toDouble(), v0 = (pts[a].offset - pts[b].offset) / dt0.toDouble();
    final s1 = v1.distance, s0 = v0.distance;
    if (s1 * viewScale < 0.15 || s0 < 1e-6) return;
    final turn = math.atan2(v0.dx * v1.dy - v0.dy * v1.dx, v0.dx * v1.dx + v0.dy * v1.dy).abs();
    final straight = (1 - (turn - 0.10) / 0.25).clamp(0.0, 1.0); // 6° 까지는 곧은 것, 20° 부터는 도는 것
    final slowing = math.min(1.0, s1 / s0);
    var d = v1 * (_predictAheadMs * straight * slowing * slowing);
    final px = d.distance * viewScale;
    if (px < 0.8) return;
    if (px > _predictMaxPx) d = d * (_predictMaxPx / px);
    predicted = last.offset + d;
    // 펜이 멈추면 (새 점이 안 오면) 예측한 꼬리를 지운다
    _predictTimer = Timer(const Duration(milliseconds: 20), () {
      predicted = null;
      activeTick.value++;
    });
  }

  void _clearPrediction() {
    _predictTimer?.cancel();
    _predictTimer = null;
    predicted = null;
  }

  /// 풀이 공간이 모자랄 때 종이를 아래로 늘린다 (너무 길어지지 않게 상한을 둔다).
  void extendPage([double by = 800]) {
    if (pageHeight >= 24000) return;
    pageHeight += by;
    notifyListeners();
  }

  void _flushLive(int now) {
    final s = active;
    if (s == null || _pendingLive.isEmpty) return;
    sink?.strokePoints(s.id, List<InkPoint>.of(_pendingLive));
    _pendingLive.clear();
    _lastLiveFlush = now;
  }

  void _endStroke() {
    final s = active;
    if (s == null) return;
    _flushLive(DateTime.now().millisecondsSinceEpoch);
    active = null;
    s.invalidate();
    _snapshot();
    final changed = _straightened;
    // 도형은 손을 뗄 때 저절로 바꾸지 않는다 (삼성 노트·굿노트처럼 펜을 멈췄을 때만 — _straighten).
    // 글씨(0, 1, ㅁ …)가 도형으로 바뀌지 않게.
    final held = _heldShape;
    if (held != null && _heldOriginal != null) {
      _snappedOriginal = _heldOriginal;
      _snappedStrokeId = s.id;
      lastSnap.value = null; // 같은 도형을 잇달아 맞춰도 알림이 다시 뜨게
      lastSnap.value = held.kind;
    }
    _heldShape = null;
    _heldOriginal = null;
    _strokes = [..._strokes, s];
    if (changed) {
      sink?.erase([s.id]);
      sink?.strokeBegin(s);
    }
    sink?.strokeEnd(s.id);
    activeTick.value++;
    _commitChanged();
  }

  // ---------------- 자리 고르기 (함수 그래프 놓기) ----------------
  /// 자리를 고르는 중이면 캔버스가 그리는 대신 누른 자리를 받는다.
  final ValueNotifier<PlaceRequest?> placing = ValueNotifier<PlaceRequest?>(null);

  /// 손가락이 놓인 자리에 놓일 네모 (캔버스가 점선으로 미리 그린다).
  Rect? placePreview;

  void startPlacing(PlaceRequest r) {
    placing.value = r;
    placePreview = null;
    activeTick.value++;
  }

  void cancelPlacing() {
    if (placing.value == null) return;
    placing.value = null;
    placePreview = null;
    activeTick.value++;
  }

  /// 누른 자리를 가운데로 한 네모 — 종이 밖으로 나가면 안으로 밀어 넣는다.
  Rect placeRectAt(Offset center, PlaceRequest r) {
    final w = math.min(r.defaultSize.width, kPageWidth - 16);
    final h = math.min(r.defaultSize.height, math.max(40.0, pageHeight - 16));
    final left = (center.dx - w / 2).clamp(8.0, math.max(8.0, kPageWidth - w - 8)).toDouble();
    final top = (center.dy - h / 2).clamp(8.0, math.max(8.0, pageHeight - h - 8)).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  /// 캔버스가 부른다 — 누른 자리를 가운데로 [PlaceRequest.onPick] 을 부른다.
  void finishPlacing(Offset center) {
    final r = placing.value;
    final rect = r == null ? null : placeRectAt(center, r);
    placing.value = null;
    placePreview = null;
    activeTick.value++;
    if (r != null) r.onPick(rect!);
  }

  // ---------------- 도형 맞추기 ----------------
  /// 마지막으로 맞춘 도형 (화면이 "원으로 맞췄어요 · 되돌리기" 를 띄우는 데 쓴다).
  final ValueNotifier<ShapeKind?> lastSnap = ValueNotifier<ShapeKind?>(null);
  List<InkPoint>? _snappedOriginal;
  String? _snappedStrokeId;

  /// 방금 맞춘 도형을 손으로 그린 모양으로 되돌린다.
  void undoShapeSnap() {
    final id = _snappedStrokeId;
    final orig = _snappedOriginal;
    _snappedStrokeId = null;
    _snappedOriginal = null;
    lastSnap.value = null;
    if (id == null || orig == null) return;
    final i = _strokes.indexWhere((x) => x.id == id);
    if (i < 0) return;
    final s = _strokes[i];
    s.points
      ..clear()
      ..addAll(orig);
    s.invalidate();
    sink?.erase([s.id]);
    sink?.strokeBegin(s);
    sink?.strokeEnd(s.id);
    _commitChanged();
  }

  /// 만들어 둔 획들을 그대로 넣는다 (함수 그래프·좌표축). 한 번에 되돌릴 수 있다.
  void addStrokes(List<InkStroke> added) {
    if (added.isEmpty) return;
    _snapshot();
    _strokes = [..._strokes, ...added];
    for (final s in added) {
      sink?.strokeBegin(s);
      sink?.strokeEnd(s.id);
    }
    var bottom = pageHeight;
    for (final s in added) {
      bottom = math.max(bottom, s.bounds.bottom + 120);
    }
    if (autoExtend && bottom > pageHeight) pageHeight = bottom;
    _commitChanged();
    notifyListeners();
  }

  // hold-to-straighten
  /// 펜을 멈춘 채 손이 떨려도 되는 거리 (화면 픽셀).
  static const _holdSlop = 5.0;

  bool _holdMoved(Offset pos) {
    final a = _holdAnchor;
    return a == null || (pos - a).distance * viewScale > _holdSlop;
  }

  void _armHold(Offset pos) {
    _holdTimer?.cancel();
    _holdAnchor = pos;
    if (!settings.holdToStraighten) return;
    _holdTimer = Timer(const Duration(milliseconds: kHoldMs), () {
      if (_straighten(kHoldMs)) return;
      // 글씨만큼 작은 획은 더 오래 멈춰야 일부러 멈춘 것으로 본다
      _holdTimer = Timer(const Duration(milliseconds: kLongHoldMs - kHoldMs), () => _straighten(kLongHoldMs));
    });
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdAnchor = null;
  }

  /// 멈춘 획을 도형으로 맞춘다. 글씨이거나 애매하면 그대로 두고 false.
  bool _straighten(int heldMs) {
    final s = active;
    if (s == null || _straightened) return false;
    final snapped = snapHeld(s.points,
        viewScale: viewScale, heldMs: heldMs, shapes: settings.shapeSnap, writing: s.tool == InkTool.pen);
    if (snapped == null) return false;
    _clearPrediction();
    _heldOriginal = List<InkPoint>.of(s.points);
    _heldPen = s.points.last.offset;
    _heldShape = snapped;
    _straightened = true;
    _pendingLive.clear();
    _showHeld(s, snapped);
    return true;
  }

  /// 맞춘 뒤 펜을 떼지 않고 끌면 직선은 끝이 펜을 따라오고, 도형은 크기가 바뀐다.
  /// 펜을 떼며 살짝 흔들린 것은 무시한다.
  void _dragHeld(InkStroke s, Offset pos) {
    final shape = _heldShape, pen = _heldPen;
    if (shape == null || pen == null) return;
    final d = pos - pen;
    final far = d.distance * viewScale;
    if (far <= _holdSlop) return _showHeld(s, shape);
    final to = shape.kind == ShapeKind.line ? pos : pen + d * (1 - _holdSlop / far);
    _showHeld(s, shape.dragged(pen, to));
  }

  void _showHeld(InkStroke s, SnappedShape shape) {
    s.points
      ..clear()
      ..addAll(shape.ink);
    s.invalidate();
    StrokeRenderer.resetLive(s);
    activeTick.value++;
  }

  // ---------------- eraser ----------------
  void _ensureEraseSnapshot() {
    if (_eraseSnapshotTaken) return;
    _snapshot();
    _eraseSnapshotTaken = true;
  }

  bool _strokeHit(InkStroke s, Offset p, double r) {
    if (!s.bounds.inflate(r).contains(p)) return false;
    final pts = s.points;
    final rr = r + s.width / 2;
    if (pts.length == 1) return (pts.first.offset - p).distance <= rr;
    for (var i = 1; i < pts.length; i++) {
      if (distToSegment(p, pts[i - 1].offset, pts[i].offset) <= rr) return true;
    }
    return false;
  }

  void _eraseAt(Offset p) {
    final r = eraserRadius;
    if (settings.eraserMode == EraserMode.stroke) {
      final hit = <String>[];
      for (final s in _strokes) {
        if (_strokeHit(s, p, r)) hit.add(s.id);
      }
      if (hit.isEmpty) return;
      _ensureEraseSnapshot();
      _strokes = [for (final s in _strokes) if (!hit.contains(s.id)) s];
      sink?.erase(hit);
      committed.value++;
      return;
    }
    // area eraser: split strokes around the eraser disc
    var changed = false;
    final out = <InkStroke>[];
    for (final s in _strokes) {
      if (!_strokeHit(s, p, r)) {
        out.add(s);
        continue;
      }
      final pieces = _cutAround(s, p, r);
      if (pieces == null) {
        out.add(s);
        continue;
      }
      changed = true;
      sink?.erase([s.id]);
      for (final piece in pieces) {
        final ns = s.copyWith(id: newInkId(), points: piece);
        out.add(ns);
        sink?.strokeBegin(ns);
        sink?.strokeEnd(ns.id);
      }
    }
    if (!changed) return;
    _ensureEraseSnapshot();
    _strokes = out;
    committed.value++;
  }

  /// 지우개 원(가운데 [c], 반지름 [r])에 닿은 만큼 잘라 내고 남은 조각들 (닿지 않았으면 null).
  /// 원과 만나는 바로 그 자리에서 자르므로 자른 끝이 지우개 테두리에 맞닿는다.
  static List<List<InkPoint>>? _cutAround(InkStroke s, Offset c, double r) {
    final pts = s.points;
    double reach(InkPoint p) => r + nibRadius(s.pen, s.width, p.p);
    if (pts.length == 1) return (pts.first.offset - c).distance <= reach(pts.first) ? const [] : null;
    // 이미 테두리에서 잘린 끝에 지우개가 그대로 머물러 있으면 다시 자르지 않는다
    var touched = false;
    for (var i = 1; i < pts.length && !touched; i++) {
      touched = distToSegment(c, pts[i - 1].offset, pts[i].offset) < (reach(pts[i - 1]) + reach(pts[i])) / 2 - 0.05;
    }
    if (!touched) return null;
    final pieces = <List<InkPoint>>[];
    var cur = <InkPoint>[];
    var cut = false;
    InkPoint at(InkPoint a, InkPoint b, double f) => InkPoint(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f,
        a.p + (b.p - a.p) * f, math.max(1, a.t + ((b.t - a.t) * f).round())); // 시각이 0 이 아니면 잘린 처음
    void close(InkPoint end) {
      // 마지막 점을 두 번 적어 잘린 끝임을 남긴다 (InkStroke.isCutEnd)
      final last = cur.isEmpty ? null : cur.last;
      if (last == null || last.x != end.x || last.y != end.y) cur.add(end);
      cur.add(cur.last);
      var len = 0.0;
      for (var i = 1; i < cur.length; i++) {
        len += (cur[i].offset - cur[i - 1].offset).distance;
      }
      if (len > 0.5) pieces.add(cur); // 부스러기는 남기지 않는다
      cur = <InkPoint>[];
    }

    for (var i = 0; i < pts.length; i++) {
      final b = pts[i];
      if (i == 0) {
        if ((b.offset - c).distance > reach(b)) cur.add(b);
        continue;
      }
      final a = pts[i - 1];
      final rr = (reach(a) + reach(b)) / 2;
      // |a + f(b-a) - c| = rr 의 두 해
      final d = b.offset - a.offset, e = a.offset - c;
      final qa = d.distanceSquared, qb = e.dx * d.dx + e.dy * d.dy, qc = e.distanceSquared - rr * rr;
      final disc = qb * qb - qa * qc;
      if (qa < 1e-12 || disc <= 0) {
        if (qc > 0) {
          cur.add(b);
        } else {
          cut = true;
          if (cur.isNotEmpty) close(cur.last);
        }
        continue;
      }
      final root = math.sqrt(disc);
      final f0 = (-qb - root) / qa, f1 = (-qb + root) / qa; // [f0, f1] 이 지워진다
      if (f1 <= 0 || f0 >= 1) {
        cur.add(b);
        continue;
      }
      cut = true;
      if (f0 > 0) {
        close(at(a, b, f0));
      } else if (cur.isNotEmpty) {
        close(cur.last);
      }
      if (f1 < 1) cur.addAll([at(a, b, f1), b]);
    }
    if (!cut) return null;
    var len = 0.0;
    for (var i = 1; i < cur.length; i++) {
      len += (cur[i].offset - cur[i - 1].offset).distance;
    }
    if (len > 0.5) pieces.add(cur);
    return pieces;
  }

  // ---------------- lasso / selection ----------------
  void _finishLasso() {
    final poly = lassoPath;
    lassoPath = null;
    selection.clear();
    selectionOffset = Offset.zero;
    if (poly != null && poly.length > 4) {
      for (final s in _strokes) {
        if (s.points.isEmpty) continue;
        final b = s.bounds;
        // quick reject using polygon bounds
        var inside = 0;
        final stepN = math.max(1, s.points.length ~/ 24);
        var total = 0;
        for (var i = 0; i < s.points.length; i += stepN) {
          total++;
          if (pointInPolygon(s.points[i].offset, poly)) inside++;
        }
        if (total > 0 && inside / total >= 0.6) {
          selection.add(s.id);
        } else if (s.points.length == 1 && pointInPolygon(b.center, poly)) {
          selection.add(s.id);
        }
      }
    }
    activeTick.value++;
    _commitChanged();
  }

  void _finishSelectionDrag() {
    _draggingSelection = false;
    final d = selectionOffset;
    selectionOffset = Offset.zero;
    if (d.distance > 0.5) {
      _snapshot();
      _strokes = [
        for (final s in _strokes) selection.contains(s.id) ? s.translated(d.dx, d.dy) : s,
      ];
      if (autoExtend) {
        for (final s in _strokes) {
          if (selection.contains(s.id) && s.bounds.bottom > pageHeight - 200) {
            pageHeight = s.bounds.bottom + 600;
          }
        }
      }
      sink?.restore(_strokes);
    }
    activeTick.value++;
    _commitChanged();
  }

  void clearSelection({bool notify = true}) {
    if (selection.isEmpty && selectionOffset == Offset.zero) return;
    selection.clear();
    selectionOffset = Offset.zero;
    _draggingSelection = false;
    if (notify) {
      activeTick.value++;
      _commitChanged();
    }
  }

  void deleteSelection() {
    if (selection.isEmpty) return;
    _snapshot();
    final ids = selection.toList();
    _strokes = [for (final s in _strokes) if (!selection.contains(s.id)) s];
    selection.clear();
    sink?.erase(ids);
    activeTick.value++;
    _commitChanged();
  }

  void recolorSelection(int color) {
    if (selection.isEmpty) return;
    _snapshot();
    _strokes = [
      for (final s in _strokes)
        selection.contains(s.id) && s.tool == InkTool.pen ? s.copyWith(color: color) : s,
    ];
    sink?.restore(_strokes);
    _commitChanged();
  }

  void duplicateSelection() {
    if (selection.isEmpty) return;
    _snapshot();
    final copies = <InkStroke>[];
    for (final s in _strokes) {
      if (selection.contains(s.id)) {
        copies.add(s.translated(24, 24).copyWith(id: newInkId()));
      }
    }
    _strokes = [..._strokes, ...copies];
    selection
      ..clear()
      ..addAll(copies.map((e) => e.id));
    sink?.restore(_strokes);
    activeTick.value++;
    _commitChanged();
  }

  /// Ink recognition helpers: strokes inside [rect] (page coords).
  List<InkStroke> strokesIn(Rect rect) => [for (final s in _strokes) if (rect.overlaps(s.bounds)) s];

  void notifySettingsChanged() => notifyListeners();

  @override
  void dispose() {
    _holdTimer?.cancel();
    _predictTimer?.cancel();
    committed.dispose();
    activeTick.dispose();
    lastSnap.dispose();
    placing.dispose();
    super.dispose();
  }
}

/// 캔버스에서 자리를 고르는 요청 (함수 그래프를 놓을 자리).
class PlaceRequest {
  const PlaceRequest({required this.hint, required this.defaultSize, required this.onPick});

  /// 화면 위에 띄울 안내 ("그래프를 놓을 자리를 한 번 누르세요").
  final String hint;

  /// 누른 자리를 가운데로 놓을 크기.
  final Size defaultSize;
  final void Function(Rect rect) onPick;
}
