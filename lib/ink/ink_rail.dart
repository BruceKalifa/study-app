import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../services/pencil.dart';
import 'ink_controller.dart';
import 'ink_glyph.dart';
import 'ink_model.dart';
import 'ink_tool_panels.dart';

export 'ink_tool_panels.dart' show PalmGuard, RailAction;

/// 필기 화면과 그 옆에 붙는 한 줄짜리 도구.
///
/// 도구는 [child](종이)를 가리지 않고 제자리를 차지한다. 고른 도구는 색으로만 표시하고,
/// 고른 도구를 한 번 더 누르면 옆으로 작은 선택 판([InkToolPanel])이 열린다. 나머지는 맨 끝 "더보기".
/// [axis] 가 세로면 오른쪽 끝에 세로로, 가로면(폰) 종이 아래에 가로로 놓인다.
/// 도중에 바뀌어도 종이와 고른 도구는 그대로고, 열려 있던 판만 닫는다.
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
  static const double hit = kInkHit;

  @override
  State<InkSideTools> createState() => _InkSideToolsState();
}

class _InkSideToolsState extends State<InkSideTools> {
  final GlobalKey _stack = GlobalKey();

  /// 도구줄이 옆에서 아래로 옮겨 가도 종이가 새로 만들어지지 않게.
  final GlobalKey _paper = GlobalKey();
  InkPanel? _open;
  Offset _anchor = Offset.zero;
  Size? _screen;

  InkController get c => widget.controller;
  InkSettings get s => c.settings;
  bool get _vertical => widget.axis == Axis.vertical;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if (_screen != null && _screen != size) _open = null; // 접거나 돌리면 판이 가리키던 자리가 달라진다
    _screen = size;
  }

  @override
  void didUpdateWidget(InkSideTools old) {
    super.didUpdateWidget(old);
    if (old.axis != widget.axis || old.controller != widget.controller) _open = null;
  }

  void _close() {
    if (_open != null) setState(() => _open = null);
  }

  void _toggle(InkPanel p, BuildContext button) {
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
  void _pick(InkTool t, InkPanel p, BuildContext button) {
    if (c.tool == t) return _toggle(p, button);
    c.tool = t;
    if (p == InkPanel.lasso) {
      _toggle(p, button); // 처음 쓰는 사람도 알게 쓰는 법을 한 번 보여 준다
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PalmGuard(
      child: ListenableBuilder(
        listenable: c,
        child: Listener(key: _paper, onPointerDown: (_) => _close(), child: widget.child),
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
                  delegate: _vertical
                      ? InkPanelLayout.side(anchor: _anchor, margin: InkSideTools.thickness)
                      : InkPanelLayout.above(
                          anchor: _anchor,
                          margin: InkSideTools.thickness - 8 + (footer == null ? 0 : InkSideTools.hit + 4)),
                  child: panel,
                ),
              ),
          ]);
        },
      ),
    );
  }

  Widget? _panel() {
    final open = _open;
    if (c.selection.isNotEmpty && open != InkPanel.more) return InkSelectionPanel(controller: c);
    return open == null
        ? null
        : InkToolPanel(
            key: ValueKey(open),
            panel: open,
            controller: c,
            onSettingsChanged: widget.onSettingsChanged,
            onClose: _close,
            onResetView: widget.onResetView,
            actions: widget.actions);
  }

  // ---------------------------------------------------------------- 한 줄 도구
  Widget _rail() => LayoutBuilder(builder: (context, box) {
        const hit = InkSideTools.hit, tail = 4.0;
        final long = (_vertical ? box.maxHeight : box.maxWidth) - (_vertical ? tail : 0);
        // 도구 여섯(더보기까지)이 먼저다. 남는 자리에 색을 놓고, 그래도 남으면 사이를 벌린다.
        final gap = _vertical && long >= hit * 7 + 10 ? 10.0 : 0.0;
        final room = ((long - gap - hit * 6) / hit).floor().clamp(0, _vertical && long > 760 ? 5 : 3);
        final step = _vertical ? ((long - gap) / (6 + room)).clamp(hit, 58.0) : hit;
        final color = _vertical ? step.clamp(hit, 48.0) : hit;
        final tools = <Widget>[
          _tool(InkGlyphKind.pen, '펜 · ${penName(s.penKind)}', InkTool.pen, InkPanel.pen, step, tip: s.penColor),
          _tool(InkGlyphKind.highlighter, '형광펜', InkTool.highlighter, InkPanel.highlighter, step,
              tip: s.highlighterColor),
          _tool(InkGlyphKind.eraser, kEraserHint, InkTool.eraser, InkPanel.eraser, step),
          _tool(InkGlyphKind.lasso, '올가미 선택', InkTool.lasso, InkPanel.lasso, step),
          InkToolButton(
            key: const Key('rail-undo'),
            label: '실행 취소 (두 손가락 탭)',
            size: _size(step),
            onTap: c.canUndo ? (_) => c.undo() : null,
            child: InkGlyph(InkGlyphKind.undo, color: c.canUndo ? AppColors.ink : AppColors.lineStrong),
          ),
          if (room > 0) SizedBox(height: gap),
          for (final col in c.quickColors(room))
            InkToolButton(
              key: Key('rail-color-${col.toRadixString(16)}'),
              label: '색',
              size: _size(color),
              onTap: (_) => c.pickQuickColor(col, widget.onSettingsChanged),
              child: InkSwatchDot(color: Color(col), selected: c.quickColor == col),
            ),
        ];
        final more = InkToolButton(
          key: const Key('rail-more'),
          label: '더보기',
          size: _size(step),
          onTap: (b) => _toggle(InkPanel.more, b),
          child: Icon(Icons.more_horiz_rounded,
              size: 26, color: _open == InkPanel.more ? AppColors.accent : AppColors.ink),
        );
        return Flex(direction: widget.axis, children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                scrollDirection: widget.axis,
                child: Flex(direction: widget.axis, mainAxisSize: MainAxisSize.min, children: tools),
              ),
            ),
          ),
          more,
          if (_vertical) const SizedBox(height: tail),
        ]);
      });

  Size _size(double step) => _vertical ? Size(InkSideTools.thickness, step) : Size(step, InkSideTools.thickness - 8);

  Widget _tool(InkGlyphKind kind, String label, InkTool tool, InkPanel panel, double step, {int? tip}) => InkToolButton(
        key: Key('rail-${tool.name}'),
        label: label,
        size: _size(step),
        selected: c.tool == tool,
        opens: _vertical ? AxisDirection.left : AxisDirection.up,
        onTap: (b) => _pick(tool, panel, b),
        child: InkGlyph(kind,
            pen: s.penKind,
            color: c.tool == tool ? AppColors.accent : AppColors.ink,
            tip: tip == null ? null : Color(tip).withValues(alpha: 1)),
      );
}
