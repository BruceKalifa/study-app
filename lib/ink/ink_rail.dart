import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'function_sheet.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'ink_glyph.dart';
import 'ink_model.dart';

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
  const RailAction({this.key, required this.icon, required this.label, this.onTap, this.color});
  final Key? key;
  final IconData icon;
  final String label;

  /// null 이면 누르는 것이 아니라 상태를 알려 주는 줄.
  final VoidCallback? onTap;
  final Color? color;
}

enum _Panel { pen, highlighter, eraser, lasso, more }

/// 필기 화면과 그 옆에 붙는 한 줄짜리 도구.
///
/// 도구는 [child](종이)를 가리지 않고 제자리를 차지한다. 고른 도구는 색으로만 표시하고,
/// 고른 도구를 한 번 더 누르면 옆으로 작은 선택 판(굵기·색·종류)이 열린다. 나머지는 맨 끝 "더보기".
/// [axis] 가 세로면 오른쪽 끝에 세로로, 가로면(폰) 종이 아래에 가로로 놓인다.
class InkSideTools extends StatefulWidget {
  const InkSideTools({
    super.key,
    required this.controller,
    required this.onSettingsChanged,
    required this.child,
    this.footer,
    this.axis = Axis.vertical,
    this.onResetView,
    this.actions = const [],
  });

  final InkController controller;
  final VoidCallback onSettingsChanged;
  final Widget child;

  /// 종이 아래 한 줄 (문제 번호 · 시간 · 이전 · 다음).
  final Widget? footer;
  final Axis axis;
  final VoidCallback? onResetView;
  final List<RailAction> actions;

  static const double thickness = 64;

  /// 누르는 자리의 최소 크기.
  static const double hit = 44;

  @override
  State<InkSideTools> createState() => _InkSideToolsState();
}

class _InkSideToolsState extends State<InkSideTools> {
  final GlobalKey _stack = GlobalKey();
  _Panel? _open;
  Offset _anchor = Offset.zero;

  InkController get c => widget.controller;
  InkSettings get s => c.settings;
  bool get _vertical => widget.axis == Axis.vertical;

  void _close() {
    if (_open != null) setState(() => _open = null);
  }

  void _toggle(_Panel p, BuildContext button) {
    if (_open == p) return _close();
    setState(() {
      _open = p;
      _anchor = _centerOf(button);
    });
  }

  Offset _centerOf(BuildContext button) {
    final box = button.findRenderObject(), stack = _stack.currentContext?.findRenderObject();
    if (box is! RenderBox || stack is! RenderBox) return Offset.zero;
    return stack.globalToLocal(box.localToGlobal(box.size.center(Offset.zero)));
  }

  /// 도구 고르기. 이미 고른 도구면 그 도구의 선택 판을 연다.
  void _pick(InkTool t, _Panel p, BuildContext button) {
    if (c.tool == t) return _toggle(p, button);
    c.tool = t;
    if (p == _Panel.lasso) {
      _toggle(p, button); // 처음 쓰는 사람도 알게 쓰는 법을 한 번 보여 준다
    } else {
      _close();
    }
  }

  void _set(VoidCallback change) {
    change();
    widget.onSettingsChanged();
    c.notifySettingsChanged();
  }

  bool get _highlighting => c.tool == InkTool.highlighter;
  List<int> get _colors => _highlighting ? InkSettings.highlighterPalette : s.palette;
  int get _color => _highlighting ? s.highlighterColor : s.penColor;

  void _setColor(int col) => _set(() {
        if (_highlighting) {
          s.highlighterColor = col;
        } else {
          s.penColor = col;
          c.tool = InkTool.pen; // 지우개·올가미를 쓰다 색을 고르면 바로 쓸 수 있게
        }
      });

  /// 줄에 바로 보이는 색 [n] 개. 지금 쓰는 색은 언제나 들어 있다.
  List<int> _quickColors(int n) {
    final all = _colors;
    // 기본 펜 색은 남색·검정·파랑·빨강 순서라 비슷한 검정은 건너뛴다 (선택 판에는 다 있다)
    final order = [for (var i = 0; i < all.length; i++) if (_highlighting || i != 1) all[i]];
    final out = order.take(n).toList();
    if (out.isNotEmpty && !out.contains(_color)) out[out.length - 1] = _color;
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return PalmGuard(
      child: ListenableBuilder(
        listenable: c,
        child: Listener(onPointerDown: (_) => _close(), child: widget.child),
        builder: (context, child) {
          final paper = Expanded(child: child!);
          final footer = widget.footer;
          final body = _vertical
              ? Row(children: [
                  Expanded(child: Column(children: [paper, if (footer != null) footer])),
                  SizedBox(width: InkSideTools.thickness, child: _rail()),
                ])
              : Column(children: [
                  paper,
                  SizedBox(height: InkSideTools.thickness - 8, child: _rail()),
                  if (footer != null) footer,
                ]);
          final panel = _panel();
          return Stack(key: _stack, children: [
            Positioned.fill(child: body),
            if (panel != null)
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _PanelLayout(
                      vertical: _vertical,
                      anchor: _anchor,
                      margin: _vertical
                          ? InkSideTools.thickness
                          : InkSideTools.thickness - 8 + (footer == null ? 0 : InkSideTools.hit + 4)),
                  child: panel,
                ),
              ),
          ]);
        },
      ),
    );
  }

  // ---------------------------------------------------------------- 한 줄 도구
  Widget _rail() => LayoutBuilder(builder: (context, box) {
        final long = _vertical ? box.maxHeight : box.maxWidth;
        final step = _vertical ? 58.0 : InkSideTools.hit;
        final room = ((long - InkSideTools.hit * 6) / InkSideTools.hit).floor().clamp(1, 3);
        final tools = <Widget>[
          _tool(InkGlyphKind.pen, '펜', InkTool.pen, _Panel.pen, step),
          _tool(InkGlyphKind.highlighter, '형광펜', InkTool.highlighter, _Panel.highlighter, step,
              under: Color(s.highlighterColor).withValues(alpha: 1)),
          _tool(InkGlyphKind.eraser, '지우개 (S펜 버튼을 누른 채 써도 지워져요)', InkTool.eraser, _Panel.eraser, step),
          _tool(InkGlyphKind.lasso, '올가미 선택', InkTool.lasso, _Panel.lasso, step),
          _RailButton(
            key: const Key('rail-undo'),
            label: '실행 취소 (두 손가락 탭)',
            step: step,
            vertical: _vertical,
            onTap: c.canUndo ? (_) => c.undo() : null,
            child: InkGlyph(InkGlyphKind.undo, color: c.canUndo ? AppColors.ink : AppColors.lineStrong),
          ),
          if (_vertical) const SizedBox(height: 10),
          for (final col in _quickColors(room))
            _RailButton(
              key: Key('rail-color-${col.toRadixString(16)}'),
              label: '색',
              step: _vertical ? 48 : InkSideTools.hit,
              vertical: _vertical,
              onTap: (_) => _setColor(col),
              child: InkSwatchDot(color: Color(col), selected: _color == col),
            ),
        ];
        final more = _RailButton(
          key: const Key('rail-more'),
          label: '더보기',
          step: step,
          vertical: _vertical,
          onTap: (b) => _toggle(_Panel.more, b),
          child: Icon(Icons.more_horiz_rounded,
              size: 26, color: _open == _Panel.more ? AppColors.accent : AppColors.ink),
        );
        final list = Center(
          child: SingleChildScrollView(
            scrollDirection: widget.axis,
            child: Flex(direction: widget.axis, mainAxisSize: MainAxisSize.min, children: tools),
          ),
        );
        return Flex(direction: widget.axis, children: [
          Expanded(child: list),
          more,
          if (_vertical) const SizedBox(height: 4),
        ]);
      });

  Widget _tool(InkGlyphKind kind, String label, InkTool tool, _Panel panel, double step, {Color? under}) {
    final on = c.tool == tool;
    return _RailButton(
      key: Key('rail-${tool.name}'),
      label: label,
      step: step,
      vertical: _vertical,
      selected: on,
      onTap: (b) => _pick(tool, panel, b),
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
        InkGlyph(kind, color: on ? AppColors.accent : AppColors.ink),
        if (under != null) Positioned(bottom: -7, child: Container(width: 26, height: 3, color: under)),
      ]),
    );
  }

  // ---------------------------------------------------------------- 선택 판
  Widget? _panel() {
    if (c.selection.isNotEmpty && _open != _Panel.more) return _PanelBox(width: 236, child: _selection());
    return switch (_open) {
      null => null,
      _Panel.pen => _PanelBox(width: 208, child: _strokeOptions(s.palette, const [2.0, 3.2, 5.0, 8.0], s.penWidth, 1)),
      _Panel.highlighter => _PanelBox(
          width: 208,
          child: _strokeOptions(InkSettings.highlighterPalette, const [14.0, 22.0, 34.0], s.highlighterWidth, 4)),
      _Panel.eraser => _PanelBox(width: 208, child: _eraserOptions()),
      _Panel.lasso => const _PanelBox(
          width: 236,
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Text('필기를 둘러 그려서 선택하세요.\n선택한 필기는 끌어서 옮길 수 있어요.', style: _muted),
          )),
      _Panel.more => _PanelBox(width: 284, child: _more()),
    };
  }

  static const _muted = TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft, fontWeight: FontWeight.w500);

  Widget _swatches(List<int> colors, int? current, ValueChanged<int> onPick) => Wrap(children: [
        for (final col in colors)
          _PanelTap(
            key: Key('panel-color-${col.toRadixString(16)}'),
            label: '색',
            selected: current == col,
            onTap: () => onPick(col),
            child: InkSwatchDot(color: Color(col), selected: current == col),
          ),
      ]);

  Widget _widths(List<double> widths, double current, double per, Color color, ValueChanged<double> onPick) =>
      Wrap(children: [
        for (final w in widths)
          _PanelTap(
            key: Key('panel-width-$w'),
            label: '굵기',
            selected: (current - w).abs() < 0.01,
            onTap: () => onPick(w),
            child: _WidthMark(width: w / per, color: color, selected: (current - w).abs() < 0.01),
          ),
      ]);

  Widget _strokeOptions(List<int> colors, List<double> widths, double width, double per) =>
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _swatches(colors, _color, _setColor),
        const SizedBox(height: 6),
        _widths(widths, width, per, Color(_color).withValues(alpha: 1),
            (w) => _set(() => _highlighting ? s.highlighterWidth = w : s.penWidth = w)),
      ]);

  Widget _eraserOptions() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (mode, label) in [(EraserMode.stroke, '획 지우개'), (EraserMode.area, '부분 지우개')])
          _PanelRow(
              label: label, selected: s.eraserMode == mode, onTap: () => _set(() => s.eraserMode = mode)),
        const SizedBox(height: 4),
        _widths(const [12.0, 22.0, 44.0], s.eraserSize, 4, AppColors.inkMuted, (w) => _set(() => s.eraserSize = w)),
      ]);

  Widget _selection() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 2), child: Text('${c.selection.length}개 선택됨', style: _muted)),
        _swatches(s.palette.take(5).toList(), null, c.recolorSelection),
        Row(children: [
          for (final (label, fn, color) in [
            ('복제', c.duplicateSelection, AppColors.ink),
            ('삭제', c.deleteSelection, AppColors.wrong),
            ('해제', () => c.clearSelection(), AppColors.ink),
          ])
            Expanded(child: _PanelRow(label: label, color: color, onTap: fn)),
        ]),
      ]);

  Widget _more() {
    VoidCallback thenClose(VoidCallback f) => () {
          _close();
          f();
        };
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in widget.actions)
        _PanelRow(
            key: a.key,
            icon: a.icon,
            label: a.label,
            color: a.color ?? AppColors.ink,
            onTap: a.onTap == null ? null : thenClose(a.onTap!)),
      if (widget.actions.isNotEmpty) const _PanelLine(),
      _PanelRow(
          key: const Key('rail-redo'),
          leading: InkGlyph(InkGlyphKind.redo, size: 21, color: c.canRedo ? AppColors.ink : AppColors.lineStrong),
          label: '다시 실행 (세 손가락 탭)',
          color: c.canRedo ? AppColors.ink : AppColors.lineStrong,
          onTap: c.canRedo ? c.redo : null), // 여러 번 누를 수 있게 판을 닫지 않는다
      _PanelRow(
          icon: Icons.show_chart_rounded, label: '함수 그리기', onTap: thenClose(() => showFunctionSheet(context, c))),
      if (widget.onResetView != null)
        _PanelRow(icon: Icons.fit_screen_outlined, label: '화면 맞춤', onTap: thenClose(widget.onResetView!)),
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
              child: _PanelRow(
                  label: label, center: true, selected: s.paper == ps, onTap: () => _set(() => s.paper = ps))),
      ]),
      _check('손가락으로 쓰기', s.fingerDraws, () => s.fingerDraws = !s.fingerDraws),
      _check('멈추면 도형으로', s.holdToStraighten, () => s.holdToStraighten = !s.holdToStraighten),
      _check('원·삼각형·사각형도 맞추기', s.shapeSnap, () => s.shapeSnap = !s.shapeSnap),
      _check('필압 사용', s.pressure, () => s.pressure = !s.pressure),
      const _PanelLine(),
      _PanelRow(
          key: const Key('rail-clear'),
          icon: Icons.delete_outline_rounded,
          label: '이 페이지 필기 모두 지우기',
          color: AppColors.wrong,
          onTap: thenClose(c.clearAll)),
    ]);
  }

  Widget _check(String label, bool on, VoidCallback flip) =>
      _PanelRow(label: label, selected: on, trailing: on ? '켬' : '끔', onTap: () => _set(flip));
}

/// 색 동그라미 — 고른 색은 가는 테두리를 두른다.
class InkSwatchDot extends StatelessWidget {
  const InkSwatchDot({super.key, required this.color, required this.selected});
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        padding: const EdgeInsets.all(3.4),
        decoration: BoxDecoration(
            shape: BoxShape.circle, border: Border.all(color: selected ? AppColors.ink : Colors.transparent, width: 1.2)),
        child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: 1), shape: BoxShape.circle)),
      );
}

/// 굵기 견본: 실제로 그어지는 느낌의 짧은 선, 고른 것은 아래에 파란 줄.
class _WidthMark extends StatelessWidget {
  const _WidthMark({required this.width, required this.color, required this.selected});
  final double width;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: 44,
      child: Stack(alignment: Alignment.center, children: [
        Transform.rotate(
          angle: -math.pi / 5,
          child: Container(
              width: 24,
              height: width.clamp(1.5, 12),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6))),
        ),
        if (selected) Positioned(bottom: 3, child: Container(width: 20, height: 2, color: AppColors.accent)),
      ]));
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    super.key,
    required this.label,
    required this.step,
    required this.vertical,
    required this.onTap,
    required this.child,
    this.selected = false,
  });
  final String label;
  final double step;
  final bool vertical;
  final void Function(BuildContext button)? onTap;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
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
          child: SizedBox(
            width: vertical ? InkSideTools.thickness : step,
            height: vertical ? step : InkSideTools.thickness - 8,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

/// 선택 판: 흰 바탕에 가는 선 하나. 크면 안에서 넘겨 본다.
class _PanelBox extends StatelessWidget {
  const _PanelBox({required this.width, required this.child});
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('rail-panel'),
        width: width,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.lineStrong)),
        child: SingleChildScrollView(child: child),
      );
}

class _PanelLine extends StatelessWidget {
  const _PanelLine();
  @override
  Widget build(BuildContext context) =>
      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8), color: AppColors.line);
}

class _PanelTap extends StatelessWidget {
  const _PanelTap({super.key, required this.label, required this.onTap, required this.child, this.selected = false});
  final String label;
  final VoidCallback? onTap;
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
          child: SizedBox(width: InkSideTools.hit, height: InkSideTools.hit, child: Center(child: child)),
        ),
      );
}

class _PanelRow extends StatelessWidget {
  const _PanelRow({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.color = AppColors.ink,
    this.selected = false,
    this.center = false,
    this.trailing,
  });
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Widget? leading;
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkSideTools.hit),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: center ? 0 : 8),
            child: Row(mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
              if (icon != null || leading != null) ...[
                leading ?? Icon(icon, size: 21, color: fg),
                const SizedBox(width: 12),
              ],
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
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: selected ? AppColors.accent : AppColors.inkMuted)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 누른 도구 옆(세로줄) 또는 위(가로줄)에 판을 놓되 화면 밖으로 나가지 않게.
class _PanelLayout extends SingleChildLayoutDelegate {
  _PanelLayout({required this.vertical, required this.anchor, required this.margin});
  final bool vertical;
  final Offset anchor;

  /// 도구줄이 차지하는 두께.
  final double margin;
  static const _gap = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
        maxWidth: math.max(0, c.maxWidth - _gap * 2 - (vertical ? margin : 0)),
        maxHeight: math.max(0, c.maxHeight - _gap * 2 - (vertical ? 0 : margin)),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double fit(double v, double max) => v.clamp(_gap, math.max(_gap, max));
    return vertical
        ? Offset(size.width - margin - child.width, fit(anchor.dy - child.height / 2, size.height - child.height - _gap))
        : Offset(fit(anchor.dx - child.width / 2, size.width - child.width - _gap),
            math.max(_gap, size.height - margin - child.height - _gap));
  }

  @override
  bool shouldRelayout(_PanelLayout old) => old.vertical != vertical || old.anchor != anchor || old.margin != margin;
}
