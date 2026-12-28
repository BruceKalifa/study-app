import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app/theme.dart';
import '../services/pencil.dart';
import '../widgets/page_turn.dart';
import 'ink_controller.dart';
import 'ink_model.dart';
import 'stroke_renderer.dart';

/// 흰 지면 위의 종이: 테두리·그림자 없이, 모눈은 왼쪽으로 갈수록 옅어져 [fadeStart] 에서 사라진다
/// (문제와 풀이 공간 사이에 선이 보이지 않게). 좌표는 종이 좌표(너비 [kPageWidth]).
class PaperLook {
  const PaperLook({required this.fadeStart, required this.fadeEnd, this.color = AppColors.surface, this.grid = AppColors.line});
  final double fadeStart, fadeEnd;
  final Color color;
  final Color grid;

  @override
  bool operator ==(Object other) =>
      other is PaperLook &&
      other.fadeStart == fadeStart &&
      other.fadeEnd == fadeEnd &&
      other.color == color &&
      other.grid == grid;

  @override
  int get hashCode => Object.hash(fadeStart, fadeEnd, color, grid);
}

/// A zoomable, pannable sheet of paper you can write on.
///
/// Input model (GoodNotes / Samsung Notes style):
/// * S Pen / stylus draws with the current tool.
/// * S Pen side button held (or eraser tip) → temporary eraser; release → back to the pen.
/// * One finger pans; at the page edge a sideways push turns to the next / previous page ([InkCanvas.onTurn]). Two fingers pinch-zoom (unless "finger draws" is on).
/// * Two-finger tap = undo, three-finger tap = redo.
/// * Palm rejection: touches are ignored while the stylus is down or hovering.
class InkCanvas extends StatefulWidget {
  const InkCanvas({
    super.key,
    required this.controller,
    this.underlay,
    this.interactive = true,
    this.readOnly = false,
    this.paper,
    this.paperColor,
    this.onStylusDown,
    this.onTapPage,
    this.minZoom = 0.6,
    this.maxZoom = 4,
    this.initialZoom = 1,
    this.returnButton = false,
    this.look,
    this.buttonAt,
    this.onTurn,
    this.canTurn,
    this.peek,
    this.spine = false,
  });

  final InkController controller;

  /// Content laid out at the top of the page in page coordinates (width 1000).
  final Widget? underlay;

  /// Allow pan / zoom gestures.
  final bool interactive;
  final bool readOnly;
  final PaperStyle? paper;
  final Color? paperColor;

  final VoidCallback? onStylusDown;

  /// A quick tap (pen or finger) at a page position. Return true to consume it:
  /// a pen tap then leaves no dot on the page (used to pick 객관식 choices).
  final bool Function(Offset pagePos, bool stylus)? onTapPage;
  final double minZoom, maxZoom;

  /// 처음 보이는 배율 (1 = 종이 너비가 화면 너비). 세로 화면에서 문제 단만 화면에 꽉 차게 보여 주고
  /// 풀이 공간(오른쪽 단)은 옆으로 넘겨서 보게 할 때 1 보다 크게 둔다. 바뀌면 처음 자리(왼쪽 위)로 돌아간다.
  final double initialZoom;

  /// 문제에서 한 화면 넘게 내려가면 "문제로" 돌아오는 버튼을 띄운다 (풀이 공간이 아래로 길어졌을 때).
  final bool returnButton;

  /// 정하면 [paperColor] 대신 이 모양으로 그린다 (풀이 화면). 없으면 예전 그대로.
  final PaperLook? look;

  /// 종이 위 이 자리에 누르는 글자(채점 · 후보 …)가 있나. 있으면 조금 느리게 눌러도 [onTapPage] 로 보내고,
  /// 지우개·올가미를 쥔 펜으로 눌러도 필기를 건드리지 않는다.
  final bool Function(Offset pagePos)? buttonAt;

  /// 손가락으로 옆으로 밀어 넘기기: 1 = 다음(왼쪽으로 밀기), -1 = 이전. 종이가 손을 따라오고, 충분히 밀면 부른다.
  /// 종이가 화면보다 넓으면(확대, 폰 세로) 그쪽 끝에 닿은 채로 시작한 손짓만 넘긴다.
  /// 넘긴 뒤에는 새 [controller] 를 주면 새 종이가 반대쪽에서 들어온다.
  final void Function(int dir)? onTurn;

  /// 그쪽으로 넘길 것이 있나. 없으면 조금 끌려오다 제자리로 돌아간다.
  final bool Function(int dir)? canTurn;

  /// 책장을 넘기는 동안 밑에 비치는 그쪽 종이의 내용 (종이 좌표, 너비 1000, 처음 배율·왼쪽 위부터).
  /// 보기만 하는 그림이라 필기도 함께 그려 줄 수 있다. null 이면 빈 종이가 비친다.
  final Widget? Function(BuildContext context, int dir)? peek;

  /// 두 쪽 펼침: 책장이 종이 가운데(책등)를 축으로 넘어간다.
  final bool spine;

  /// [ms] (epoch) 뒤로 펜이 화면에 닿은 적이 있나.
  static bool penUsedSince(int ms) => InkCanvasState._lastStylusContact > ms;

  /// True while the pen is writing (or just lifted): touches elsewhere are probably the palm.
  static bool get penBusy =>
      DateTime.now().millisecondsSinceEpoch - InkCanvasState._lastStylusContact < 450;

  @override
  State<InkCanvas> createState() => InkCanvasState();
}

class _Ptr {
  final PointerDeviceKind kind;
  Offset start;
  Offset last;
  final int downAt;
  _Ptr(this.kind, this.start, this.downAt) : last = start;
}

/// 손가락 하나의 손짓이 넘기기인지: 아직 모름 · 넘기는 중 · 아님(종이 옮기기).
enum _Swipe { unknown, turning, no }

class InkCanvasState extends State<InkCanvas> with TickerProviderStateMixin {
  InkController get c => widget.controller;

  late double _zoom = widget.initialZoom;
  Offset _offset = Offset.zero; // screen px
  Size _viewport = Size.zero;

  final Map<int, _Ptr> _touches = {};
  final Set<int> _ignored = {}; // pointers judged to be a palm / resting hand
  int? _drawPointer;
  bool _drawIsStylus = false;
  bool _drawIsEraser = false;
  Offset _drawLast = Offset.zero;
  Offset _drawStart = Offset.zero;
  int _drawDownAt = 0;
  double _drawTravel = 0;

  // 펜 버튼(지우개 끝)으로 지우다 뗀 때와 자리 — 직후의 튐을 가려낸다
  int _eraserUpAt = 0;
  Offset _eraserUpPos = Offset.zero;
  bool _maybeBounce = false;

  // Palm-rejection state is shared by every canvas on screen (page + answer pad):
  // a palm resting on the answer pad must be rejected while the pen writes on the page.
  static int _lastStylusContact = 0;
  static int _lastHover = 0;
  static Offset? _penGlobal;
  static bool _stylusSeen = false;

  // pinch/pan state
  double _gestureStartZoom = 1;
  double _gestureStartDist = 1;
  Offset _gestureStartFocal = Offset.zero;
  Offset _gestureStartOffset = Offset.zero;
  bool _multiTouchMoved = false;
  bool _tapEligible = true;
  int _maxTouchesInGesture = 0;
  int _gestureStartedAt = 0;

  // fling (velocity in px per ms)
  late final Ticker _ticker;
  Offset _velocity = Offset.zero;
  Duration _lastFlingTick = Duration.zero;
  final List<(int, Offset)> _panTrail = [];

  // 옆으로 밀어 넘기기
  late final TurnMotion _turn;
  @visibleForTesting
  TurnMotion get motion => _turn;
  final _live = GlobalKey(); // 지금 종이
  _Swipe _swipe = _Swipe.unknown;
  double _pullBase = 0, _pullFrom = 0;
  final List<(int, double)> _turnTrail = [];
  bool _atLeft = true, _atRight = true; // 손짓을 시작할 때 종이의 그쪽 끝이 보였나

  double get _fit => _viewport.width <= 0 ? 1 : _viewport.width / kPageWidth;
  double get scale => _fit * _zoom;
  double get zoom => _zoom;

  /// 넘기는 중인가: 책장을 붙잡고 있거나, 넘어가는 중이거나, 새 종이를 기다리는 동안.
  bool get turning => switch (_turn.phase) {
        TurnPhase.held || TurnPhase.moving || TurnPhase.waiting => true,
        TurnPhase.idle || TurnPhase.covering => false,
      };

  Offset toPage(Offset local) => (local - _offset) / scale;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onFling);
    _turn = TurnMotion(vsync: this, onTurn: (d) => widget.onTurn?.call(d));
    c.addListener(_onController);
    Pencil.taps.addListener(_onPencilTap);
    // 연필 결이 준비되면 그 전에 그린 연필 획을 다시 그린다
    if (!StrokeRenderer.grainReady) {
      StrokeRenderer.loadGrain().then((_) {
        if (mounted) c.committed.value++;
      });
    }
  }

  @override
  void didUpdateWidget(covariant InkCanvas old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      if (_turn.phase == TurnPhase.waiting) {
        _arrived();
      } else if (_turn.busy) {
        // 넘어가는 사이에 버튼으로 먼저 바뀌었으면 그 손짓은 여기서 끝난다 (두 장 넘어가지 않게)
        _dropTurn();
        _zoom = widget.initialZoom;
        _offset = Offset.zero;
        _clamp();
      }
    }
    if (old.initialZoom != widget.initialZoom) {
      _zoom = widget.initialZoom;
      _offset = Offset.zero;
    }
  }

  @override
  void dispose() {
    c.removeListener(_onController);
    Pencil.taps.removeListener(_onPencilTap);
    _ticker.dispose();
    _turn.dispose();
    super.dispose();
  }

  /// 애플펜슬 두 번 톡 치기: 지우개 ↔ 쓰던 도구. 가려진 화면의 캔버스는 그대로 둔다.
  InkTool _beforeEraser = InkTool.pen;
  void _onPencilTap() {
    if (widget.readOnly || _drawPointer != null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (c.tool != InkTool.eraser) _beforeEraser = c.tool;
    c.tool = c.tool == InkTool.eraser ? _beforeEraser : InkTool.eraser;
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  // ---------------- public helpers ----------------
  void resetView() {
    _dropTurn();
    setState(() {
      _zoom = widget.initialZoom;
      _offset = Offset.zero;
    });
  }

  void scrollToTop() => setState(() => _offset = Offset(_offset.dx, 0));

  void setZoom(double z) {
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _zoomAround(center, z);
  }

  void _zoomAround(Offset focal, double z) {
    _dropTurn();
    z = z.clamp(widget.minZoom, widget.maxZoom);
    final pagePt = toPage(focal);
    setState(() {
      _zoom = z;
      _offset = focal - pagePt * scale;
      _clamp();
    });
  }

  /// [grow]: 손가락·휠로 종이 맨 아래를 넘겨 더 내리려 하면 종이를 아래로 늘려 준다 (풀이 공간이 모자랄 때).
  void _clamp({bool grow = false}) {
    final pageW = kPageWidth * scale;
    if (grow && c.autoExtend) {
      final limit = math.min(0.0, _viewport.height - c.pageHeight * scale - 80);
      if (_offset.dy < limit - 24) c.extendPage();
    }
    final pageH = c.pageHeight * scale;
    double dx;
    if (pageW <= _viewport.width) {
      dx = (_viewport.width - pageW) / 2;
    } else {
      dx = _offset.dx.clamp(_viewport.width - pageW, 0.0);
    }
    final minY = math.min(0.0, _viewport.height - pageH - 80);
    final dy = _offset.dy.clamp(minY, 0.0);
    _offset = Offset(dx, dy);
  }

  // ---------------- 옆으로 밀어 넘기기 ----------------
  /// 버튼으로 넘기기: 손으로 넘길 때와 같은 책장이 저절로 넘어가고, 끝나면 [InkCanvas.onTurn] 을 부른다.
  /// 그쪽에 넘길 것이 없거나 손·펜이 종이를 쓰는 중이면 아무것도 안 한다. 잇달아 부르면 앞의 것을 바로 마치고 이어서 넘긴다.
  Future<void> turn(int dir) async {
    bool can() =>
        mounted &&
        widget.onTurn != null &&
        _drawPointer == null &&
        _swipe != _Swipe.turning &&
        (widget.canTurn?.call(dir) ?? true);
    if (!can()) return;
    while (_turn.busy) {
      await _turn.clearWay();
      if (!can() || _turn.phase == TurnPhase.held) return;
    }
    _startTurn(dir, Offset(dir > 0 ? _viewport.width : 0, _viewport.height * .8));
    await _turn.glide();
  }

  void _startTurn(int dir, Offset at) {
    _ticker.stop();
    double? spine;
    if (widget.spine && (_zoom / widget.initialZoom - 1).abs() < .02) {
      final x = _offset.dx + kPageWidth / 2 * scale;
      if (x > _viewport.width * .25 && x < _viewport.width * .75) spine = x;
    }
    _turn.start(dir,
        x0: at.dx,
        width: _viewport.width,
        grip: at.dy / math.max(1, _viewport.height),
        spine: spine,
        real: widget.canTurn?.call(dir) ?? true,
        plain: MediaQuery.maybeDisableAnimationsOf(context) ?? false);
  }

  /// 넘기기 손짓인지 정한다. 가로로 뚜렷하게 밀었고, 그쪽 끝이 보이는 채로 시작했을 때만.
  void _judgeSwipe(Offset focal, List<Offset> pts) {
    final d = focal - _gestureStartFocal;
    if (_swipe != _Swipe.unknown || d.distance < 18) return;
    final spread = pts.length < 2 ? 1.0 : _spread(pts) / _gestureStartDist;
    final edge = d.dx < 0 ? _atRight : _atLeft;
    final turn = widget.onTurn != null && edge && d.dx.abs() > d.dy.abs() * 1.4 && spread > .88 && spread < 1.14;
    _swipe = turn ? _Swipe.turning : _Swipe.no;
    if (!turn) return;
    _startTurn(d.dx < 0 ? 1 : -1, _gestureStartFocal);
    _pullBase = 0;
    _pullFrom = focal.dx;
    _turnTrail.clear();
  }

  void _dragTurn(PointerEvent e, Offset focal) {
    _turnTrail.add((_ms(e) ?? _now, focal.dx));
    if (_turnTrail.length > 6) _turnTrail.removeAt(0);
    _turn.drag(_pullBase - _turn.dir * (focal.dx - _pullFrom), grip: focal.dy / math.max(1, _viewport.height));
  }

  void _endTurn(PointerEvent e, {required bool cancelled}) {
    _swipe = _Swipe.unknown;
    var speed = 0.0; // 넘기는 쪽으로, px/ms
    if (_turnTrail.length >= 2 && (_ms(e) ?? _now) - _turnTrail.last.$1 < 60) {
      final a = _turnTrail.first, b = _turnTrail.last;
      speed = -_turn.dir * (b.$2 - a.$2) / math.max(1, b.$1 - a.$1);
    }
    _turn.release(speed: speed, cancelled: cancelled);
  }

  /// 넘긴 뒤 새 종이가 왔다: 처음 배율·왼쪽 위에 놓고, 그려지면 덮어 둔 종이를 걷는다.
  void _arrived() {
    _zoom = widget.initialZoom;
    _offset = Offset.zero;
    _clamp();
    // 기다리는 사이에 짚은 손가락은 새 종이에서 이어진다
    if (_touches.isNotEmpty) _beginGesture();
    _turn.arrived(() => _live.currentContext != null && pageDrawn(_live.currentContext!));
  }

  /// 손짓 도중에 펜이 닿았다: 바로 제자리에.
  void _dropTurn() {
    if (_swipe == _Swipe.turning) _swipe = _Swipe.no;
    if (_turn.phase != TurnPhase.waiting) _turn.clear();
  }

  /// 그쪽 종이를 처음 배율로 왼쪽 위부터 놓는다 (넘기는 동안만 만든다).
  Widget _peekPaper(Widget? content) {
    final look = widget.look;
    final s = _fit * widget.initialZoom;
    final room = _viewport.height / s;
    final h = look != null ? room : math.min(c.pageHeight, room);
    return ClipRect(
      child: ColoredBox(
        color: look?.color ?? _desk,
        child: Stack(children: [
          Positioned(
            left: math.max(0, (_viewport.width - kPageWidth * s) / 2),
            top: 0,
            child: Transform.scale(
              scale: s,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: kPageWidth,
                height: h,
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(child: CustomPaint(painter: _paper)),
                  if (content != null) Positioned(left: 0, top: 0, width: kPageWidth, child: content),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  /// 종이 밖 바탕.
  static const _desk = AppColors.paperDeep;
  PaperPainter get _paper => PaperPainter(
        style: widget.paper ?? c.settings.paper,
        color: widget.paperColor ?? const Color(0xFFFFFDF8),
        look: widget.look,
      );

  // ---------------- pointer handling ----------------
  bool _isStylus(PointerDeviceKind k) => k == PointerDeviceKind.stylus || k == PointerDeviceKind.invertedStylus;

  /// S Pen side button (Android BUTTON_STYLUS_PRIMARY → kPrimaryStylusButton) or eraser tip.
  bool _wantsEraser(PointerEvent e) =>
      e.kind == PointerDeviceKind.invertedStylus ||
      (_isStylus(e.kind) && (e.buttons & (kPrimaryStylusButton | kSecondaryStylusButton)) != 0);

  /// 펜 이벤트가 실제로 생긴 시각 (프레임에 몰려 들어와도 간격이 맞다).
  int? _ms(PointerEvent e) {
    final v = e.timeStamp.inMicroseconds ~/ 1000;
    return v > 0 ? v : null; // 시각이 없는 이벤트(테스트 등)는 벽시계로
  }

  double _pressure(PointerEvent e) {
    if (!_isStylus(e.kind)) return kNoPressure;
    final lo = e.pressureMin, hi = e.pressureMax;
    if (hi > lo) return ((e.pressure - lo) / (hi - lo)).clamp(0.0, 1.0);
    return e.pressure.clamp(0.0, 1.0);
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  void _markPen(PointerEvent e) {
    _lastStylusContact = _now;
    _penGlobal = e.position;
    _stylusSeen = true;
  }

  /// A touch is treated as a palm if the pen just touched, if it lands near the hovering pen,
  /// or if the contact patch is large.
  bool _isPalm(PointerEvent e) {
    final now = _now;
    if (now - _lastStylusContact < 300) return true;
    final pen = _penGlobal;
    if (now - _lastHover < 600 && pen != null && (e.position - pen).distance < 320) return true;
    if (e.radiusMajor > 32) return true;
    return false;
  }

  void _resetGesture(int now) {
    _maxTouchesInGesture = 0;
    _multiTouchMoved = false;
    _tapEligible = true;
    _gestureStartedAt = now;
  }

  /// 종이 위 버튼을 누르고 있는 포인터 (지우개·올가미일 때는 그리지 않고 떼기를 기다린다).
  int? _buttonPointer;

  bool _onButton(Offset local) => widget.buttonAt?.call(toPage(local)) ?? false;

  bool _holdButton(PointerDownEvent e) {
    final drawsInk = c.tool == InkTool.pen || c.tool == InkTool.highlighter;
    if (drawsInk || widget.onTapPage == null || _wantsEraser(e) || !_onButton(e.localPosition)) return false;
    _buttonPointer = e.pointer;
    _drawStart = e.localPosition;
    return true;
  }

  void _onDown(PointerDownEvent e) {
    _ticker.stop();
    final now = _now;
    final isStylus = _isStylus(e.kind);
    final isMouse = e.kind == PointerDeviceKind.mouse;
    if (e.kind != PointerDeviceKind.touch || c.placing.value != null) {
      _dropTurn();
    } else if (_turn.phase == TurnPhase.moving && _touches.isEmpty && !_isPalm(e)) {
      if (_turn.finishing && _turn.q > .8) {
        _turn.land(); // 거의 다 넘어갔다: 마저 넘기고 이 손가락은 새 종이의 것
      } else {
        // 넘어가던 책장을 그 자리에서 붙잡는다
        _resetGesture(now);
        _maxTouchesInGesture = 1;
        _tapEligible = false;
        _touches[e.pointer] = _Ptr(e.kind, e.localPosition, now);
        _turn.grab();
        _swipe = _Swipe.turning;
        _beginGesture();
        return;
      }
    }
    if (_turn.phase == TurnPhase.waiting) {
      // 종이가 바뀌는 사이의 손길: 손가락으로 미는 것만 새 종이에서 이어 받는다
      if (e.kind != PointerDeviceKind.touch || c.settings.fingerDraws || _isPalm(e)) {
        _ignored.add(e.pointer);
        return;
      }
      _resetGesture(now);
      _multiTouchMoved = true; // 누르기로 치지 않는다
      _touches[e.pointer] = _Ptr(e.kind, e.localPosition, now);
      _beginGesture();
      return;
    }

    // 자리 고르기(함수 그래프 놓기) — 그리는 대신 누른 자리를 받는다
    final req = c.placing.value;
    if (req != null && _placePointer == null) {
      _placePointer = e.pointer;
      c.placePreview = c.placeRectAt(toPage(e.localPosition), req);
      c.activeTick.value++;
      return;
    }

    if (isStylus || isMouse) {
      if (isStylus) _markPen(e);
      if (widget.readOnly) return;
      if (_drawPointer != null) {
        if (_drawIsStylus) return;
        // a finger / palm stroke was running: the pen takes over
        c.pointerCancel();
        _ignored.add(_drawPointer!);
        _drawPointer = null;
      }
      // hands already resting on the screen must not pan while the pen writes
      _ignored.addAll(_touches.keys);
      _touches.clear();
      _dropTurn();
      if (_holdButton(e)) return;
      _startDraw(e, stylus: isStylus || isMouse);
      if (isStylus) widget.onStylusDown?.call();
      return;
    }

    if (e.kind != PointerDeviceKind.touch) return;
    if ((_drawPointer != null && _drawIsStylus) || _isPalm(e)) {
      _ignored.add(e.pointer);
      return;
    }
    final fingerDraw = c.settings.fingerDraws && !_stylusSeen && !widget.readOnly;
    if (fingerDraw && _drawPointer == null && _touches.isEmpty) {
      if (_holdButton(e)) return;
      _startDraw(e, stylus: false);
      return;
    }
    if (_drawPointer != null && !_drawIsStylus) {
      // a finger-drawing stroke becomes a pinch when a second finger lands
      c.pointerCancel();
      final p = _drawPointer!;
      _drawPointer = null;
      _resetGesture(now);
      _touches[p] = _Ptr(PointerDeviceKind.touch, _drawLast, now);
      _tapEligible = false;
    }
    if (_touches.isEmpty) {
      _resetGesture(now);
    } else if (now - _gestureStartedAt > 150) {
      _tapEligible = false; // fingers must land together for tap-undo
    }
    _touches[e.pointer] = _Ptr(e.kind, e.localPosition, now);
    _maxTouchesInGesture = math.max(_maxTouchesInGesture, _touches.length);
    _beginGesture();
  }

  // 자리 고르기
  int? _placePointer;

  /// 누른 채 움직이면 놓일 자리가 따라온다 (떼기 전에 고쳐 잡을 수 있게).
  bool _placeMove(PointerEvent e) {
    if (_placePointer != e.pointer) return false;
    final req = c.placing.value;
    if (req != null) {
      c.placePreview = c.placeRectAt(toPage(e.localPosition), req);
      c.activeTick.value++;
    }
    return true;
  }

  bool _placeUp(PointerEvent e, {required bool cancelled}) {
    if (_placePointer != e.pointer) return false;
    _placePointer = null;
    if (cancelled) {
      c.cancelPlacing();
      return true;
    }
    c.finishPlacing(toPage(e.localPosition));
    return true;
  }

  void _startDraw(PointerEvent e, {required bool stylus}) {
    c.viewScale = scale;
    _drawPointer = e.pointer;
    _drawIsStylus = stylus;
    _drawLast = e.localPosition;
    _drawStart = e.localPosition;
    _drawDownAt = _now;
    _drawTravel = 0;
    // 버튼으로 지우다 뗀 직후 같은 자리에 다시 닿은 것: 바로 이어지면 튄 것이라 계속 지우개,
    // 조금 뒤면 일단 쓰게 두고 짧은 점으로 끝나면 버린다 (_onUp).
    final gap = _drawDownAt - _eraserUpAt;
    final near = _isStylus(e.kind) && (e.localPosition - _eraserUpPos).distance < 24;
    _maybeBounce = near && gap < 200;
    _drawIsEraser = _wantsEraser(e) || (near && gap < 60);
    c.pointerDown(toPage(e.localPosition), _pressure(e), forceEraser: _drawIsEraser, timeMs: _ms(e));
  }

  void _beginGesture() {
    final pts = _touches.values.map((t) => t.last).toList();
    if (pts.isEmpty) return;
    if (_swipe == _Swipe.turning) {
      _pullBase = _turn.pull;
      _turnTrail.clear();
    } else {
      _swipe = _Swipe.unknown;
      final over = _viewport.width - kPageWidth * scale; // 0 이상이면 종이가 화면에 다 들어온다
      _atLeft = over >= -.5 || _offset.dx >= -.5;
      _atRight = over >= -.5 || _offset.dx <= over + .5;
    }
    _gestureStartZoom = _zoom;
    _gestureStartOffset = _offset;
    _gestureStartFocal = _centroid(pts);
    _pullFrom = _gestureStartFocal.dx;
    _gestureStartDist = pts.length >= 2 ? _spread(pts) : 1;
    _panTrail.clear();
  }

  Offset _centroid(List<Offset> pts) {
    var x = 0.0, y = 0.0;
    for (final p in pts) {
      x += p.dx;
      y += p.dy;
    }
    return Offset(x / pts.length, y / pts.length);
  }

  double _spread(List<Offset> pts) {
    final ctr = _centroid(pts);
    var d = 0.0;
    for (final p in pts) {
      d += (p - ctr).distance;
    }
    return math.max(1, d / pts.length);
  }

  void _onMove(PointerMoveEvent e) {
    if (_ignored.contains(e.pointer)) return;
    if (e.pointer == _buttonPointer || _placeMove(e)) return;
    if (e.pointer == _drawPointer) {
      if (_isStylus(e.kind)) _markPen(e);
      _drawTravel = math.max(_drawTravel, (e.localPosition - _drawStart).distance);
      _drawLast = e.localPosition;
      final pos = toPage(e.localPosition);
      // 한 번 지우개가 되면 펜을 뗄 때까지 지우개다. 손은 버튼을 먼저 놓고 펜을 떼므로,
      // 그 사이의 움직임이 글씨로 남지 않게 한다.
      if (!_drawIsEraser && _wantsEraser(e)) {
        _drawIsEraser = true;
        c.switchGestureTool(pos, _pressure(e), eraser: true);
      } else {
        c.pointerMove(pos, _pressure(e), timeMs: _ms(e));
      }
      return;
    }
    final t = _touches[e.pointer];
    if (t == null) return;
    t.last = e.localPosition;
    if ((t.last - t.start).distance > 14) _multiTouchMoved = true;
    if (!widget.interactive || _turn.phase == TurnPhase.waiting) return;
    if (_drawPointer != null && _drawIsStylus) return; // never move the page under the pen
    final pts = _touches.values.map((t) => t.last).toList();
    final focal = _centroid(pts);
    _judgeSwipe(focal, pts);
    if (_swipe == _Swipe.turning) {
      _dragTurn(e, focal);
      return;
    }
    setState(() {
      if (pts.length >= 2) {
        final z = (_gestureStartZoom * _spread(pts) / _gestureStartDist).clamp(widget.minZoom, widget.maxZoom);
        // keep the page point under the starting focal under the current focal
        final startScale = _fit * _gestureStartZoom;
        final pagePt = (_gestureStartFocal - _gestureStartOffset) / startScale;
        _zoom = z;
        _offset = focal - pagePt * scale;
      } else {
        _offset = _gestureStartOffset + (focal - _gestureStartFocal);
      }
      _clamp(grow: pts.length < 2);
    });
    _panTrail.add((_now, focal));
    if (_panTrail.length > 6) _panTrail.removeAt(0);
  }

  void _onUp(PointerEvent e, {bool cancelled = false}) {
    if (_ignored.remove(e.pointer)) return;
    if (_placeUp(e, cancelled: cancelled)) return;
    if (e.pointer == _buttonPointer) {
      _buttonPointer = null;
      if (!cancelled && (e.localPosition - _drawStart).distance < 14) {
        widget.onTapPage?.call(toPage(_drawStart), _isStylus(e.kind) || e.kind == PointerDeviceKind.mouse);
      }
      return;
    }
    if (e.pointer == _drawPointer) {
      if (_isStylus(e.kind)) _markPen(e);
      _drawPointer = null;
      if (_drawIsEraser) {
        _eraserUpAt = _now;
        _eraserUpPos = e.localPosition;
      }
      if (cancelled) {
        c.pointerCancel();
      } else if (!_drawIsEraser && _maybeBounce && _now - _drawDownAt < 100 && _drawTravel < 6) {
        c.pointerCancel(); // 지우고 떼면서 튄 점
      } else if (!_drawIsEraser &&
          widget.onTapPage != null &&
          (c.tool == InkTool.pen || c.tool == InkTool.highlighter) &&
          _now - _drawDownAt < (_onButton(_drawStart) ? 900 : 280) &&
          _drawTravel < 9 &&
          widget.onTapPage!(toPage(_drawStart), _drawIsStylus)) {
        c.pointerCancel(); // the tap selected something: no dot
      } else {
        c.pointerUp(pos: toPage(e.localPosition), timeMs: _ms(e));
      }
      return;
    }
    final t = _touches.remove(e.pointer);
    if (t == null) return;
    if (_touches.isEmpty && _swipe == _Swipe.turning) {
      _endTurn(e, cancelled: cancelled);
    } else if (_touches.isEmpty) {
      final now = _now;
      final quick = now - _gestureStartedAt < 320;
      final penDuring = _lastStylusContact >= _gestureStartedAt;
      final cleanTap = !cancelled && quick && !penDuring && !_multiTouchMoved;
      final slowPress = !cancelled &&
          !penDuring &&
          !_multiTouchMoved &&
          now - _gestureStartedAt < 900 &&
          _maxTouchesInGesture == 1 &&
          _onButton(t.start);
      if ((cleanTap || slowPress) && _maxTouchesInGesture == 1 && widget.onTapPage != null) {
        widget.onTapPage!(toPage(t.start), false);
      } else if (cleanTap &&
          _tapEligible &&
          (_maxTouchesInGesture == 2 || _maxTouchesInGesture == 3) &&
          c.settings.twoFingerUndo &&
          !widget.readOnly) {
        if (_maxTouchesInGesture == 2) {
          c.undo();
          _toast('실행 취소');
        } else {
          c.redo();
          _toast('다시 실행');
        }
      } else if (_maxTouchesInGesture == 1 && _panTrail.length >= 2 && widget.interactive) {
        final a = _panTrail.first, b = _panTrail.last;
        if (now - b.$1 < 60) {
          final dt = math.max(1, b.$1 - a.$1);
          _velocity = (b.$2 - a.$2) / dt.toDouble(); // px per ms
          if (_velocity.distance > 0.15) {
            _lastFlingTick = Duration.zero;
            _ticker.start();
          }
        }
      }
    } else {
      _beginGesture();
    }
  }

  void _onFling(Duration elapsed) {
    final dtMs = (elapsed - _lastFlingTick).inMicroseconds / 1000.0;
    _lastFlingTick = elapsed;
    if (dtMs <= 0) return;
    _velocity = _velocity * math.exp(-dtMs / 325);
    if (_velocity.distance < 0.02) {
      _ticker.stop();
      return;
    }
    setState(() {
      _offset += _velocity * dtMs;
      _clamp(grow: true);
    });
  }

  void _onHover(PointerHoverEvent e) {
    if (_isStylus(e.kind)) {
      _lastHover = _now;
      _penGlobal = e.position;
      _stylusSeen = true;
    }
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent && widget.interactive && !_turn.busy) {
      setState(() {
        _offset -= e.scrollDelta;
        _clamp(grow: true);
      });
    }
  }

  OverlayEntry? _toastEntry;
  void _toast(String msg) {
    _toastEntry?.remove();
    final flat = widget.look != null;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final entry = OverlayEntry(
      builder: (ctx) => Positioned(
        top: 90,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: flat
                  ? const BoxDecoration(color: AppColors.surface)
                  : BoxDecoration(
                      color: const Color(0xE61C2126),
                      borderRadius: BorderRadius.circular(20),
                    ),
              child: Text(msg,
                  style: TextStyle(
                      color: flat ? AppColors.accent : Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    _toastEntry = entry;
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (_toastEntry == entry) {
        entry.remove();
        _toastEntry = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return LayoutBuilder(builder: (context, box) {
      final newViewport = Size(box.maxWidth, box.maxHeight);
      if (newViewport != _viewport) {
        _viewport = newViewport;
        _dropTurn();
        _clamp();
      }
      final s = scale;
      c.viewScale = s; // 확대·축소·화면 크기가 바뀌면 늘 여기를 지난다
      final m = Matrix4.identity()
        ..setEntry(0, 0, s)
        ..setEntry(1, 1, s)
        ..setEntry(0, 3, _offset.dx)
        ..setEntry(1, 3, _offset.dy);
      final away = widget.returnButton && _offset.dy < -_viewport.height * 0.6;
      final canvas = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: (e) => _onUp(e),
        onPointerCancel: (e) => _onUp(e, cancelled: true),
        onPointerHover: _onHover,
        onPointerSignal: _onSignal,
        child: ClipRect(
          child: TurnStage(
            motion: _turn,
            paper: look?.color ?? AppColors.paper,
            peek: widget.peek,
            frame: _peekPaper,
            child: Stack(
              key: _live,
              children: [
                Positioned.fill(child: ColoredBox(color: look?.color ?? _desk)),
                Positioned(
                  left: 0,
                  top: 0,
                  child: Transform(
                    transform: m,
                    child: SizedBox(
                      width: kPageWidth,
                      height: c.pageHeight,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RepaintBoundary(child: CustomPaint(painter: _paper)),
                          ),
                          if (widget.underlay != null)
                            Positioned(
                                left: 0, top: 0, width: kPageWidth, child: RepaintBoundary(child: widget.underlay!)),
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(painter: CommittedInkPainter(c)),
                            ),
                          ),
                          Positioned.fill(
                            child: RepaintBoundary(child: CustomPaint(painter: ActiveInkPainter(c, s))),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!widget.returnButton) return canvas;
      return Stack(children: [
        Positioned.fill(child: canvas),
        Positioned(
          right: look == null ? 20 : 8,
          bottom: look == null ? 122 : 8,
          child: IgnorePointer(
            ignoring: !away,
            child: AnimatedOpacity(
              opacity: away ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Material(
                color: look?.color ?? const Color(0xFF1E2A4A),
                elevation: look == null ? 4 : 0,
                borderRadius: look == null ? BorderRadius.circular(26) : null,
                child: InkWell(
                  key: const Key('return-to-problem'),
                  borderRadius: look == null ? BorderRadius.circular(26) : null,
                  onTap: resetView,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.north_rounded, color: look == null ? Colors.white : AppColors.accent, size: 20),
                      const SizedBox(width: 8),
                      Text('문제로',
                          style: TextStyle(
                              color: look == null ? Colors.white : AppColors.accent,
                              fontWeight: FontWeight.w800,
                              fontSize: 15)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

class PaperPainter extends CustomPainter {
  PaperPainter({required this.style, required this.color, this.look});
  final PaperStyle style;
  final Color color;
  final PaperLook? look;

  /// [PaperLook] 으로 그리기: 가로줄은 왼쪽으로 옅어지고, 세로줄·점은 자리마다 옅기를 맞춘다.
  void _paintLook(Canvas canvas, Size size, PaperLook k) {
    canvas.drawRect(Offset.zero & size, Paint()..color = k.color);
    if (style == PaperStyle.blank) return;
    double strength(double x) {
      final t = ((x - k.fadeStart) / math.max(1, k.fadeEnd - k.fadeStart)).clamp(0.0, 1.0);
      return t * t * (3 - 2 * t);
    }

    const steps = 8;
    final across = Paint()
      ..strokeWidth = 0.9
      ..shader = LinearGradient(
        colors: [for (var i = 0; i <= steps; i++) k.grid.withValues(alpha: strength(k.fadeStart + (k.fadeEnd - k.fadeStart) * i / steps))],
        stops: [for (var i = 0; i <= steps; i++) i / steps],
      ).createShader(Rect.fromLTRB(k.fadeStart, 0, k.fadeEnd, 1));
    const gap = 36.0;
    if (style == PaperStyle.dots) {
      for (var x = gap; x < size.width; x += gap) {
        final a = strength(x);
        if (a <= 0) continue;
        final dot = Paint()..color = Color.lerp(k.color, AppColors.lineStrong, a)!;
        for (var y = gap; y < size.height; y += gap) {
          canvas.drawCircle(Offset(x, y), 1.4, dot);
        }
      }
      return;
    }
    final step = style == PaperStyle.grid ? gap / 1.5 : gap;
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(k.fadeStart, y), Offset(size.width, y), across);
    }
    if (style != PaperStyle.grid) return;
    for (var x = 0.0; x <= size.width; x += step) {
      final a = strength(x);
      if (a <= 0) continue;
      canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          Paint()
            ..strokeWidth = 0.9
            ..color = k.grid.withValues(alpha: a));
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = look;
    if (k != null) return _paintLook(canvas, size, k);
    final bg = Paint()..color = color;
    canvas.drawRect(Offset.zero & size, bg);
    // soft page shadow edges
    final edge = Paint()
      ..color = const Color(0x14000000)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, 0), Offset(0, size.height), edge);
    canvas.drawLine(Offset(size.width, 0), Offset(size.width, size.height), edge);

    const gap = 36.0;
    final line = Paint()
      ..color = const Color(0x1F3B6FE0)
      ..strokeWidth = 1;
    switch (style) {
      case PaperStyle.blank:
        break;
      case PaperStyle.lines:
        for (var y = gap * 3; y < size.height; y += gap) {
          canvas.drawLine(Offset(24, y), Offset(size.width - 24, y), line);
        }
        final margin = Paint()
          ..color = const Color(0x33E5484D)
          ..strokeWidth = 1.2;
        canvas.drawLine(const Offset(72, 0), Offset(72, size.height), margin);
        break;
      case PaperStyle.grid:
        final minor = Paint()
          ..color = const Color(0x143B6FE0)
          ..strokeWidth = 0.8;
        for (var y = 0.0; y < size.height; y += gap / 1.5) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), minor);
        }
        for (var x = 0.0; x <= size.width; x += gap / 1.5) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), minor);
        }
        break;
      case PaperStyle.dots:
        final dot = Paint()..color = const Color(0x333B6FE0);
        for (var y = gap; y < size.height; y += gap) {
          for (var x = gap; x < size.width; x += gap) {
            canvas.drawCircle(Offset(x, y), 1.4, dot);
          }
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant PaperPainter old) =>
      old.style != style || old.color != color || old.look != look;
}

class CommittedInkPainter extends CustomPainter {
  CommittedInkPainter(this.c) : super(repaint: c.committed);
  final InkController c;

  @override
  void paint(Canvas canvas, Size size) {
    final dragging = c.draggingSelection;
    if (dragging && c.selection.isNotEmpty) {
      StrokeRenderer.paintAll(canvas, c.strokes.where((s) => !c.selection.contains(s.id)));
    } else {
      StrokeRenderer.paintAll(canvas, c.strokes);
    }
  }

  @override
  bool shouldRepaint(covariant CommittedInkPainter old) => old.c != c;
}

class ActiveInkPainter extends CustomPainter {
  ActiveInkPainter(this.c, [this.scale = 1]) : super(repaint: Listenable.merge([c.activeTick, c.committed]));
  final InkController c;

  /// 종이 1 단위의 화면 크기 — 커서·올가미의 선 굵기와 점선 간격이 확대와 상관없이 같게.
  final double scale;

  static final Paint _lasso = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF2F6BFF);
  static final Paint _lassoFill = Paint()..color = const Color(0x142F6BFF);
  static final Paint _cursor = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0x99555555);
  static final Paint _cursorFill = Paint()..color = const Color(0x22FFFFFF);

  @override
  void paint(Canvas canvas, Size size) {
    final px = 1 / (scale <= 0 ? 1.0 : scale);
    _lasso.strokeWidth = 1.6 * px;
    _cursor.strokeWidth = 1.4 * px;
    final a = c.active;
    if (a != null) StrokeRenderer.paint(canvas, a, live: true, predicted: c.predicted);

    // selection (moving copy + bounds)
    if (c.selection.isNotEmpty) {
      if (c.draggingSelection) {
        canvas.save();
        canvas.translate(c.selectionOffset.dx, c.selectionOffset.dy);
        StrokeRenderer.paintAll(canvas, c.strokes.where((s) => c.selection.contains(s.id)));
        canvas.restore();
      }
      final b = c.selectionBounds;
      if (b != null) {
        final r = RRect.fromRectAndRadius(b.inflate(10 * px), Radius.circular(10 * px));
        canvas.drawRRect(r, _lassoFill);
        _dashedRRect(canvas, r, _lasso);
      }
    }

    final lp = c.lassoPath;
    if (lp != null && lp.length > 1) {
      final path = Path()..moveTo(lp.first.dx, lp.first.dy);
      for (final p in lp.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(Path.from(path)..close(), _lassoFill);
      _dashedPath(canvas, path, _lasso);
    }

    final ec = c.eraserCursor;
    if (ec != null) {
      canvas.drawCircle(ec, c.eraserRadius, _cursorFill);
      canvas.drawCircle(ec, c.eraserRadius, _cursor);
    }

    // 자리 고르기 — 끌고 있는 사각형
    final pp = c.placePreview;
    if (pp != null && pp.width.abs() > 1 && pp.height.abs() > 1) {
      final r = RRect.fromRectAndRadius(pp, const Radius.circular(8));
      canvas.drawRRect(r, _lassoFill);
      _dashedRRect(canvas, r, _lasso);
    }
  }

  void _dashedRRect(Canvas canvas, RRect r, Paint p) => _dashedPath(canvas, Path()..addRRect(r), p);

  void _dashedPath(Canvas canvas, Path path, Paint p) {
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      final px = 1 / (scale <= 0 ? 1.0 : scale);
      while (d < metric.length) {
        final seg = metric.extractPath(d, math.min(d + 8 * px, metric.length));
        canvas.drawPath(seg, p);
        d += 14 * px;
      }
    }
  }

  @override
  bool shouldRepaint(covariant ActiveInkPainter old) => old.c != c || old.scale != scale;
}
