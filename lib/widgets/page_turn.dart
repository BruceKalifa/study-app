// 책장 넘기기 — 필기 판(InkCanvas)과 읽는 화면(PageTurner)이 함께 쓴다.
//
// [TurnMotion] 이 얼마나 넘어갔는지를 들고, [TurnStage] 가 그 값으로 그린다. 매 프레임 바뀌는 것은 자르는 선과
// 그림자뿐이고, 종이 위젯은 다시 만들지도 다시 놓지도 않는다.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../app/theme.dart';
import '../pdf/pdf_view.dart';

/// 쉼 · 손에 잡힘 · 놓여서 움직이는 중 · 다 넘어가 새 종이를 기다림 · 새 종이가 왔고 그려지기를 기다리며 걷히는 중
enum TurnPhase { idle, held, moving, waiting, covering }

/// 책장 한 장의 움직임. 듣는 이(notifyListeners)는 다시 그리기만 하면 된다.
class TurnMotion extends ChangeNotifier {
  TurnMotion({required TickerProvider vsync, required this.onTurn}) : _run = AnimationController.unbounded(vsync: vsync) {
    _run.addListener(_tick);
  }

  /// 다 넘어갔을 때.
  final void Function(int dir) onTurn;
  final AnimationController _run;

  /// 넘기기 하나를 시작하거나 끝낼 때마다 바뀐다 (비치는 종이를 만들고 버릴 때).
  final ValueNotifier<int> stage = ValueNotifier(0);

  TurnPhase _phase = TurnPhase.idle;
  TurnPhase get phase => _phase;
  bool get busy => _phase != TurnPhase.idle;

  int _dir = 1;
  int get dir => _dir;

  /// 0 = 그대로, 1 = 다 넘어감.
  double _q = 0;
  double get q => _q;

  /// 잡은 높이 (0 위 … 1 아래). 접힌 선이 이만큼 기운다.
  double _grip = .7;
  double get grip => _grip;

  /// 그쪽에 넘길 종이가 있나. 없으면 살짝 들리기만 한다.
  bool _real = true;
  bool get real => _real;

  /// 움직임 줄이기: 책장 없이 짧게 바뀐다.
  bool _plain = false;
  bool get plain => _plain;

  /// 책등의 가로 자리 (화면 px). null 이면 한 쪽.
  double? _spine;
  double? get spine => _spine;

  /// 새 종이가 그려질 때까지 위에 덮어 둔 종이의 짙기.
  double _cover = 1;
  double get cover => _cover;

  double _width = 1, _reach = 1;
  double _target = 0;
  bool _grabbed = false; // 넘어가던 것을 짚었고 아직 움직이지 않았다
  Timer? _late;
  Completer<void>? _landed, _arrival, _drawnYet;
  bool Function()? _drawn;
  int _frames = 0;

  bool get finishing => _phase == TurnPhase.moving && _target == 1;

  /// 절반 넘게 넘어갔다: 지금 짚으면 붙잡지 않고 마저 넘긴다 (빨리 연달아 미는 사람).
  bool get nearlyDone => finishing && _q > .5;

  /// 손가락이 [x0] 에서 [dir] 쪽으로 밀기 시작했다.
  void start(int dir,
      {required double x0, required double width, required double grip, double? spine, bool real = true, bool plain = false}) {
    _halt();
    _phase = TurnPhase.held;
    _dir = dir;
    _q = 0;
    _cover = 1;
    _grip = grip.clamp(0.0, 1.0);
    _real = real;
    _plain = plain;
    _spine = spine;
    _grabbed = false;
    _width = math.max(1, width);
    // 책장 끝이 손가락에 붙어 다니게: 종이 안쪽을 잡았으면 끝이 조금 빨리 따라와 만난다
    final room = math.max(1.0, dir > 0 ? x0 : _width - x0);
    _reach = spine != null
        ? _width / (_width / room).clamp(1.0, 1.6)
        : dir > 0
            ? 2 * _width / (_width / room).clamp(1.15, 1.9)
            : _width;
    stage.value++;
    notifyListeners();
  }

  static const _lift = .085; // 넘길 것이 없을 때 들리는 만큼
  double get _give => _width * .3;

  /// 넘기는 쪽으로 민 거리 (화면 px).
  double get pull => _real ? _q * _reach : -_give * math.log(math.max(1e-3, 1 - _q / _lift));

  void drag(double pull, {double? grip}) {
    if (_phase != TurnPhase.held) return;
    final p = math.max(0.0, pull);
    if ((p - this.pull).abs() > 6) _grabbed = false;
    if (_grabbed && (p - this.pull).abs() < 1) return;
    _q = _real ? math.min(1, p / _reach) : _lift * (1 - math.exp(-p / _give));
    if (grip != null) _grip = grip.clamp(0.0, 1.0);
    notifyListeners();
  }

  /// 넘어가던 책장을 그 자리에서 붙잡는다.
  void grab() {
    if (_phase != TurnPhase.moving) return;
    _phase = TurnPhase.held;
    _grabbed = true;
    _run.stop();
  }

  /// 손을 뗐다. [speed] 는 넘기는 쪽으로 px/ms.
  void release({double speed = 0, bool cancelled = false}) {
    if (_phase != TurnPhase.held) return;
    final p = pull;
    final bool go;
    if (!_real || cancelled) {
      go = false;
    } else if (_grabbed && speed.abs() < .2) {
      go = _target == 1; // 짚었다 그냥 놓으면 가던 대로
    } else {
      go = speed < -.3 ? false : p > _width * .22 || (speed > .45 && p > 24);
    }
    _settle(go ? 1 : 0, speed * 1000 / _reach);
  }

  void _settle(double to, double velocity) {
    _phase = TurnPhase.moving;
    _target = to;
    if (_plain) {
      if (to == 0) return clear();
      _q = _run.value = 0;
      _run.animateTo(to, duration: const Duration(milliseconds: 90));
      return;
    }
    _run.animateWith(_Settle(_q, to, velocity.clamp(-9.0, 9.0)));
  }

  /// 처음부터 끝까지 저절로 넘긴다 (버튼). 다 넘어가거나 그만두면 끝난다.
  Future<void> glide() {
    final done = _landed = Completer<void>();
    _phase = TurnPhase.moving;
    _target = 1;
    if (_plain) {
      _run.value = _q;
      _run.animateTo(1, duration: const Duration(milliseconds: 90));
    } else {
      _run.animateWith(_Settle(_q, 1, 0));
    }
    return done.future;
  }

  void _tick() {
    if (_phase == TurnPhase.moving) {
      _q = _run.value.clamp(0.0, 1.0);
      if (_target == 1 && _q >= .9996) return land();
      if (_target == 0 && _q <= .0004) return clear();
      notifyListeners();
    } else if (_phase == TurnPhase.covering) {
      if (_drawn != null) {
        // 새 종이가 실제로 그려졌나 (원본 PDF 는 조금 늦게 온다)
        if (++_frames < 3 || (_run.value < 1 && !_drawn!())) return;
        _drawn = null;
        _finish(_drawnYet);
        _run.value = 0;
        _run.animateTo(1, duration: const Duration(milliseconds: 110));
        return;
      }
      _cover = 1 - _run.value.clamp(0.0, 1.0);
      if (_cover <= .01) return clear();
      notifyListeners();
    }
  }

  void _finish(Completer<void>? c) {
    if (c != null && !c.isCompleted) c.complete();
  }

  /// 다 넘어갔다: 넘어온 종이를 위에 둔 채 새 종이를 기다린다.
  void land() {
    _run.stop();
    _phase = TurnPhase.waiting;
    _q = 1;
    _cover = 1;
    _arrival = Completer<void>();
    // 새 종이가 바로 안 오면(다른 화면으로 갔거나 불러오지 못했으면) 책장을 되돌린다
    _late = Timer(const Duration(milliseconds: 500), () {
      _finish(_arrival);
      _settle(0, 0);
    });
    notifyListeners();
    _finish(_landed);
    onTurn(_dir);
  }

  /// 새 종이가 왔다. [drawn] 이 참이 되면 덮어 둔 종이를 걷는다.
  void arrived(bool Function() drawn) {
    if (_phase != TurnPhase.waiting) return;
    _late?.cancel();
    _phase = TurnPhase.covering;
    _drawn = drawn;
    _drawnYet = Completer<void>();
    _frames = 0;
    _finish(_arrival);
    _run.value = 0;
    _run.animateTo(1, duration: const Duration(milliseconds: 700)); // 이만큼은 기다려 준다
  }

  void _halt() {
    _late?.cancel();
    _run.stop();
    _drawn = null;
    _finish(_landed);
    _finish(_arrival);
    _finish(_drawnYet);
  }

  /// 바로 제자리에.
  void clear() {
    if (_phase == TurnPhase.idle) return;
    _phase = TurnPhase.idle;
    _q = 0;
    _halt();
    stage.value++;
    notifyListeners();
  }

  /// 앞의 넘기기를 마저 끝내고 새 종이가 놓이기를 기다린다 (버튼을 잇달아 누를 때).
  Future<void> clearWay() async {
    if (_phase == TurnPhase.moving) _target == 1 ? land() : clear();
    if (_phase == TurnPhase.waiting) await _arrival!.future;
    if (_phase == TurnPhase.covering) {
      if (_drawn != null) await _drawnYet!.future;
      if (_phase == TurnPhase.covering) clear();
    }
  }

  @override
  void dispose() {
    _halt();
    _run.dispose();
    stage.dispose();
    super.dispose();
  }
}

/// 놓은 책장이 제자리로 가는 길. 손의 속도를 그대로 이어받아 힘이 서서히 실리고, 끝에서는 사뿐히 멎는다
/// (빠르기도 그 변화도 끊기지 않는 5차 곡선).
class _Settle extends Simulation {
  _Settle(this.from, this.to, double speed) {
    final d = to - from;
    var t = .24 + .28 * d.abs();
    if (d * speed > 0) t = math.min(t, 2 * d / speed); // 빠르게 튕겼으면 그만큼 빨리. 이보다 길면 지나쳤다 돌아온다
    _time = math.max(.09, t);
    // 아주 가까이에서 세게 튕긴 것은 지나치지 않게 줄인다
    _v = d < 0 ? (speed * _time).clamp(-2 * d.abs(), .3) : (speed * _time).clamp(-.3, 2 * d.abs());
  }
  final double from, to;
  late final double _time;

  /// 손을 뗀 바로 다음 장면부터 움직인다 (첫 틱은 0초라 그대로 두면 한 장 멈춘 것처럼 보인다).
  static const double _lead = 1 / 90;
  late final double _v;

  @override
  double x(double time) {
    final s = ((time + _lead) / _time).clamp(0.0, 1.0), d = to - from;
    return from + _v * s + s * s * s * ((10 * d - 6 * _v) + s * ((8 * _v - 15 * d) + s * (6 * d - 3 * _v)));
  }

  @override
  double dx(double time) {
    if (time + _lead >= _time) return 0;
    final s = math.max(0.0, (time + _lead) / _time), d = to - from;
    return (_v + s * s * (3 * (10 * d - 6 * _v) + s * (4 * (8 * _v - 15 * d) + s * 5 * (6 * d - 3 * _v)))) / _time;
  }

  @override
  bool isDone(double time) => time + _lead >= _time;
}

/// [context] 아래의 원본 PDF 가 모두 그려졌나.
bool pageDrawn(BuildContext context) {
  var ok = true;
  void look(Element e) {
    if (!ok) return;
    if (e.widget is PdfRegionView) {
      var has = false;
      void inside(Element x) {
        if (has) return;
        has = x.widget is RawImage || x.widget is Text;
        if (!has) x.visitChildElements(inside);
      }

      e.visitChildElements(inside);
      if (!has) ok = false;
      return;
    }
    e.visitChildElements(look);
  }

  context.visitChildElements(look);
  return ok;
}

/// 지금 종이([child])와 넘기는 동안만 만드는 그쪽 종이([peek])를 책장으로 그린다.
class TurnStage extends StatefulWidget {
  const TurnStage({
    super.key,
    required this.motion,
    required this.child,
    required this.frame,
    this.peek,
    this.paper = AppColors.paper,
  });

  final TurnMotion motion;
  final Widget child;

  /// 그쪽 종이의 내용. 한 번 넘기는 동안 한 번만 부른다 (null 이었으면 다시 만들어질 때 또 묻는다).
  final Widget? Function(BuildContext context, int dir)? peek;

  /// 내용을 화면만 한 종이에 놓는다. 내용이 null 이면 빈 종이.
  final Widget Function(Widget? content) frame;

  /// 종이 뒷면의 색.
  final Color paper;

  @override
  State<TurnStage> createState() => _TurnStageState();
}

class _TurnStageState extends State<TurnStage> {
  int _id = 0;
  Widget? _content, _framed;
  Timer? _again;
  final _box = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.motion.stage.addListener(_onStage);
  }

  @override
  void didUpdateWidget(TurnStage old) {
    super.didUpdateWidget(old);
    if (old.motion != widget.motion) {
      old.motion.stage.removeListener(_onStage);
      widget.motion.stage.addListener(_onStage);
    }
  }

  @override
  void dispose() {
    widget.motion.stage.removeListener(_onStage);
    _again?.cancel();
    super.dispose();
  }

  void _onStage() {
    // 위젯을 만드는 중이면 부모가 어차피 다시 만든다
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) setState(() {});
  }

  /// 비치는 종이의 내용(원본 PDF·필기)은 조금 늦게 올 수 있다: 책장 뒷면에 쓰는 그림을 몇 번 새로 뜬다.
  void _refresh(int ms) {
    _again?.cancel();
    if (ms > 1000) return;
    _again = Timer(Duration(milliseconds: ms), () {
      final box = _box.currentContext?.findRenderObject();
      if (box is _RenderStage) box.refreshPeek();
      _refresh(ms * 2);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    if (_id != m.stage.value) {
      _id = m.stage.value;
      _content = _framed = null;
      _again?.cancel();
      if (m.busy && m.real) _refresh(100);
    }
    final open = m.phase == TurnPhase.held || m.phase == TurnPhase.moving;
    if (open && m.real && _content == null) {
      _content = widget.peek?.call(context, m.dir);
      if (_framed == null || _content != null) {
        _framed = RepaintBoundary(child: widget.frame(_content));
      }
    }
    return _Stage(
      key: _box,
      motion: m,
      paper: widget.paper,
      live: RepaintBoundary(child: widget.child),
      peek: _framed,
    );
  }
}

enum _Slot { live, peek }

class _Stage extends SlottedMultiChildRenderObjectWidget<_Slot, RenderBox> {
  const _Stage({super.key, required this.motion, required this.paper, required this.live, this.peek});
  final TurnMotion motion;
  final Color paper;
  final Widget live;
  final Widget? peek;

  @override
  Iterable<_Slot> get slots => _Slot.values;

  @override
  Widget? childForSlot(_Slot slot) => slot == _Slot.live ? live : peek;

  @override
  _RenderStage createRenderObject(BuildContext context) =>
      _RenderStage(motion, paper, MediaQuery.maybeDevicePixelRatioOf(context) ?? 1);

  @override
  void updateRenderObject(BuildContext context, _RenderStage r) {
    r
      ..motion = motion
      ..paper = paper
      ..ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
  }
}

class _RenderStage extends RenderBox with SlottedContainerRenderObjectMixin<_Slot, RenderBox> {
  _RenderStage(this._motion, this._paper, this.ratio);

  TurnMotion _motion;
  set motion(TurnMotion m) {
    if (m == _motion) return;
    if (attached) {
      _motion.removeListener(_changed);
      m.addListener(_changed);
    }
    _motion = m;
    _changed();
  }

  Color _paper;
  set paper(Color v) {
    if (v == _paper) return;
    _paper = v;
    markNeedsPaint();
  }

  double ratio;

  ui.Image? _liveShot, _peekShot;
  final LayerHandle<ClipPathLayer> _clip = LayerHandle();
  final LayerHandle<OpacityLayer> _fade = LayerHandle();

  void _changed() {
    if (!_motion.busy) _dropShots();
    markNeedsPaint();
  }

  void _dropShots() {
    _liveShot?.dispose();
    _peekShot?.dispose();
    _liveShot = _peekShot = null;
  }

  int _peekSign = 0; // _peekShot 을 뜬 때의 내용

  /// 층에 담긴 그림들의 표시. 하나라도 다시 그려졌으면 달라진다.
  static int _sign(Layer? layer) {
    if (layer is PictureLayer) return identityHashCode(layer.picture);
    var n = 0;
    if (layer is ContainerLayer) {
      for (var l = layer.firstChild; l != null; l = l.nextSibling) {
        n = Object.hash(n, _sign(l));
      }
    }
    return n;
  }

  /// 비치는 종이가 그 사이에 다시 그려졌으면(늦게 온 PDF 등) 그림을 새로 뜬다.
  void refreshPeek() {
    final peek = childForSlot(_Slot.peek);
    if (_peekShot == null || peek == null || _peekSign == _sign((peek as RenderRepaintBoundary).layer)) return;
    _peekShot!.dispose();
    _peekShot = null;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion.addListener(_changed);
  }

  @override
  void detach() {
    _motion.removeListener(_changed);
    super.detach();
  }

  @override
  void dispose() {
    _dropShots();
    _clip.layer = null;
    _fade.layer = null;
    super.dispose();
  }

  @override
  bool get isRepaintBoundary => true;
  @override
  bool get alwaysNeedsCompositing => true;
  @override
  bool get sizedByParent => true;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final c = BoxConstraints.tight(size);
    childForSlot(_Slot.live)?.layout(c);
    childForSlot(_Slot.peek)?.layout(c);
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    // 움직이는 책장 위의 글자는 눌리지 않는다
    if (_motion.busy && _motion.phase != TurnPhase.covering) return false;
    return childForSlot(_Slot.live)?.hitTest(result, position: position) ?? false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final live = childForSlot(_Slot.live);
    if (live != null) visitor(live);
  }

  // ── 그리기 ──
  @override
  void paint(PaintingContext context, Offset offset) {
    final m = _motion;
    final live = childForSlot(_Slot.live), peek = childForSlot(_Slot.peek);
    if (live == null) return;
    final still = switch (m.phase) {
      TurnPhase.idle => 0.0,
      TurnPhase.waiting => 1.0,
      TurnPhase.covering => m.cover,
      TurnPhase.moving when m.plain => m.finishing ? m.q : 0.0,
      TurnPhase.held when m.plain => 0.0,
      _ => null,
    };
    if (still != null) {
      _clip.layer = null;
      context.paintChild(live, offset);
      if (peek == null || still <= 0) {
        _fade.layer = null;
      } else if (still >= 1) {
        _fade.layer = null;
        context.paintChild(peek, offset);
      } else {
        _fade.layer = context.pushOpacity(offset, (still * 255).round(), (c, o) => c.paintChild(peek, o), oldLayer: _fade.layer);
      }
      return;
    }
    _fade.layer = null;
    _paintLeaf(context, offset, live, peek);
  }

  ui.Image _shoot(RenderBox box, double ratio) => (box as RenderRepaintBoundary).toImageSync(pixelRatio: ratio);

  void _paintLeaf(PaintingContext context, Offset offset, RenderBox live, RenderBox? peek) {
    final m = _motion;
    final w = size.width;
    final spread = m.spine != null;
    // 한 쪽에서 이전: 넘어가 있던 앞 종이가 왼쪽에서 되펼쳐진다 (시간을 거꾸로)
    final unfold = !spread && m.dir < 0 && m.real && peek != null;
    final hinge = m.spine ?? (m.dir > 0 || unfold ? 0.0 : w);
    final free = m.dir > 0 || unfold ? w : 0.0;
    final leaf = PageLeaf(size: size, hinge: hinge, free: free, t: unfold ? 1 - m.q : m.q, grip: m.grip);
    final top = unfold ? peek : live, bottom = unfold ? live : peek;

    if (bottom != null) {
      context.paintChild(bottom, offset);
    } else {
      context.canvas.drawRect(offset & size, Paint()..color = AppColors.paperDeep);
    }
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    leaf.paintCast(canvas);
    canvas.restore();

    _clip.layer = context.pushClipPath(true, offset, Offset.zero & size, leaf.flat, (c, o) => c.paintChild(top, o),
        oldLayer: _clip.layer);

    // 휘어진 곳과 뒷면은 그림으로 떠서 그린다. 바로 위에서 칠한 종이의 층을 그대로 뜨므로 새로 그리는 것은 없다
    final soft = math.min(ratio, 1.5);
    final needPeek = spread || unfold;
    if (!unfold || spread) _liveShot ??= _shoot(live, soft);
    if (peek != null && needPeek && _peekShot == null) {
      _peekShot = _shoot(peek, spread ? ratio : soft);
      _peekSign = _sign((peek as RenderRepaintBoundary).layer);
    }

    final over = context.canvas;
    over.save();
    over.clipRect(offset & size);
    over.translate(offset.dx, offset.dy);
    leaf.paintLeaf(
      over,
      paper: _paper,
      front: unfold ? _peekShot : _liveShot,
      frontRatio: soft,
      back: spread ? _peekShot : null,
      backRatio: ratio,
    );
    over.restore();
  }
}

/// 원기둥에 살짝 감긴 책장 한 장의 모양.
///
/// 종이는 [hinge] 에 붙어 있고 [free] 가 들린다. 접힌 선 앞은 평평하고, 선을 지나면 반지름 [r] 로 반 바퀴 감겨
/// 뒷면이 보이게 눕는다. [t] 0 = 펼친 그대로, 1 = 다 넘어감.
class PageLeaf {
  PageLeaf({required this.size, required this.hinge, required this.free, required double t, required double grip}) {
    final h = size.height;
    _sign = free >= hinge ? 1 : -1;
    _len = (free - hinge).abs();
    final travel = 2 * _len * t.clamp(0.0, 1.0);
    final left = 2 * _len - travel;
    final full = (_len * .13).clamp(20.0, 128.0);
    // 들리며 서서히 둥글어지고 누우며 서서히 펴진다. 셋 가운데 작은 쪽을 따르되 꺾이는 데가 없게 잇는다
    r = travel <= 0 || left <= 0
        ? 0
        : 1 / math.sqrt(1 / (full * full) + _inv2(travel * .28) + _inv2(left * .28));
    lift = _soft(r / (full * .7));
    rest = 1 - _soft(left / (_len * .8));
    final a = math.max(0.0, (_len - travel + _len - math.pi * r) / 2);
    // 잡은 쪽 모서리가 앞선다. 시작과 끝에서는 곧게
    final gy = grip * h;
    final far = math.max(1.0, math.max(gy, h - gy));
    final early = (travel / (_len * .5)).clamp(0.0, 1.0);
    var tan = .2 * ((grip * 2 - 1) + .1).clamp(-1.0, 1.0) * early * (2 - early) * (1 - .55 * t);
    final most = math.min(a * .6, (_len - a) * 1.2) / far;
    tan = most <= 0 ? 0 : tan / math.sqrt(1 + (tan / most) * (tan / most));
    _cos = 1 / math.sqrt(1 + tan * tan);
    _sin = tan * _cos;
    _d0 = a * _cos + gy * _sin;
    flat = _path(_cut(double.negativeInfinity, 0, all: true));
  }

  final Size size;
  final double hinge, free;
  late final double r, lift, _sign, _len, _cos, _sin, _d0;

  /// 다 누워 가는 정도 (1 = 다 누움). 뒷면의 그늘이 걷혀 새 종이의 색과 만난다.
  late final double rest;

  static double _inv2(double v) => 1 / (v * v);
  static double _soft(double v) {
    final x = v.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  /// 아직 평평한 앞면 (책등 너머의 쪽까지).
  late final Path flat;

  // 셈은 책등에서 재는 자리(u, y)로 한다. s = 접힌 선에서 종이를 따라 잰 거리
  double _s(Offset p) => p.dx * _cos + p.dy * _sin - _d0;
  Offset _screen(Offset p) => Offset(hinge + _sign * p.dx, p.dy);

  Offset _bend(Offset p) {
    final s = _s(p);
    if (s <= 0) return p;
    final to = s < math.pi * r ? r * math.sin(s / r) : math.pi * r - s;
    return p + Offset(_cos, _sin) * (to - s);
  }

  /// 종이에서 s 가 [from]..[to] 인 조각 (볼록 다각형).
  List<Offset> _cut(double from, double to, {bool all = false}) {
    final back = all ? -(size.width - _len) : 0.0;
    var poly = [Offset(back, 0), Offset(_len, 0), Offset(_len, size.height), Offset(back, size.height)];
    List<Offset> keep(List<Offset> ps, double Function(Offset) inside) {
      final out = <Offset>[];
      for (var i = 0; i < ps.length; i++) {
        final a = ps[i], b = ps[(i + 1) % ps.length];
        final ia = inside(a), ib = inside(b);
        if (ia >= 0) out.add(a);
        if ((ia > 0 && ib < 0) || (ia < 0 && ib > 0)) out.add(Offset.lerp(a, b, ia / (ia - ib))!);
      }
      return out;
    }

    if (from.isFinite) poly = keep(poly, (p) => _s(p) - from);
    if (to.isFinite && poly.isNotEmpty) poly = keep(poly, (p) => to - _s(p));
    return poly;
  }

  Path _path(List<Offset> ps) => Path()..addPolygon([for (final p in ps) _screen(p)], true);

  static Color _tint(Color c, double dark) => Color.lerp(c, AppColors.ink, dark)!;

  /// 접힌 선 바깥쪽, 밑 종이에 지는 옅은 그림자.
  void paintCast(Canvas canvas) {
    if (lift <= 0) return;
    final on = Offset(_cos, _sin) * _d0;
    Offset at(double s) => _screen(on + Offset(_cos, _sin) * s);
    final wide = r * 1.9 + _len * .035 + 8;
    const steps = 8;
    final x0 = math.min(hinge, free);
    canvas.drawRect(
      Rect.fromLTWH(x0, 0, _len, size.height),
      Paint()
        ..shader = ui.Gradient.linear(at(r * .5), at(r * .5 + wide), [
          for (var i = 0; i <= steps; i++) AppColors.ink.withValues(alpha: .19 * lift * math.pow(1 - i / steps, 2.4)),
        ], [
          for (var i = 0; i <= steps; i++) i / steps,
        ]),
    );
  }

  void paintLeaf(Canvas canvas,
      {required Color paper, ui.Image? front, double frontRatio = 1, ui.Image? back, double backRatio = 1}) {
    if (lift <= 0) return;
    const quarter = math.pi / 2;
    final edge = _outline();

    // 말려 올라가는 앞면
    final rising = _Mesh(this);
    for (var i = 0; i < 14; i++) {
      rising.band(quarter * r * i / 14, quarter * r * (i + 1) / 14, (s) => .15 * (1 - math.cos(s / r)));
    }
    rising.draw(canvas, paper: paper, image: front, ratio: frontRatio, tex: _screen);

    // 누운 책장이 아래 종이에 드리우는 그림자: 테두리를 따라 겹겹이 옅게
    canvas.save();
    final on = Offset(_cos, _sin) * (_d0 + r);
    final away = Offset(-_sin, _cos) * (size.height * 3 + _len), back0 = Offset(_cos, _sin) * (_len * 4 + size.height * 2);
    canvas.clipPath(Path()
      ..addPolygon([for (final p in [on + away, on - away, on - away - back0, on + away - back0]) _screen(p)], true));
    const rings = 10;
    final reach = 10 + r * .8;
    for (var i = 1; i <= rings; i++) {
      canvas.drawPath(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 2 * reach * i / rings
            ..color = AppColors.ink.withValues(alpha: .0105 * lift));
    }
    canvas.restore();

    // 뒷면: 둥근 등에서 어둡다가 누우면서 밝아진다
    double dark(double s) {
      final x = ((s / r - quarter) / quarter).clamp(0.0, 1.0);
      final flat = ((s - math.pi * r) / (r * 5)).clamp(0.0, 1.0);
      return (.018 + .135 * math.pow(1 - x, 1.8) + .03 * (1 - flat) * (1 - flat)) * (1 - rest);
    }

    final over = _Mesh(this);
    for (var i = 0; i < 18; i++) {
      over.band(quarter * r * (1 + i / 18), quarter * r * (1 + (i + 1) / 18), dark);
    }
    for (var i = 0; i < 5; i++) {
      over.band(r * (math.pi + i), r * (math.pi + i + 1), dark);
    }
    over.band(r * (math.pi + 5), double.infinity, dark);
    if (back != null) {
      // 두 쪽 펼침: 뒷면에는 다음 쪽이 인쇄되어 있다
      over.draw(canvas, paper: paper, image: back, ratio: backRatio, tex: (p) => Offset(hinge - _sign * p.dx, p.dy));
    } else {
      over.draw(canvas, paper: paper, image: null, tex: _screen);
      if (front != null) over.ghost(canvas, front, frontRatio, _screen);
    }

    canvas.drawPath(
        edge,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..isAntiAlias = true
          ..color = AppColors.lineStrong.withValues(alpha: .75 * lift));
  }

  /// 뒷면이 화면에서 차지하는 자리의 테두리.
  Path _outline() {
    final poly = _cut(math.pi / 2 * r, double.infinity);
    final out = <Offset>[];
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final n = (_s(a) - _s(b)).abs() < .01 ? 1 : 24;
      for (var k = 0; k < n; k++) {
        out.add(_bend(Offset.lerp(a, b, k / n)!));
      }
    }
    return _path(out);
  }
}

/// 휘어진 종이를 띠로 나눠 놓은 그물.
class _Mesh {
  _Mesh(this.leaf);
  final PageLeaf leaf;
  final List<Offset> _paper = [], _at = [];
  final List<double> _dark = [];

  void band(double from, double to, double Function(double s) dark) {
    final ps = leaf._cut(from, to);
    for (var i = 1; i + 1 < ps.length; i++) {
      for (final p in [ps[0], ps[i], ps[i + 1]]) {
        _paper.add(p);
        _at.add(leaf._screen(leaf._bend(p)));
        _dark.add(dark(leaf._s(p).clamp(from, to)));
      }
    }
  }

  ui.Vertices _vertices(Color base, {Offset Function(Offset)? tex}) {
    final n = _at.length;
    final pos = Float32List(n * 2), uv = tex == null ? null : Float32List(n * 2), col = Int32List(n);
    for (var i = 0; i < n; i++) {
      pos[i * 2] = _at[i].dx;
      pos[i * 2 + 1] = _at[i].dy;
      if (uv != null) {
        final t = tex!(_paper[i]);
        uv[i * 2] = t.dx;
        uv[i * 2 + 1] = t.dy;
      }
      col[i] = PageLeaf._tint(base, _dark[i]).toARGB32();
    }
    return ui.Vertices.raw(VertexMode.triangles, pos, textureCoordinates: uv, colors: col);
  }

  static Paint _image(ui.Image image, double ratio) => Paint()
    ..shader = ImageShader(image, TileMode.clamp, TileMode.clamp,
        (Matrix4.identity()..scaleByDouble(1 / ratio, 1 / ratio, 1, 1)).storage,
        filterQuality: FilterQuality.low);

  void draw(Canvas canvas, {required Color paper, ui.Image? image, double ratio = 1, required Offset Function(Offset) tex}) {
    if (_at.isEmpty) return;
    if (image == null) {
      final v = _vertices(paper);
      canvas.drawVertices(v, BlendMode.dst, Paint());
      v.dispose();
      return;
    }
    final v = _vertices(const Color(0xFFFFFFFF), tex: tex);
    final paint = _image(image, ratio);
    canvas.drawVertices(v, BlendMode.modulate, paint);
    v.dispose();
    paint.shader?.dispose();
  }

  /// 앞면이 아주 옅게 비친다.
  void ghost(Canvas canvas, ui.Image image, double ratio, Offset Function(Offset) tex) {
    if (_at.isEmpty) return;
    final n = _at.length;
    final pos = Float32List(n * 2), uv = Float32List(n * 2), col = Int32List(n);
    for (var i = 0; i < n; i++) {
      final t = tex(_paper[i]);
      pos[i * 2] = _at[i].dx;
      pos[i * 2 + 1] = _at[i].dy;
      uv[i * 2] = t.dx;
      uv[i * 2 + 1] = t.dy;
      col[i] = 0x14FFFFFF;
    }
    final v = ui.Vertices.raw(VertexMode.triangles, pos, textureCoordinates: uv, colors: col);
    final paint = _image(image, ratio);
    canvas.drawVertices(v, BlendMode.modulate, paint);
    v.dispose();
    paint.shader?.dispose();
  }
}

/// 옆으로 밀어 책장을 넘기는 읽기 화면 (해설 등). 안의 세로 스크롤과 누르기는 그대로 된다.
///
/// [onTurn] 뒤에 새 [pageKey] 로 다시 만들면 새 종이가 놓인다(맨 위부터). [pageKey] 를 안 주면 다음에 다시 만들어질 때를
/// 새 종이로 본다. 500ms 안에 안 오면 책장이 되돌아온다. [peek] 은 넘기는 동안만 부르고, 화면만 한 자리에 놓인다.
class PageTurner extends StatefulWidget {
  const PageTurner({
    super.key,
    required this.child,
    this.pageKey,
    required this.onTurn,
    this.canTurn,
    this.peek,
    this.color = AppColors.paper,
  });

  final Widget child;
  final Object? pageKey;

  /// 1 = 다음(왼쪽으로 밀기), -1 = 이전.
  final void Function(int dir) onTurn;
  final bool Function(int dir)? canTurn;
  final Widget? Function(BuildContext context, int dir)? peek;

  /// 종이 색.
  final Color color;

  @override
  State<PageTurner> createState() => PageTurnerState();
}

class PageTurnerState extends State<PageTurner> with SingleTickerProviderStateMixin {
  late final TurnMotion _motion;
  @visibleForTesting
  TurnMotion get motion => _motion;
  final _live = GlobalKey();
  Size _size = Size.zero;
  double _from = 0, _base = 0;
  int? _finger; // 움직이던 책장을 짚은 손가락
  bool _dragging = false;
  bool _undecided = false; // 손은 댔지만 아직 어느 쪽인지 모른다

  @override
  void initState() {
    super.initState();
    _motion = TurnMotion(vsync: this, onTurn: (d) => widget.onTurn(d));
  }

  @override
  void didUpdateWidget(PageTurner old) {
    super.didUpdateWidget(old);
    if (old.pageKey == widget.pageKey && widget.pageKey != null) return;
    if (_motion.phase == TurnPhase.waiting) {
      _motion.arrived(() => _live.currentContext != null && pageDrawn(_live.currentContext!));
    } else if (old.pageKey != widget.pageKey && !_dragging) {
      _motion.clear();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  bool _can(int dir) => widget.canTurn?.call(dir) ?? true;

  void _start(int dir, Offset at) => _motion.start(dir,
      x0: at.dx,
      width: _size.width,
      grip: _size.height <= 0 ? .5 : at.dy / _size.height,
      real: _can(dir),
      plain: MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  /// 버튼으로 넘기기. 넘길 것이 없으면 아무것도 안 한다.
  Future<void> turn(int dir) async {
    if (_dragging || _finger != null) return;
    while (mounted && _motion.busy) {
      if (_motion.phase == TurnPhase.held) return;
      await _motion.clearWay();
    }
    if (!mounted || !_can(dir)) return;
    _start(dir, Offset(dir > 0 ? _size.width : 0, _size.height * .8));
    await _motion.glide();
  }

  void _onStart(DragStartDetails d, double way) {
    final p = d.localPosition;
    if (_motion.phase == TurnPhase.waiting) return;
    _from = p.dx;
    if (_motion.phase != TurnPhase.held) {
      // 위아래로 내릴 것이 없는 쪽에서는 손을 대자마자 불린다: 움직인 뒤에 방향을 정한다
      if (way == 0) {
        _undecided = true;
        return;
      }
      _start(way < 0 ? 1 : -1, p);
    }
    _dragging = true;
    _base = _motion.pull;
  }

  void _onUpdate(DragUpdateDetails d) {
    final p = d.localPosition;
    if (_undecided) {
      if ((p.dx - _from).abs() < 10) return;
      _undecided = false;
      _onStart(DragStartDetails(globalPosition: d.globalPosition, localPosition: p), p.dx - _from);
    }
    if (!_dragging) return;
    _motion.drag(_base - _motion.dir * (p.dx - _from), grip: p.dy / math.max(1, _size.height));
  }

  void _onEnd(double vx, {bool cancelled = false}) {
    _undecided = false;
    if (!_dragging) return;
    _dragging = false;
    _finger = null;
    _motion.release(speed: -_motion.dir * vx / 1000, cancelled: cancelled);
  }

  void _onDown(PointerDownEvent e) {
    if (_motion.phase != TurnPhase.moving) return;
    if (_motion.nearlyDone) return _motion.land();
    _finger = e.pointer;
    _motion.grab();
  }

  /// 짚었다가 그냥 뗐다: 가던 대로.
  void _onLift(PointerEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    if (!_dragging) _motion.release();
  }

  Widget _frame(Widget? content) => ColoredBox(color: widget.color, child: content);

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (box.biggest != _size) {
          _size = box.biggest;
          if (_motion.phase != TurnPhase.waiting) _motion.clear();
        }
        return Listener(
          onPointerDown: _onDown,
          onPointerUp: _onLift,
          onPointerCancel: _onLift,
          child: RawGestureDetector(
            gestures: {
              _SideDrag: GestureRecognizerFactoryWithHandlers<_SideDrag>(() => _SideDrag(debugOwner: this), (g) {
                g
                  ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                  ..onStart = ((d) => _onStart(d, g.moved.dx))
                  ..onUpdate = _onUpdate
                  ..onEnd = ((d) => _onEnd(d.velocity.pixelsPerSecond.dx))
                  ..onCancel = (() => _onEnd(0, cancelled: true));
              }),
            },
            child: ClipRect(
              child: TurnStage(
                motion: _motion,
                paper: widget.color,
                peek: widget.peek,
                frame: _frame,
                child: KeyedSubtree(
                  key: _live,
                  child: KeyedSubtree(
                    key: ValueKey(widget.pageKey),
                    child: ColoredBox(color: widget.color, child: widget.child),
                  ),
                ),
              ),
            ),
          ),
        );
      });
}

/// 가로로 뚜렷이 민 손짓만 받는다 (조금이라도 세로로 기울면 스크롤에 넘긴다).
class _SideDrag extends HorizontalDragGestureRecognizer {
  _SideDrag({super.debugOwner});
  Offset moved = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    moved = Offset.zero;
    super.addAllowedPointer(event);
  }

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    moved = Offset.zero;
    super.addAllowedPointerPanZoom(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) moved += event.delta;
    if (event is PointerPanZoomUpdateEvent) moved += event.panDelta;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      moved.dx.abs() > (pointerDeviceKind == PointerDeviceKind.mouse ? 8 : 18) && moved.dx.abs() > moved.dy.abs() * 1.4;
}
