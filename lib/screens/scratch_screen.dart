import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../ink/ink_canvas.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_model.dart';
import '../ink/ink_rail.dart';
import '../ink/shape_hint.dart';
import '../widgets/common.dart';

/// Free notebook (연습장): multiple pages, auto-saved.
class ScratchScreen extends StatefulWidget {
  const ScratchScreen({super.key});

  @override
  State<ScratchScreen> createState() => _ScratchScreenState();
}

class _ScratchScreenState extends State<ScratchScreen> {
  late AppState _app;
  bool _init = false;
  int _pages = 1;
  int _page = 0;
  InkController? _ink;
  Timer? _save;
  final GlobalKey<InkCanvasState> _canvas = GlobalKey<InkCanvasState>();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_init) {
      _init = true;
      _app = AppScope.read(context);
      _load();
    }
  }

  Future<void> _load() async {
    final raw = await _app.readProfileFile('notes/index.json');
    if (raw != null) {
      try {
        _pages = ((jsonDecode(raw) as Map)['pages'] as num).toInt().clamp(1, 999);
      } catch (_) {}
    }
    await _openPage(0);
  }

  Future<void> _openPage(int i) async {
    _flush();
    final old = _ink;
    if (old != null) {
      old.committed.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    final c = InkController(settings: _app.ink);
    final raw = await _app.readProfileFile('notes/page_$i.json');
    if (raw != null) {
      try {
        c.load(InkDocument.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {}
    }
    c.committed.addListener(_changed);
    if (!mounted) return;
    setState(() {
      _ink = c;
      _page = i;
    });
  }

  void _changed() {
    _save?.cancel();
    _save = Timer(const Duration(seconds: 1), _flush);
  }

  void _flush() {
    _save?.cancel();
    final c = _ink;
    if (c == null) return;
    _app.writeProfileFile('notes/page_$_page.json', jsonEncode(c.toDocument().toJson()));
  }

  Future<void> _addPage() async {
    setState(() => _pages++);
    await _app.writeProfileFile('notes/index.json', jsonEncode({'pages': _pages}));
    await _openPage(_pages - 1);
  }

  @override
  void dispose() {
    _flush();
    final c = _ink;
    if (c != null) {
      c.committed.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _ink;
    final l = AppLayout.of(context);
    final pages = Row(children: [
      Flexible(
        child: TextTabs<int>(
          items: [for (var i = 0; i < _pages; i++) (i, '${i + 1}쪽')],
          selected: _page,
          onChanged: _openPage,
        ),
      ),
      const SizedBox(width: 8),
      SectionAction('새 쪽', onTap: _addPage),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(l.gutter, l.short ? 4 : l.top, l.gutter, 8),
        child: l.short
            ? Row(children: [
                const Text('연습장', style: AppText.titleSmall),
                const SizedBox(width: 24),
                Expanded(child: pages),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const PageTitle('연습장'),
                const SizedBox(height: 8),
                pages,
              ]),
      ),
      if (c == null)
        const Expanded(child: Center(child: CircularProgressIndicator()))
      else
        Expanded(
          child: InkSideTools(
            controller: c,
            onSettingsChanged: () => _app.updateInk((_) {}),
            onResetView: () => _canvas.currentState?.resetView(),
            axis: l.penTools,
            child: Stack(children: [
              Positioned.fill(child: InkCanvas(key: _canvas, controller: c)),
              Positioned(left: 0, right: 0, bottom: 18, child: Center(child: ShapeSnapHint(controller: c))),
              Positioned(left: 16, right: 16, bottom: 64, child: Center(child: PlacingHint(controller: c))),
            ]),
          ),
        ),
    ]);
  }
}
