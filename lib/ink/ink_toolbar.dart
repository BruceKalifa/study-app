import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../services/pencil.dart';
import 'function_sheet.dart';
import 'ink_controller.dart';
import 'ink_glyph.dart';
import 'ink_model.dart';
import 'ink_tool_panels.dart';

/// 종이 위쪽에 떠 있는 한 줄 도구 (개념 · 연습장 · 질문).
///
/// 옆 도구줄(InkSideTools)과 같은 그림과 같은 선택 판을 쓴다: 고른 도구를 한 번 더 누르면 판이
/// 아래로 열리고, 판 밖 어디든 대면 닫히면서 그 펜이 그대로 써진다.
class InkToolbar extends StatefulWidget {
  const InkToolbar({super.key, required this.controller, required this.onSettingsChanged, this.onResetView});

  final InkController controller;
  final VoidCallback onSettingsChanged;
  final VoidCallback? onResetView;

  static const double height = 56;

  @override
  State<InkToolbar> createState() => _InkToolbarState();
}

class _InkToolbarState extends State<InkToolbar> {
  final OverlayPortalController _portal = OverlayPortalController();
  final GlobalKey _bar = GlobalKey();
  InkPanel _panel = InkPanel.pen;
  Offset _anchor = Offset.zero;
  double _under = 0;
  Size? _screen;

  InkController get c => widget.controller;
  InkSettings get s => c.settings;
  InkPanel? get _open => _portal.isShowing ? _panel : null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if (_screen != null && _screen != size && _portal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _close() : null);
    }
    _screen = size;
  }

  void _close() {
    if (_portal.isShowing) setState(_portal.hide);
  }

  void _toggle(InkPanel p, BuildContext button) {
    if (_open == p) return _close();
    final overlay = Overlay.of(context).context.findRenderObject();
    final box = button.findRenderObject(), bar = _bar.currentContext?.findRenderObject();
    if (overlay is! RenderBox || box is! RenderBox || bar is! RenderBox) return;
    setState(() {
      _panel = p;
      _anchor = overlay.globalToLocal(box.localToGlobal(box.size.center(Offset.zero)));
      _under = overlay.globalToLocal(bar.localToGlobal(Offset(0, bar.size.height))).dy;
      _portal.show();
    });
  }

  void _pick(InkTool t, InkPanel p, BuildContext button) {
    if (c.tool == t) return _toggle(p, button);
    c.tool = t;
    p == InkPanel.lasso ? _toggle(p, button) : _close();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
        groupId: this,
        onTapOutside: (_) => _close(), // 누름을 먹지 않으므로 종이에 댄 펜은 바로 써진다
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => CustomSingleChildLayout(
            delegate: InkPanelLayout.below(anchor: _anchor, margin: _under, safe: MediaQuery.paddingOf(context)),
            child: TapRegion(
              groupId: this,
              child: PalmGuard(
                child: Material(
                  type: MaterialType.transparency,
                  child: ListenableBuilder(
                    listenable: c,
                    builder: (context, _) => InkToolPanel(
                        key: ValueKey(_panel),
                        panel: _panel,
                        controller: c,
                        onSettingsChanged: widget.onSettingsChanged,
                        onClose: _close,
                        onResetView: widget.onResetView,
                        redo: false),
                  ),
                ),
              ),
            ),
          ),
          child: PalmGuard(
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) => LayoutBuilder(builder: (context, box) => Center(child: _strip(box.maxWidth))),
            ),
          ),
        ),
      );

  static const _pad = 8.0;

  Widget _strip(double width) {
    const hit = kInkHit, fixed = 7 * hit + _pad * 2 + 2;
    final room = width - fixed;
    final roomy = room >= hit * 5 + 24; // 폰에서는 도구만, 색은 판에서 고른다
    final colors = roomy ? ((room - hit - 24) / hit).floor().clamp(0, 6) : 0;
    final left = c.selection.isNotEmpty
        ? _selection()
        : [
            _tool(InkGlyphKind.pen, '펜 · ${penName(s.penKind)}', InkTool.pen, InkPanel.pen, tip: s.penColor),
            _tool(InkGlyphKind.highlighter, '형광펜', InkTool.highlighter, InkPanel.highlighter, tip: s.highlighterColor),
            _tool(InkGlyphKind.eraser, kEraserHint, InkTool.eraser, InkPanel.eraser),
            _tool(InkGlyphKind.lasso, '올가미 선택', InkTool.lasso, InkPanel.lasso),
            if (roomy)
              _button('함수 그리기', () => showFunctionSheet(context, c),
                  const Icon(Icons.show_chart_rounded, size: 24, color: AppColors.ink)),
            if (colors > 0) const SizedBox(width: 12),
            for (final col in c.quickColors(colors))
              _button('색', () => c.pickQuickColor(col, widget.onSettingsChanged),
                  InkSwatchDot(color: Color(col), selected: c.quickColor == col)),
          ];
    return Container(
      key: _bar,
      height: InkToolbar.height,
      padding: const EdgeInsets.symmetric(horizontal: _pad),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        border: Border.all(color: AppColors.lineStrong, width: .8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: left))),
        if (roomy) const SizedBox(width: 12),
        _button('실행 취소 (두 손가락 탭)', c.canUndo ? c.undo : null,
            InkGlyph(InkGlyphKind.undo, color: c.canUndo ? AppColors.ink : AppColors.lineStrong)),
        _button('다시 실행 (세 손가락 탭)', c.canRedo ? c.redo : null,
            InkGlyph(InkGlyphKind.redo, color: c.canRedo ? AppColors.ink : AppColors.lineStrong)),
        InkToolButton(
          key: const Key('bar-more'),
          label: '더보기',
          size: _size,
          onTap: (b) => _toggle(InkPanel.more, b),
          child: Icon(Icons.more_horiz_rounded,
              size: 26, color: _open == InkPanel.more ? AppColors.accent : AppColors.ink),
        ),
      ]),
    );
  }

  static const _size = Size(kInkHit, InkToolbar.height - 2);

  Widget _button(String label, VoidCallback? onTap, Widget child) =>
      InkToolButton(label: label, size: _size, onTap: onTap == null ? null : (_) => onTap(), child: child);

  Widget _tool(InkGlyphKind kind, String label, InkTool tool, InkPanel panel, {int? tip}) => InkToolButton(
        key: Key('bar-${tool.name}'),
        label: label,
        size: _size,
        selected: c.tool == tool,
        opens: AxisDirection.down,
        onTap: (b) => _pick(tool, panel, b),
        child: InkGlyph(kind,
            pen: s.penKind,
            color: c.tool == tool ? AppColors.accent : AppColors.ink,
            tip: tip == null ? null : Color(tip).withValues(alpha: 1)),
      );

  List<Widget> _selection() => [
        const SizedBox(width: 8),
        Text('${c.selection.length}개 선택됨',
            style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.inkSoft, fontSize: 14)),
        const SizedBox(width: 6),
        for (final (label, fn, color) in [
          ('복제', c.duplicateSelection, AppColors.ink),
          ('삭제', c.deleteSelection, AppColors.wrong),
          ('해제', () => c.clearSelection(), AppColors.ink),
        ])
          _button(label, fn, Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: color))),
        for (final col in s.palette.take(5))
          _button('색 바꾸기', () => c.recolorSelection(col), InkSwatchDot(color: Color(col), selected: false)),
      ];
}
