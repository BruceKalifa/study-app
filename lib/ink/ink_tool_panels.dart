import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'function_sheet.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'ink_model.dart';
import 'stroke_renderer.dart';

/// 손바닥이 스쳐 눌린 것을 거른다. 이 위젯으로 감싼 곳의 버튼은 [wrap] 을 거쳐 누른다.
///
/// * 펜으로 쓰는 중이거나 막 뗀 때([InkCanvas.penBusy]) 닿은 손은 무시한다.
/// * 버튼에 손을 얹은 채 글씨를 쓰다가 떼는 것도 무시한다 (얹은 뒤에 펜이 닿았으면 손바닥이다).
/// * 펜으로 누른 것은 일부러 누른 것이라 언제나 받는다.
class PalmGuard extends StatelessWidget {
  const PalmGuard({super.key, required this.child});
  final Widget child;

  static PointerDeviceKind _kind = PointerDeviceKind.touch;
  static int _downAt = 0;

  static VoidCallback? wrap(VoidCallback? f) => f == null
      ? null
      : () {
          final byHand = _kind == PointerDeviceKind.touch;
          if (byHand && (InkCanvas.penBusy || InkCanvas.penUsedSince(_downAt))) return;
          f();
        };

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          _kind = e.kind;
          _downAt = DateTime.now().millisecondsSinceEpoch;
        },
        child: child,
      );
}

/// "더보기" 에 들어가는 화면 쪽 메뉴 한 줄 (힌트 · 질문 · 북마크 …).
class RailAction {
  const RailAction({this.key, this.icon, required this.label, this.onTap, this.color});
  final Key? key;

  /// 판에는 글자만 보인다.
  final IconData? icon;
  final String label;

  /// null 이면 누르는 것이 아니라 상태를 알려 주는 줄.
  final VoidCallback? onTap;
  final Color? color;
}

/// 도구마다 여는 선택 판.
enum InkPanel { pen, highlighter, eraser, lasso, more }

/// 누르는 자리의 최소 크기.
const double kInkHit = 44;

const _muted = TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft, fontWeight: FontWeight.w500);

/// 도구 옆(또는 위·아래)에 뜨는 선택 판. 옆 도구줄과 위 도구줄이 같이 쓴다.
/// 낮은 화면에서는 한 줄에 더 모아 놓고, 그래도 넘치면 안에서 넘겨 본다.
class InkToolPanel extends StatelessWidget {
  const InkToolPanel({
    super.key,
    required this.panel,
    required this.controller,
    required this.onSettingsChanged,
    required this.onClose,
    this.actions = const [],
    this.onResetView,
    this.redo = true,
  });

  final InkPanel panel;
  final InkController controller;

  /// 값이 정해졌을 때 (막대는 손을 뗐을 때) 한 번 — 저장은 여기서 한다.
  final VoidCallback onSettingsChanged;
  final VoidCallback onClose;
  final List<RailAction> actions;
  final VoidCallback? onResetView;

  /// 더보기에 "다시 실행" 을 넣을지 (도구줄에 이미 있으면 뺀다).
  final bool redo;

  InkController get c => controller;
  InkSettings get s => c.settings;

  void _live(VoidCallback change) {
    change();
    c.notifySettingsChanged();
  }

  void _set(VoidCallback change) {
    change();
    onSettingsChanged();
    c.notifySettingsChanged();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final low = box.maxHeight < 480;
        final width = low ? 336.0 : 304.0; // 낮으면 조금 넓혀서 색을 두 줄에 담는다
        return switch (panel) {
          InkPanel.pen || InkPanel.highlighter => InkPanelBox(width: width, child: _StrokePanel(host: this, low: low)),
          InkPanel.eraser => InkPanelBox(width: width, child: _eraser(low)),
          InkPanel.lasso => const InkPanelBox(
              width: 252,
              child: Padding(
                padding: EdgeInsets.all(6),
                child: Text('필기를 둘러 그려서 선택하세요.\n선택한 필기는 끌어서 옮길 수 있어요.', style: _muted),
              )),
          InkPanel.more => InkPanelBox(width: 284, child: _more(context)),
        };
      });

  // ---------------------------------------------------------------- 지우개
  /// (이름, 화면 지름, 아이콘 지름)
  static const eraserSizes = [('작게', 12.0, 11.0), ('중간', 22.0, 18.0), ('크게', 48.0, 27.0)];

  Widget _eraser(bool low) {
    final sizes = [
      for (final (label, v, icon) in eraserSizes)
        _PanelTap(
          key: Key('panel-width-$v'),
          label: '지우개 $label',
          selected: (s.eraserSize - v).abs() < 0.5,
          onTap: () => _set(() => s.eraserSize = v),
          child: Container(
            width: icon,
            height: icon,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: (s.eraserSize - v).abs() < 0.5 ? AppColors.accentSoft : AppColors.surface,
              border: Border.all(
                  width: 1.6, color: (s.eraserSize - v).abs() < 0.5 ? AppColors.accent : AppColors.inkMuted),
            ),
          ),
        ),
    ];
    final slider = InkSlider(
      key: const Key('panel-slider'),
      label: '지우개 크기',
      value: s.eraserSize,
      min: InkSettings.eraserMin,
      max: InkSettings.eraserMax,
      onChanged: (v) => _live(() => s.eraserSize = v),
      onDone: onSettingsChanged,
    );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ExcludeSemantics(
        child: SizedBox(
          key: const Key('eraser-preview'),
          height: InkSettings.eraserMax + 8,
          child: CustomPaint(painter: _EraserPreview(s.eraserSize, s.eraserMode)),
        ),
      ),
      const SizedBox(height: 4),
      ..._sizeRows(low, sizes, slider),
      const SizedBox(height: 4),
      Row(children: [
        for (final (mode, label) in [(EraserMode.stroke, '획 지우개'), (EraserMode.area, '부분 지우개')])
          Expanded(
              child: _PanelRow(
                  label: label,
                  center: true,
                  selected: s.eraserMode == mode,
                  onTap: () => _set(() => s.eraserMode = mode))),
      ]),
    ]);
  }

  /// 크기 아이콘과 막대: 넉넉하면 두 줄, 낮은 화면은 한 줄.
  static List<Widget> _sizeRows(bool low, List<Widget> sizes, Widget slider) => low
      ? [
          Row(children: [...sizes.take(3), const SizedBox(width: 4), Expanded(child: slider)])
        ]
      : [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: sizes),
          slider,
        ];

  // ---------------------------------------------------------------- 더보기
  Widget _more(BuildContext context) {
    VoidCallback thenClose(VoidCallback f) => () {
          onClose();
          f();
        };
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in actions)
        _PanelRow(
            key: a.key,
            label: a.label,
            color: a.color ?? AppColors.ink,
            onTap: a.onTap == null ? null : thenClose(a.onTap!)),
      if (actions.isNotEmpty) const _PanelLine(),
      if (redo)
        _PanelRow(
            key: const Key('rail-redo'),
            label: '다시 실행 (세 손가락 탭)',
            color: c.canRedo ? AppColors.ink : AppColors.lineStrong,
            onTap: c.canRedo ? c.redo : null), // 여러 번 누를 수 있게 판을 닫지 않는다
      _PanelRow(label: '함수 그리기', onTap: thenClose(() => showFunctionSheet(context, c))),
      if (onResetView != null) _PanelRow(label: '화면 맞춤', onTap: thenClose(onResetView!)),
      const _PanelLine(),
      Row(children: [
        const SizedBox(width: 8),
        const Text('종이', style: _muted),
        const SizedBox(width: 6),
        for (final (ps, label) in [
          (PaperStyle.blank, '무지'),
          (PaperStyle.lines, '줄'),
          (PaperStyle.grid, '모눈'),
          (PaperStyle.dots, '점'),
        ])
          Expanded(
              child:
                  _PanelRow(label: label, center: true, selected: s.paper == ps, onTap: () => _set(() => s.paper = ps))),
      ]),
      _check('손가락으로 쓰기', s.fingerDraws, () => s.fingerDraws = !s.fingerDraws),
      _check('멈추면 도형으로', s.holdToStraighten, () => s.holdToStraighten = !s.holdToStraighten),
      _check('도형·곡선도 맞추기', s.shapeSnap, () => s.shapeSnap = !s.shapeSnap),
      _check('필압 사용', s.pressure, () => s.pressure = !s.pressure),
      const _PanelLine(),
      _PanelRow(
          key: const Key('rail-clear'), label: '이 페이지 필기 모두 지우기', color: AppColors.wrong, onTap: thenClose(c.clearAll)),
    ]);
  }

  Widget _check(String label, bool on, VoidCallback flip) =>
      _PanelRow(label: label, selected: on, trailing: on ? '켬' : '끔', onTap: () => _set(flip));
}

/// 올가미로 고른 필기에 할 일.
class InkSelectionPanel extends StatelessWidget {
  const InkSelectionPanel({super.key, required this.controller});
  final InkController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return InkPanelBox(
      width: 252,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2), child: Text('${c.selection.length}개 선택됨', style: _muted)),
        Row(children: [
          for (final col in c.settings.palette.take(5))
            Expanded(
              child: _PanelTap(
                key: Key('panel-color-${col.toRadixString(16)}'),
                label: '색 바꾸기',
                onTap: () => c.recolorSelection(col),
                child: InkSwatchDot(color: Color(col), selected: false),
              ),
            ),
        ]),
        Row(children: [
          for (final (label, fn, color) in [
            ('복제', c.duplicateSelection, AppColors.ink),
            ('삭제', c.deleteSelection, AppColors.wrong),
            ('해제', () => c.clearSelection(), AppColors.ink),
          ])
            Expanded(child: _PanelRow(label: label, color: color, center: true, onTap: fn)),
        ]),
      ]),
    );
  }
}

// ==================================================================== 펜 · 형광펜
class _StrokePanel extends StatefulWidget {
  const _StrokePanel({required this.host, required this.low});
  final InkToolPanel host;
  final bool low;

  @override
  State<_StrokePanel> createState() => _StrokePanelState();
}

class _StrokePanelState extends State<_StrokePanel> {
  /// 색 만들기를 여는 중이면 시작 색. [_editing] 이면 이미 만든 그 색을 고친다.
  Color? _mixing;
  int? _editing;

  /// 굵기 아이콘 (펜마다 처음 굵기가 하나씩 들어 있다).
  static const _penSizes = {
    PenKind.fountain: [2.0, 3.2, 5.0, 8.0],
    PenKind.ballpoint: [1.6, 2.4, 3.6, 5.5],
    PenKind.pencil: [2.0, 2.8, 4.5, 7.0],
    PenKind.brush: [4.0, 7.0, 11.0, 16.0],
    PenKind.felt: [3.0, 5.0, 8.0, 12.0],
  };

  InkToolPanel get h => widget.host;
  InkSettings get s => h.s;
  bool get _hl => h.panel == InkPanel.highlighter;
  double get _width => _hl ? s.highlighterWidth : s.penWidth;
  int get _color => _hl ? s.highlighterColor : s.penColor;

  void _putWidth(double w) => _hl ? s.highlighterWidth = w : s.penWidth = w;

  /// 만든 색은 불투명하게 저장하고, 형광펜으로 쓸 때만 비치게 한다.
  int _toInk(int opaque) => _hl ? (opaque & 0xFFFFFF) | 0x55000000 : opaque;

  void _pickColor(int col) => h._set(() => _hl ? s.highlighterColor = col : s.penColor = col);

  void _mix({int? edit}) => setState(() {
        _editing = edit;
        _mixing = Color(edit ?? _color).withValues(alpha: 1);
      });

  void _endMix() => setState(() => _mixing = _editing = null);

  void _save(Color made) {
    final col = made.toARGB32() | 0xFF000000, old = _editing;
    h._set(() {
      if (old != null) s.removeCustomColor(old);
      if (_hl || !s.palette.contains(col)) s.addCustomColor(col);
      _hl ? s.highlighterColor = _toInk(col) : s.penColor = col;
    });
    _endMix();
  }

  void _drop() {
    h._set(() => s.removeCustomColor(_editing!));
    _endMix();
  }

  @override
  Widget build(BuildContext context) {
    final mixing = _mixing;
    if (mixing != null) {
      return _ColorMixer(
        start: mixing,
        low: widget.low,
        sample: (color) => _sample(_toInk(color.toARGB32() | 0xFF000000)),
        onCancel: _endMix,
        onDelete: _editing == null ? null : _drop,
        onDone: _save,
      );
    }
    final fg = Color(_color).withValues(alpha: 1);
    final presets = _hl ? const [14.0, 22.0, 34.0] : _penSizes[s.penKind]!;
    final sizes = [
      for (final w in presets)
        _PanelTap(
          key: Key('panel-width-$w'),
          label: '굵기',
          selected: (_width - w).abs() < 0.05,
          onTap: () => h._set(() => _putWidth(w)),
          child: _WidthMark(width: w / (_hl ? 3 : 1), color: fg, selected: (_width - w).abs() < 0.05),
        ),
    ];
    final slider = InkSlider(
      key: const Key('panel-slider'),
      label: '굵기',
      value: _width,
      min: _hl ? 8 : 1,
      max: _hl ? 48 : 20,
      ease: _hl ? 1 : 1.8, // 가는 쪽을 더 세밀하게
      onChanged: (v) => h._live(() => _putWidth(v)),
      onDone: h.onSettingsChanged,
    );
    final colors = _hl ? InkSettings.highlighterPalette : s.palette;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(key: const Key('stroke-preview'), height: widget.low ? 40 : 56, child: _sample(_color)),
      if (!_hl) ...[
        const SizedBox(height: 4),
        Row(children: [for (final k in PenKind.values) Expanded(child: _penTile(k))]),
      ],
      const SizedBox(height: 4),
      ...InkToolPanel._sizeRows(widget.low, sizes, slider),
      const SizedBox(height: 4),
      _grid([
        for (final col in colors) _swatch(col, col),
        _PanelTap(
          key: const Key('panel-color-add'),
          label: '색 만들기',
          onTap: _mix,
          child: const Icon(Icons.add_rounded, size: 24, color: AppColors.inkSoft),
        ),
        for (final col in s.customColors) _swatch(col, _toInk(col), custom: true),
      ]),
    ]);
  }

  /// 지금 펜·색·굵기로 그은 획. 종이에 보이는 굵기 그대로 (너무 크게 확대했을 때만 줄인다).
  Widget _sample(int color) => ExcludeSemantics(
        child: ClipRect(
          child: CustomPaint(
            size: Size.infinite,
            painter: StrokeSamplePainter(
                tool: _hl ? InkTool.highlighter : InkTool.pen,
                pen: s.penKind,
                color: color,
                width: _width,
                scale: h.c.viewScale.clamp(0.5, 1.6)),
          ),
        ),
      );

  Widget _penTile(PenKind k) {
    final on = s.penKind == k;
    return Semantics(
      button: true,
      selected: on,
      label: penName(k),
      excludeSemantics: true,
      child: GestureDetector(
        key: Key('panel-pen-${k.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: PalmGuard.wrap(() => h._set(() => s.penKind = k)),
        child: Container(
          height: 64,
          padding: const EdgeInsets.fromLTRB(5, 8, 5, 6),
          decoration: BoxDecoration(
              color: on ? AppColors.accentSoft : null, borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
          child: Column(children: [
            Expanded(
              child: CustomPaint(
                size: Size.infinite,
                painter: StrokeSamplePainter(
                    tool: InkTool.pen,
                    pen: k,
                    color: on ? s.penColor : AppColors.inkSoft.toARGB32(),
                    width: InkSettings.defaultPenWidths[k]!,
                    scale: 1,
                    short: true),
              ),
            ),
            const SizedBox(height: 3),
            Text(penName(k),
                maxLines: 1,
                style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    letterSpacing: -0.3,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    color: on ? AppColors.accent : AppColors.inkSoft)),
          ]),
        ),
      ),
    );
  }

  /// [custom]: 만든 색. 고른 채로 한 번 더 누르거나 길게 누르면 고치거나 지울 수 있다.
  Widget _swatch(int id, int ink, {bool custom = false}) {
    final on = _color == ink;
    return _PanelTap(
      key: Key('${custom ? 'panel-custom' : 'panel-color'}-${id.toRadixString(16)}'),
      label: custom ? '만든 색' : '색',
      selected: on,
      onTap: () => custom && on ? _mix(edit: id) : _pickColor(ink),
      onLongPress: custom ? () => _mix(edit: id) : null,
      child: InkSwatchDot(color: Color(ink), selected: on),
    );
  }

  Widget _grid(List<Widget> cells) => LayoutBuilder(builder: (context, box) {
        final n = math.max(1, (box.maxWidth / kInkHit).floor());
        return Wrap(children: [for (final x in cells) SizedBox(width: box.maxWidth / n - .01, child: Center(child: x))]);
      });
}

// ==================================================================== 색 만들기
class _ColorMixer extends StatefulWidget {
  const _ColorMixer(
      {required this.start,
      required this.low,
      required this.sample,
      required this.onCancel,
      required this.onDone,
      this.onDelete});
  final Color start;
  final bool low;
  final Widget Function(Color) sample;
  final VoidCallback onCancel;
  final VoidCallback? onDelete;
  final ValueChanged<Color> onDone;

  @override
  State<_ColorMixer> createState() => _ColorMixerState();
}

class _ColorMixerState extends State<_ColorMixer> {
  late HSVColor _hsv = _first();

  /// 검정·회색에서 시작하면 색상 막대를 움직여도 변화가 안 보이므로 또렷한 색에서 시작한다.
  HSVColor _first() {
    final v = HSVColor.fromColor(widget.start);
    return widget.onDelete == null && (v.saturation < .15 || v.value < .35)
        ? HSVColor.fromAHSV(1, v.saturation < .05 ? 210 : v.hue, .7, .8)
        : v;
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    Widget text(String label, VoidCallback f, Color c, Key key) => GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: PalmGuard.wrap(f),
          child: Container(
              height: kInkHit,
              constraints: const BoxConstraints(minWidth: kInkHit),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              child: Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: c))),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Scrub(
        key: const Key('mix-area'),
        onScrub: (p, size) => setState(() => _hsv = _hsv
            .withSaturation((p.dx / size.width).clamp(0.0, 1.0))
            .withValue(1 - (p.dy / size.height).clamp(0.0, 1.0))),
        child: SizedBox(height: widget.low ? 116 : 168, child: CustomPaint(painter: _SvPainter(_hsv))),
      ),
      const SizedBox(height: 4),
      Scrub(
        key: const Key('mix-hue'),
        onScrub: (p, size) => setState(() =>
            _hsv = _hsv.withHue(((p.dx - InkSlider.inset) / (size.width - InkSlider.inset * 2)).clamp(0.0, 1.0) * 359.9)),
        child: SizedBox(height: kInkHit, child: CustomPaint(painter: _HuePainter(_hsv.hue))),
      ),
      SizedBox(height: widget.low ? 36 : 48, child: widget.sample(color)),
      const SizedBox(height: 4),
      Row(children: [
        if (widget.onDelete != null) text('지우기', widget.onDelete!, AppColors.wrong, const Key('mix-delete')),
        const Spacer(),
        text('취소', widget.onCancel, AppColors.inkSoft, const Key('mix-cancel')),
        const SizedBox(width: 4),
        FilledButton(
          key: const Key('mix-done'),
          style: FilledButton.styleFrom(
              minimumSize: const Size(64, kInkHit),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          onPressed: PalmGuard.wrap(() => widget.onDone(color)),
          child: const Text('이 색 쓰기'),
        ),
      ]),
    ]);
  }
}

void _knob(Canvas canvas, Offset at, double r, Color color) {
  canvas.drawCircle(at, r, Paint()..color = AppColors.lineStrong);
  canvas.drawCircle(at, r - 1, Paint()..color = AppColors.surface);
  canvas.drawCircle(at, r - 4, Paint()..color = color);
}

/// 가로 = 채도, 세로 = 밝기.
class _SvPainter extends CustomPainter {
  _SvPainter(this.hsv);
  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(AppTheme.radius));
    canvas.save();
    canvas.clipRRect(rr);
    canvas.drawRect(r, Paint()..color = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor());
    canvas.drawRect(
        r, Paint()..shader = const LinearGradient(colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF)]).createShader(r));
    canvas.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xFF000000)]).createShader(r));
    canvas.restore();
    canvas.drawRRect(
        rr.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = AppColors.line);
    const k = 12.0;
    _knob(
        canvas,
        Offset((hsv.saturation * size.width).clamp(k, size.width - k),
            ((1 - hsv.value) * size.height).clamp(k, size.height - k)),
        k,
        hsv.toColor());
  }

  @override
  bool shouldRepaint(_SvPainter old) => old.hsv != hsv;
}

class _HuePainter extends CustomPainter {
  _HuePainter(this.hue);
  final double hue;

  static Color _at(double h) => HSVColor.fromAHSV(1, h % 360, .8, .95).toColor();

  @override
  void paint(Canvas canvas, Size size) {
    const inset = InkSlider.inset;
    final bar = Rect.fromLTRB(0, size.height / 2 - 6, size.width, size.height / 2 + 6);
    canvas.drawRRect(
        RRect.fromRectAndRadius(bar, const Radius.circular(6)),
        Paint()
          ..shader = LinearGradient(colors: [for (var h = 0.0; h <= 360; h += 60) _at(h)])
              .createShader(Rect.fromLTRB(inset, bar.top, size.width - inset, bar.bottom)));
    _knob(canvas, Offset(inset + hue / 360 * (size.width - inset * 2), size.height / 2), inset, _at(hue));
  }

  @override
  bool shouldRepaint(_HuePainter old) => old.hue != hue;
}

// ==================================================================== 막대
/// 닿자마자 값이 따라오는 자리. 판이 위아래로 넘어가는 것보다 먼저 잡고,
/// 쓰는 중에 스친 손바닥은 받지 않는다.
class Scrub extends StatefulWidget {
  const Scrub({super.key, required this.onScrub, this.onDone, required this.child});
  final void Function(Offset at, Size size) onScrub;
  final VoidCallback? onDone;
  final Widget child;

  @override
  State<Scrub> createState() => _ScrubState();
}

class _ScrubState extends State<Scrub> {
  int? _pointer;

  void _at(PointerEvent e) {
    final size = context.size;
    if (size != null && !size.isEmpty) widget.onScrub(e.localPosition, size);
  }

  void _end(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(EagerGestureRecognizer.new, (_) {}),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (_pointer != null || (e.kind == PointerDeviceKind.touch && InkCanvas.penBusy)) return;
            _pointer = e.pointer;
            _at(e);
          },
          onPointerMove: (e) => e.pointer == _pointer ? _at(e) : null,
          onPointerUp: _end,
          onPointerCancel: _end,
          child: widget.child,
        ),
      );
}

/// 재생바 같은 막대: 아무 데나 대면 그 값이 되고, 끄는 대로 바로 바뀐다.
class InkSlider extends StatelessWidget {
  const InkSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onDone,
    this.ease = 1,
  });
  final String label;
  final double value, min, max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onDone;

  /// 1 보다 크면 작은 값 쪽이 넓다.
  final double ease;

  /// 손잡이 반지름 = 막대 양 끝에서 안쪽으로 들어온 만큼.
  static const double inset = 11;

  double get _t => math.pow(((value - min) / (max - min)).clamp(0.0, 1.0), 1 / ease).toDouble();
  double _valueAt(double t) => min + (max - min) * math.pow(t.clamp(0.0, 1.0), ease);

  void _step(double d) {
    onChanged(_valueAt(_t + d));
    onDone?.call();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        slider: true,
        label: label,
        value: value.toStringAsFixed(1),
        increasedValue: _valueAt(_t + .1).toStringAsFixed(1),
        decreasedValue: _valueAt(_t - .1).toStringAsFixed(1),
        onIncrease: () => _step(.1),
        onDecrease: () => _step(-.1),
        child: Scrub(
          onScrub: (p, size) => onChanged(_valueAt((p.dx - inset) / math.max(1, size.width - inset * 2))),
          onDone: onDone,
          child: SizedBox(height: kInkHit, child: CustomPaint(size: Size.infinite, painter: _SliderPainter(_t))),
        ),
      );
}

/// 왼쪽은 가늘고 오른쪽은 굵은 막대.
class _SliderPainter extends CustomPainter {
  _SliderPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = InkSlider.inset;
    final y = size.height / 2;
    const a = 1.2, b = 4.0; // 양 끝의 반 두께
    final l = inset - 4, r = size.width - inset + 4;
    final track = Path()
      ..moveTo(l, y - a)
      ..lineTo(r, y - b)
      ..arcToPoint(Offset(r, y + b), radius: const Radius.circular(b))
      ..lineTo(l, y + a)
      ..arcToPoint(Offset(l, y - a), radius: const Radius.circular(a))
      ..close();
    final x = inset + t * (size.width - inset * 2);
    canvas.drawPath(track, Paint()..color = AppColors.line);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, x, size.height));
    canvas.drawPath(track, Paint()..color = AppColors.accent);
    canvas.restore();
    canvas.drawCircle(Offset(x, y), inset, Paint()..color = AppColors.accent);
    canvas.drawCircle(Offset(x, y), inset - 2, Paint()..color = AppColors.surface);
  }

  @override
  bool shouldRepaint(_SliderPainter old) => old.t != t;
}

// ==================================================================== 견본 그림
/// 진짜 필기와 같은 붓([StrokeRenderer])으로 그은 짧은 획.
class StrokeSamplePainter extends CustomPainter {
  StrokeSamplePainter(
      {required this.tool,
      required this.pen,
      required this.color,
      required this.width,
      required this.scale,
      this.short = false});
  final InkTool tool;
  final PenKind pen;
  final int color;

  /// 종이 단위 굵기와, 종이 1 이 화면 몇 픽셀인지.
  final double width, scale;
  final bool short;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width / scale, h = size.height / scale;
    canvas.save();
    canvas.scale(scale);
    if (tool == InkTool.highlighter) {
      _draw(canvas, InkTool.highlighter, color, width, _straight(w, h));
      _draw(canvas, InkTool.pen, AppColors.ink.toARGB32(), 2.6 / scale, _wave(w, h * .44, h * .5));
    } else {
      _draw(canvas, tool, color, width, short ? _hook(w, h) : _wave(w, h * .66, h * .5));
    }
    canvas.restore();
  }

  void _draw(Canvas canvas, InkTool tool, int color, double width, List<InkPoint> pts) => StrokeRenderer.paint(
      canvas, InkStroke(id: 'sample', tool: tool, pen: pen, color: color, width: width, startedAt: 0, points: pts));

  List<InkPoint> _straight(double w, double h) => [
        for (var i = 0; i <= 24; i++)
          InkPoint(w * (.12 + .76 * i / 24), h * .52 + math.sin(i / 24 * 5) * h * .015, .6, i * 9)
      ];

  /// 옆으로 이어지는 고리 모양 글씨 (높이 [tall], 가운데 [mid]).
  List<InkPoint> _wave(double w, double tall, double mid) {
    const n = 180, turns = 6.0;
    final out = <InkPoint>[];
    for (var i = 0; i <= n; i++) {
      final t = i / n, a = t * turns * 2 * math.pi;
      final r = tall / 2 * math.min(1, .3 + t * 5) * (1 - .3 * t);
      final press = (.55 - .33 * math.sin(a)) * math.min(1.0, .3 + (1 - t) * 6);
      out.add(InkPoint(w * (.12 + .76 * t) + math.cos(a) * r * .72, mid - math.sin(a) * r, press, i * 8));
    }
    return out;
  }

  /// 펜 고르는 칸의 짧은 획: 물결 하나를 눌렀다 빼며 긋는다.
  List<InkPoint> _hook(double w, double h) {
    const n = 46;
    return [
      for (var i = 0; i <= n; i++)
        InkPoint(w * (.1 + .8 * i / n), h * (.5 + .3 * math.sin(i / n * 2 * math.pi + 2.6)),
            .22 + .7 * math.sin(math.pi * math.pow(i / n, .8)), i * 8)
    ];
  }

  @override
  bool shouldRepaint(StrokeSamplePainter old) =>
      old.tool != tool ||
      old.pen != pen ||
      old.color != color ||
      old.width != width ||
      old.scale != scale ||
      old.short != short;
}

/// 지우개 동그라미를 실제 크기로. 밑의 글씨가 종류대로 지워진 모습을 같이 보여 준다
/// (획 지우개는 닿은 획이 통째로, 부분 지우개는 동그라미 안만).
class _EraserPreview extends CustomPainter {
  _EraserPreview(this.diameter, this.mode);
  final double diameter;
  final EraserMode mode;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.center(Offset.zero);
    final r = diameter / 2;
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final pts in _writing()) {
      final hit = mode == EraserMode.stroke && pts.any((p) => p.distance <= r + 1);
      StrokeRenderer.paint(
          canvas,
          InkStroke(
              id: 'sample',
              tool: InkTool.pen,
              pen: PenKind.ballpoint,
              color: (hit ? AppColors.line : AppColors.inkSoft).toARGB32(),
              width: 2.6,
              startedAt: 0,
              points: [
                for (var i = 0; i < pts.length; i++) InkPoint(pts[i].dx + mid.dx, pts[i].dy + mid.dy, .6, i * 8)
              ]));
    }
    if (mode == EraserMode.area) canvas.drawCircle(mid, r, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
    canvas.drawCircle(mid, r, Paint()..color = AppColors.accent.withValues(alpha: .07));
    canvas.drawCircle(
        mid,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = AppColors.accent);
  }

  /// 가운데를 (0,0) 으로 둔 손글씨 "3x = y + 8". y 가 동그라미 가운데에 온다.
  static List<List<Offset>> _writing() {
    List<Offset> arc(double x, double y, double rx, double ry, double from, double to) => [
          for (var i = 0; i <= 16; i++)
            Offset(x + rx * math.cos((from + (to - from) * i / 16) * math.pi),
                y + ry * math.sin((from + (to - from) * i / 16) * math.pi))
        ];
    List<Offset> line(double x, double y, double x2, double y2) =>
        [for (var i = 0; i <= 12; i++) Offset(x + (x2 - x) * i / 12, y + (y2 - y) * i / 12)];
    return [
      [...arc(-94, -8, 7, 8, -.8, .5), ...arc(-94, 8, 8, 8, -.5, .8)],
      line(-74, -7, -58, 12),
      line(-58, -7, -74, 12),
      line(-39, -2, -23, -3),
      line(-39, 7, -23, 6),
      [...arc(-1, -6, 7, 9, 1, 0), ...line(6, -8, 6, 13), ...arc(-1, 14, 7, 8, 0, .85)],
      line(28, 2, 45, 1),
      line(36.5, -7, 36.5, 10),
      [...arc(74, -8, 6.5, 7.5, .5, 2.5), ...arc(74, 7, 7.5, 7.5, -.5, 1.5)],
    ];
  }

  @override
  bool shouldRepaint(_EraserPreview old) => old.diameter != diameter || old.mode != mode;
}

/// 색 동그라미 — 고른 색은 가는 테두리를 두른다.
class InkSwatchDot extends StatelessWidget {
  const InkSwatchDot({super.key, required this.color, required this.selected});
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
        width: 32,
        height: 32,
        padding: const EdgeInsets.all(3.6),
        decoration: BoxDecoration(
            shape: BoxShape.circle, border: Border.all(color: selected ? AppColors.ink : Colors.transparent, width: 1.4)),
        child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: 1), shape: BoxShape.circle)),
      );
}

/// 굵기 견본: 짧은 빗금. 고른 것은 옅은 바탕.
class _WidthMark extends StatelessWidget {
  const _WidthMark({required this.width, required this.color, required this.selected});
  final double width;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: selected ? AppColors.accentSoft : null, borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
        child: Transform.rotate(
          angle: -math.pi / 5,
          child: Container(
              width: 22,
              height: width.clamp(1.5, 13),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7))),
        ),
      );
}

// ==================================================================== 도구줄의 단추
/// 도구줄에 바로 보이는 색 (펜이면 펜 색, 형광펜이면 형광펜 색).
extension InkQuickColors on InkController {
  bool get _hl => tool == InkTool.highlighter;
  int get quickColor => _hl ? settings.highlighterColor : settings.penColor;

  /// 색 [n] 개. 지금 쓰는 색은 언제나 들어 있다.
  List<int> quickColors(int n) {
    final all = _hl ? InkSettings.highlighterPalette : settings.palette;
    // 기본 펜 색은 남색·검정·파랑·빨강 순서라 비슷한 검정은 건너뛴다 (선택 판에는 다 있다)
    final out = [for (var i = 0; i < all.length; i++) if (_hl || i != 1) all[i]].take(n).toList();
    if (out.isNotEmpty && !out.contains(quickColor)) out[out.length - 1] = quickColor;
    return out;
  }

  void pickQuickColor(int col, VoidCallback onSettingsChanged) {
    if (_hl) {
      settings.highlighterColor = col;
    } else {
      settings.penColor = col;
      tool = InkTool.pen; // 지우개·올가미를 쓰다 색을 고르면 바로 쓸 수 있게
    }
    onSettingsChanged();
    notifySettingsChanged();
  }
}

class InkToolButton extends StatelessWidget {
  const InkToolButton({
    super.key,
    required this.label,
    required this.size,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.opens,
  });
  final String label;
  final Size size;
  final void Function(BuildContext button)? onTap;
  final Widget child;
  final bool selected;

  /// 고른 도구를 한 번 더 누르면 판이 열리는 쪽 (작은 꺾쇠로 알린다).
  final AxisDirection? opens;

  @override
  Widget build(BuildContext context) {
    final tap = onTap, to = opens;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: tap != null,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: PalmGuard.wrap(tap == null ? null : () => tap(context)),
          child: SizedBox.fromSize(
            size: size,
            child: Stack(alignment: Alignment.center, children: [
              child,
              if (selected && to != null)
                Align(
                  alignment: switch (to) {
                    AxisDirection.left => Alignment.centerLeft,
                    AxisDirection.up => Alignment.topCenter,
                    AxisDirection.down => Alignment.bottomCenter,
                    AxisDirection.right => Alignment.centerRight,
                  },
                  child: Icon(
                      switch (to) {
                        AxisDirection.left => Icons.chevron_left_rounded,
                        AxisDirection.up => Icons.keyboard_arrow_up_rounded,
                        AxisDirection.down => Icons.keyboard_arrow_down_rounded,
                        AxisDirection.right => Icons.chevron_right_rounded,
                      },
                      size: 14,
                      color: AppColors.accent),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ==================================================================== 판의 뼈대
/// 선택 판: 모서리가 둥근 흰 판. 크면 안에서 넘겨 본다.
class InkPanelBox extends StatelessWidget {
  const InkPanelBox({super.key, required this.width, required this.child});
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOut,
        builder: (context, v, child) => Opacity(opacity: v, child: child),
        child: Container(
          key: const Key('rail-panel'),
          width: width,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.lineStrong, width: .8),
              borderRadius: BorderRadius.circular(AppTheme.radiusLarge)),
          child: SingleChildScrollView(padding: const EdgeInsets.all(11), child: child),
        ),
      );
}

/// 판을 놓는 자리. 화면 밖으로 나가지 않고, 낮으면 남은 높이에 맞춘다.
class InkPanelLayout extends SingleChildLayoutDelegate {
  /// [side]: 도구줄의 왼쪽 (오른쪽 끝에서 [margin]).
  /// [above]: 도구줄의 위 (아래 끝에서 [margin]). [below]: 도구줄의 아래 (위 끝에서 [margin]).
  const InkPanelLayout.side({required this.anchor, required this.margin})
      : _place = 0,
        safe = EdgeInsets.zero;
  const InkPanelLayout.above({required this.anchor, required this.margin})
      : _place = 1,
        safe = EdgeInsets.zero;
  const InkPanelLayout.below({required this.anchor, required this.margin, this.safe = EdgeInsets.zero}) : _place = 2;

  final int _place;
  final Offset anchor;
  final double margin;
  final EdgeInsets safe;
  static const _gap = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - _gap * 2 - (_place == 0 ? margin : safe.horizontal)),
        maxHeight: math.max(0, constraints.maxHeight - _gap * 2 - (_place == 0 ? 0 : margin) - safe.bottom),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double fit(double v, double min, double max) => v.clamp(min, math.max(min, max));
    final x = fit(anchor.dx - child.width / 2, safe.left + _gap, size.width - safe.right - child.width - _gap);
    return switch (_place) {
      0 => Offset(
          size.width - margin - child.width, fit(anchor.dy - child.height / 2, _gap, size.height - child.height - _gap)),
      1 => Offset(x, math.max(_gap, size.height - margin - child.height - _gap)),
      _ => Offset(x, margin + _gap),
    };
  }

  @override
  bool shouldRelayout(InkPanelLayout old) =>
      old._place != _place || old.anchor != anchor || old.margin != margin || old.safe != safe;
}

class _PanelLine extends StatelessWidget {
  const _PanelLine();
  @override
  Widget build(BuildContext context) =>
      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8), color: AppColors.line);
}

class _PanelTap extends StatelessWidget {
  const _PanelTap(
      {super.key, required this.label, required this.onTap, required this.child, this.selected = false, this.onLongPress});
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: PalmGuard.wrap(onTap),
          onLongPress: PalmGuard.wrap(onLongPress),
          child: SizedBox(width: kInkHit, height: kInkHit, child: Center(child: child)),
        ),
      );
}

class _PanelRow extends StatelessWidget {
  const _PanelRow({
    super.key,
    required this.label,
    required this.onTap,
    this.color = AppColors.ink,
    this.selected = false,
    this.center = false,
    this.trailing,
  });
  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool selected;
  final bool center;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final fg = selected && trailing == null ? AppColors.accent : color;
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: PalmGuard.wrap(onTap),
        child: Container(
          constraints: const BoxConstraints(minHeight: kInkHit),
          padding: EdgeInsets.symmetric(horizontal: center ? 0 : 8),
          decoration: center && selected
              ? BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(AppTheme.radiusSmall))
              : null,
          child: Row(mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
            Flexible(
              fit: trailing == null ? FlexFit.loose : FlexFit.tight,
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: fg)),
            ),
            if (trailing != null)
              Text(trailing!,
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600, color: selected ? AppColors.accent : AppColors.inkMuted)),
          ]),
        ),
      ),
    );
  }
}
