import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../ink/ink_canvas.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_model.dart';
import '../ink/shape_hint.dart';
import '../pdf/pdf_view.dart';
import '../services/note_sync.dart';
import '../widgets/common.dart';
import '../widgets/study_tracked.dart';
import 'concept_screen.dart' show InkPageFrame;
import 'solve_screen.dart';

/// 개념책 — 원본 PDF 쪽을 책처럼 넘겨 읽고, 그 위에 필기·형광펜.
/// 태블릿 가로는 두 쪽 펼침, 그 밖에는(폰·폴드) 한 쪽씩. 예제를 누르면 일반 풀이 화면으로 푼다.
/// 필기는 PDF 쪽마다 따로 저장해서, 펼침·한 쪽 보기를 오가도 같은 자리에 남는다.
class ConceptBookScreen extends StatefulWidget {
  const ConceptBookScreen({super.key, required this.concepts, this.index = 0, this.workbookId, this.color});

  /// 원본 PDF 가 있는 개념들 (책 순서).
  final List<Concept> concepts;
  final int index;
  final String? workbookId;
  final Color? color;

  static Future<void> open(BuildContext context,
      {required List<Concept> concepts, int index = 0, String? workbookId, Color? color}) {
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StudyTracked(workbookId: workbookId, child: ConceptBookScreen(concepts: concepts, index: index, workbookId: workbookId, color: color)),
    ));
  }

  @override
  State<ConceptBookScreen> createState() => _ConceptBookScreenState();
}

/// 책의 한 쪽.
class BookPage {
  BookPage(this.concept, this.conceptIndex, this.indexInConcept, this.page, this.width, this.height, this.examples);
  final Concept concept;
  final int conceptIndex;
  final int indexInConcept;
  final int page;
  final double width, height;
  final List<PdfExample> examples;
  String get doc => concept.pdf!.doc;
}

/// 개념들 → 쪽 목록 (같은 쪽이 두 개념에 걸쳐 있으면 한 번만).
List<BookPage> bookPages(List<Concept> concepts) {
  final out = <BookPage>[];
  final seen = <String>{};
  for (var ci = 0; ci < concepts.length; ci++) {
    final c = concepts[ci];
    final pdf = c.pdf;
    if (pdf == null) continue;
    for (var i = 0; i < pdf.pages.length; i++) {
      final key = '${pdf.doc}#${pdf.pages[i]}';
      if (!seen.add(key)) continue;
      final (w, h) = pdf.sizeOf(i);
      out.add(BookPage(c, ci, i, pdf.pages[i], w, h, [for (final e in pdf.examples) if (e.page == pdf.pages[i]) e]));
    }
  }
  return out;
}

/// 한 번에 펴 놓는 종이(한 쪽 또는 두 쪽)와 그 필기.
class _Sheet {
  _Sheet(this.cursor, this.spread, this.pages, this.notes, this.ink);
  final int cursor;
  final bool spread;
  final List<BookPage> pages;
  final List<NoteSession> notes; // pages 와 같은 순서
  final InkController ink;

  /// 한 쪽의 너비 (종이 너비 1000 중).
  double get slotWidth => 1000 * _ConceptBookScreenState._place(spread, 0).$1;
  Offset origin(int slot) => _ConceptBookScreenState._place(spread, slot).$2;
  double scaleOf(BookPage p) => slotWidth / p.width; // 종이 단위 / 포인트

  void close() {
    for (final n in notes) {
      n.close();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => ink.dispose());
  }
}

class _ConceptBookScreenState extends State<ConceptBookScreen> with WidgetsBindingObserver {
  late AppState _app;
  late final List<BookPage> _pages = bookPages(widget.concepts);
  int _cursor = 0; // 보이는 첫 쪽
  int _reading = 0; // 마지막으로 편 쪽 (두 쪽 펼침으로 갔다 와도 이 쪽으로 돌아온다)
  bool _spread = false; // 두 쪽 펼침
  _Sheet? _open; // 지금 펴 놓은 종이
  final Map<int, _Sheet> _near = {}; // 한 번 넘기면 나올 종이 (첫 쪽 번호 → 종이). 넘기는 순간 바로 보이게 미리 연다
  final PdfPageCache _images = PdfPageCache();
  Timer? _save;
  bool _dirty = false;
  int _seq = 0;
  bool _init = false;
  bool _loading = false;
  final GlobalKey<InkCanvasState> _canvas = GlobalKey<InkCanvasState>();
  final GlobalKey<ScaffoldState> _scaffold = GlobalKey<ScaffoldState>();

  // 펼침에서 한 쪽이 차지하는 너비 (종이 너비 1000 중)
  static const double _gap = 8;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_init) {
      _init = true;
      _app = AppScope.read(context);
      WidgetsBinding.instance.addObserver(this);
      final start = widget.concepts.isEmpty ? null : widget.concepts[widget.index.clamp(0, widget.concepts.length - 1)];
      final i = start == null ? 0 : _pages.indexWhere((p) => p.concept.id == start.id);
      _cursor = _reading = math.max(0, i);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flush();
    _open?.ink.committed.removeListener(_changed);
    for (final sheet in [if (_open case final open?) open, ..._near.values]) {
      sheet.close();
    }
    _images.dispose();
    super.dispose();
  }

  // ── 쪽 배치 (종이 좌표: 너비 1000) ──
  /// 저장할 때 쓰는 쪽 좌표(쪽 너비 1000) → 화면의 종이 좌표: (배율, 옮길 자리).
  static (double, Offset) _place(bool spread, int slot) {
    final w = spread ? (1000 - _gap) / 2 : 1000.0;
    return (w / 1000, Offset(slot * (w + _gap), 0));
  }

  List<BookPage> _visible(int cursor, bool spread) {
    if (_pages.isEmpty) return const [];
    final a = cursor.clamp(0, _pages.length - 1);
    return [_pages[a], if (spread && a + 1 < _pages.length) _pages[a + 1]];
  }

  int _alignCursor(int i) => _spread ? i - i % 2 : i;

  /// [cursor] 를 첫 쪽으로 편 종이를 필기까지 읽어 준비한다. [flush] 는 필기를 읽기 직전에 부른다.
  Future<_Sheet> _make(int cursor, bool spread, {VoidCallback? flush}) async {
    final shown = _visible(cursor, spread);
    final notes = <NoteSession>[];
    var height = 0.0;
    for (var slot = 0; slot < shown.length; slot++) {
      final p = shown[slot];
      height = math.max(height, p.height / p.width * 1000 * _place(spread, slot).$1);
      notes.add(await _app.notes.open(_app.conceptPageNotePath(p.concept.id, p.page)));
    }
    if (mounted) flush?.call();
    final strokes = <InkStroke>[];
    for (var slot = 0; slot < shown.length; slot++) {
      final (k, o) = _place(spread, slot);
      strokes.addAll([for (final s in notes[slot].load().strokes) _map(s, k, o)]);
    }
    final c = InkController(
        document: InkDocument(strokes: strokes, pageHeight: height + 40), settings: _app.ink, autoExtend: false);
    for (var slot = 0; slot < shown.length; slot++) {
      final (k, o) = _place(spread, slot);
      notes[slot]
        ..beforeRemote = _flush
        ..onRemote = (put, drop, _) {
          c.mergeRemote([for (final s in put) _map(s, k, o)], drop);
          return true;
        };
    }
    return _Sheet(cursor, spread, shown, notes, c);
  }

  /// [_cursor] 를 편다. 미리 열어 둔 종이면 기다리지 않고 바로 바꾼다.
  Future<void> _load() async {
    _flush();
    final seq = ++_seq;
    if (_near[_cursor] case final ready? when ready.spread == _spread) {
      _near.remove(_cursor);
      return _show(ready);
    }
    _loading = true;
    // 여는 사이에 앞 쪽에 더 쓴 획까지 저장한 다음 읽는다
    final sheet = await _make(_cursor, _spread, flush: _flush);
    if (!mounted || seq != _seq) return sheet.close();
    _show(sheet);
  }

  void _show(_Sheet sheet) {
    _loading = false;
    _flush();
    final old = _open;
    final c = sheet.ink;
    if (old != null) {
      old.ink.committed.removeListener(_changed);
      old.ink.clearSelection();
      old.ink.cancelPlacing();
      c.tool = old.ink.tool;
      _near.remove(old.cursor)?.close();
      _near[old.cursor] = old;
    }
    c.committed.addListener(_changed);
    setState(() => _open = sheet);
    // 새 쪽은 처음 자리·배율로 (펼침만 바뀌어 같은 쪽을 계속 보면 그대로)
    if (old != null && !old.pages.any(sheet.pages.contains)) _canvas.currentState?.resetView();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare(sheet));
  }

  /// 이웃 종이를 미리 연다. 한 번 넘겨 나올 것만 두고 나머지는 닫는다.
  Future<void> _prepare(_Sheet sheet) async {
    if (!mounted || _open != sheet) return;
    final step = sheet.spread ? 2 : 1;
    final want = [for (final i in [sheet.cursor + step, sheet.cursor - step]) if (i >= 0 && i < _pages.length) i];
    _near.removeWhere((i, s) {
      final drop = s.spread != sheet.spread || !want.contains(i);
      if (drop) s.close();
      return drop;
    });
    _aheadImages();
    for (final i in want) {
      if (_near.containsKey(i)) continue;
      final next = await _make(i, sheet.spread);
      if (!mounted || _open != sheet || _near.containsKey(i)) return next.close();
      _near[i] = next;
    }
  }

  void _aheadImages() {
    final sheet = _open;
    if (sheet == null) return;
    final step = sheet.spread ? 2 : 1;
    List<(String, int, PdfBox)> keys(int i) => i < 0 || i >= _pages.length
        ? const []
        : [for (final p in _visible(i, sheet.spread)) (p.doc, p.page, PdfBox(0, 0, p.width, p.height))];
    _images.prepare(keys(sheet.cursor), [...keys(sheet.cursor + step), ...keys(sheet.cursor - step)],
        sheet.slotWidth * _fit, MediaQuery.devicePixelRatioOf(context));
  }

  static InkStroke _map(InkStroke s, double k, Offset o) => InkStroke(
        id: s.id,
        tool: s.tool,
        pen: s.pen,
        color: s.color,
        width: s.width * k,
        startedAt: s.startedAt,
        points: [for (final p in s.points) InkPoint(p.x * k + o.dx, p.y * k + o.dy, p.p, p.t)],
      );

  void _changed() {
    _dirty = true;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 900), _flush);
  }

  /// 펼친 종이의 필기를 쪽마다 나눠, 쪽 너비 1000 좌표로 저장한다.
  void _flush() {
    _save?.cancel();
    final sheet = _open;
    if (sheet == null || !_dirty) return;
    _dirty = false;
    final shown = sheet.pages;
    final per = [for (final _ in shown) <InkStroke>[]];
    for (final s in sheet.ink.strokes) {
      if (s.points.isEmpty) continue;
      final cx = s.points.map((p) => p.x).reduce((a, b) => a + b) / s.points.length;
      final slot = shown.length > 1 && cx > 500 ? 1 : 0;
      final (k, o) = _place(sheet.spread, slot);
      per[slot].add(_map(_map(s, 1, -o), 1 / k, Offset.zero));
    }
    for (var slot = 0; slot < shown.length; slot++) {
      final p = shown[slot];
      final doc = InkDocument(strokes: per[slot], pageHeight: 1000 * p.height / p.width);
      sheet.notes[slot].save(doc);
    }
  }

  void _go(int cursor) {
    _reading = cursor.clamp(0, math.max(0, _pages.length - 1));
    final n = _alignCursor(_reading);
    if (n == _cursor && _open?.cursor == n && _open?.spread == _spread) return;
    setState(() => _cursor = n);
    _load();
  }

  int get _stride => _spread ? 2 : 1;

  void _step(int dir) => _go(_cursor + dir * _stride);

  /// 버튼: 손으로 넘길 때와 같은 책장이 넘어간다.
  void _turnBy(int dir) {
    final sheet = _canvas.currentState;
    sheet == null ? _step(dir) : sheet.turn(dir);
  }

  bool _canStep(int dir) => dir < 0 ? _cursor > 0 : _cursor + _stride < _pages.length;

  // ── 예제 ──
  bool _onTap(Offset pos, bool stylus) {
    final sheet = _open;
    if (sheet == null) return false;
    final px = 1 / (_canvas.currentState?.scale ?? _fit); // 화면 1px 의 종이 길이 (확대한 만큼)
    PdfExample? hit;
    var near = double.infinity;
    for (final (slot, p) in sheet.pages.indexed) {
      for (final e in p.examples) {
        final spot = _spot(sheet, p, e).shift(sheet.origin(slot));
        // 펜은 정확하니 단추만, 손가락은 화면에서 44 이상
        final area = stylus ? spot.rect.inflate(6 * px) : spot.touch(44 * px);
        final far = (spot.rect.center - pos).distance;
        if (area.contains(pos) && far < near) {
          hit = e;
          near = far;
        }
      }
    }
    if (hit == null) return false;
    _solve(hit);
    return true;
  }

  /// 종이 1000 이 화면에서 차지하는 배율 (확대하지 않았을 때).
  double _fit = 1;

  SolveSpot _spot(_Sheet sheet, BookPage p, PdfExample e) =>
      SolveSpot.of(p, e.rect, sheet.scaleOf(p), 1 / _fit, solved: _app.lastResult(e.problem) != null);

  void _solve(PdfExample e) {
    final p = _app.bank.byId(e.problem);
    if (p == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 예제 문제를 교재에서 찾지 못했어요')));
      return;
    }
    _flush();
    final c = _open?.pages.first.concept;
    SolveScreen.open(context,
        title: c == null || c.title.isEmpty ? '예제' : '${c.title} · 예제',
        problems: [p],
        backLabel: '개념으로',
        solutionAfterGrade: true);
  }

  List<Problem> _allExamples() {
    final out = <Problem>[];
    final seen = <String>{};
    for (final p in _pages) {
      for (final e in p.examples) {
        final pr = _app.bank.byId(e.problem);
        if (pr != null && seen.add(pr.id)) out.add(pr);
      }
    }
    return out;
  }

  // ── 그리기 ──
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    final roomy = l.wide && !l.short && l.size.width > l.size.height; // 두 쪽을 펼 수 있는 화면
    final spread = roomy && app.settings.bookSpread;
    if (spread != _spread || (_open == null && !_loading)) {
      _flush();
      _spread = spread;
      _cursor = _alignCursor(_reading);
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final sheet = _open;
    final ink = sheet?.ink;
    final concept = sheet?.pages.firstOrNull?.concept ?? (_pages.isEmpty ? null : _pages[_cursor].concept);
    // 폰 세로: 아래 줄이 좁아 쪽 막대를 종이 바로 밑에 따로 둔다
    final tight = !l.short && l.size.width < 664;
    final paper = LayoutBuilder(builder: (context, box) {
      final fit = box.maxWidth <= 0 ? 1.0 : box.maxWidth / 1000;
      if (fit != _fit) {
        _fit = fit;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _aheadImages();
        });
      }
      if (sheet == null || ink == null) return const Center(child: CircularProgressIndicator());
      return Stack(children: [
        Positioned.fill(
          child: InkCanvas(
            key: _canvas,
            controller: ink,
            paperColor: AppColors.paperDeep,
            paper: PaperStyle.blank, // 쪽 사이와 아래에 모눈이 비치지 않게
            onTapPage: _onTap,
            onTurn: _step,
            canTurn: _canStep,
            peek: _peek,
            spine: sheet.spread,
            underlay: _sheetView(sheet),
          ),
        ),
        Positioned(left: 0, right: 0, bottom: 16, child: Center(child: ShapeSnapHint(controller: ink))),
      ]);
    });
    return InkPageFrame(
      scaffoldKey: _scaffold,
      drawer: Drawer(
        width: math.min(400, l.size.width * .88),
        backgroundColor: AppColors.surface,
        child: _toc(app),
      ),
      title: concept?.title.isNotEmpty == true ? concept!.title : '개념',
      lead: TextButton(
        key: const Key('book-toc'),
        style: TextButton.styleFrom(minimumSize: const Size(56, 48)),
        onPressed: () => _scaffold.currentState?.openDrawer(),
        child: const Text('목차'),
      ),
      ink: _pages.isEmpty ? null : ink,
      onSettingsChanged: () => app.updateInk((_) {}),
      onResetView: () => _canvas.currentState?.resetView(),
      page: _pages.isEmpty
          ? const EmptyState(title: '원본 PDF 쪽이 없어요')
          : tight
              ? Column(children: [Expanded(child: paper), SizedBox(height: 44, child: _slider())])
              : paper,
      bar: _pages.isEmpty ? null : _bar(app, concept, slider: !tight, roomy: roomy),
      compact: [
        if (_pages.isNotEmpty) ...[
          _prev(),
          _pageLabel(),
          _next(),
          if (l.size.width >= 760) SizedBox(width: 140, child: _slider()),
          if (concept != null) ..._marks(app, concept),
        ],
      ],
    );
  }

  /// 종이(너비 1000) 위에 놓이는 쪽들 + 예제 "풀어 보기" 단추.
  Widget _sheetView(_Sheet sheet) {
    final shown = sheet.pages;
    return SizedBox(
      width: 1000,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (slot, p) in shown.indexed) ...[
          if (slot > 0) const SizedBox(width: _gap),
          SizedBox(
            width: sheet.slotWidth,
            child: PdfRegionView(
              key: ValueKey('page-${p.doc}-${p.page}'),
              doc: p.doc,
              page: p.page,
              rect: PdfBox(0, 0, p.width, p.height),
              cache: _images,
              overlay: Stack(children: [
                for (final e in p.examples)
                  if (_spot(sheet, p, e) case final spot)
                    Positioned.fromRect(
                      rect: spot.rect,
                      child: IgnorePointer(
                          key: Key('solve-${e.problem}'),
                          child: _SolveChip(_app.lastResult(e.problem), px: 1 / _fit, line: spot.side == 0)),
                    ),
              ]),
            ),
          ),
        ],
      ]),
    );
  }

  /// 책장을 넘기는 동안 밑에 비치는 이웃 종이 (필기까지, 보기만).
  Widget? _peek(BuildContext context, int dir) {
    final near = _canStep(dir) ? _near[_cursor + dir * _stride] : null;
    if (near == null || near.spread != _spread) return null;
    return SizedBox(
      width: 1000,
      height: near.ink.pageHeight,
      child: Stack(children: [
        Positioned(left: 0, top: 0, child: _sheetView(near)),
        Positioned.fill(child: CustomPaint(painter: CommittedInkPainter(near.ink))),
      ]),
    );
  }

  // ── 쪽 넘기기 · 읽은 표시 ──
  Widget _turn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        onPressed: onTap,
        icon: Icon(icon, color: onTap == null ? AppColors.lineStrong : AppColors.ink),
      );

  Widget _prev() => _turn(Icons.chevron_left_rounded, '이전 쪽', _canStep(-1) ? () => _turnBy(-1) : null);
  Widget _next() => _turn(Icons.chevron_right_rounded, '다음 쪽', _canStep(1) ? () => _turnBy(1) : null);

  /// 두 쪽 펼침 ↔ 한 쪽씩. 읽던 쪽은 그대로 두고, 고른 것은 다음에도 그대로다.
  Widget _viewMode(AppState app) => TextButton(
        key: const Key('book-view'),
        style: TextButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: AppColors.inkSoft),
        onPressed: () => app.updateSettings((s) => s.bookSpread = !s.bookSpread),
        child: Text(app.settings.bookSpread ? '한 쪽씩 보기' : '두 쪽 보기'),
      );

  Widget _pageLabel() {
    final shown = _open?.pages ?? const <BookPage>[];
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(
          shown.length > 1
              ? '${shown.first.page}–${shown.last.page}쪽'
              : '${shown.isEmpty ? '' : shown.first.page}쪽',
          style: AppText.row),
      Text(' / ${_pages.length}', style: AppText.note),
    ]);
  }

  Widget _slider() => Slider(
        key: const Key('book-slider'),
        value: _cursor.toDouble(),
        min: 0,
        max: math.max(1, _pages.length - 1).toDouble(),
        onChanged: _pages.length < 2 ? null : (v) => setState(() => _cursor = _alignCursor(v.round())),
        onChangeEnd: (v) => _go(v.round()),
      );

  List<Widget> _marks(AppState app, Concept c) {
    final read = app.isConceptRead(c.id), review = app.isConceptReview(c.id);
    const size = Size(0, 48), pad = EdgeInsets.symmetric(horizontal: 12);
    void understood() {
      app.setConceptReview(c.id, false);
      app.setConceptRead(c.id, !read);
    }

    return [
      TextButton(
        key: const Key('book-review'),
        style: TextButton.styleFrom(
            minimumSize: size, padding: pad, foregroundColor: review ? AppColors.accent : AppColors.inkSoft),
        onPressed: () => app.setConceptReview(c.id, !review),
        child: Text(review ? '다시 볼 곳' : '다시 볼래'),
      ),
      read
          ? OutlinedButton(
              key: const Key('book-understood'),
              style: OutlinedButton.styleFrom(minimumSize: size, padding: pad),
              onPressed: understood,
              child: const Text('이해함'),
            )
          : FilledButton(
              key: const Key('book-understood'),
              style: FilledButton.styleFrom(minimumSize: size, padding: pad),
              onPressed: understood,
              child: const Text('이해했어요'),
            ),
    ];
  }

  Widget _bar(AppState app, Concept? c, {required bool slider, required bool roomy}) {
    final marks = c == null ? const <Widget>[] : _marks(app, c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
      child: Row(children: [
        _prev(),
        _pageLabel(),
        _next(),
        if (slider) ...[
          Expanded(child: _slider()),
          if (roomy) _viewMode(app),
          ...marks,
        ] else
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: marks),
            ),
          ),
      ]),
    );
  }

  Widget _toc(AppState app) {
    final concepts = widget.concepts.where((c) => c.pdf != null).toList();
    final done = concepts.where((c) => app.isConceptRead(c.id)).length;
    final review = concepts.where((c) => app.isConceptReview(c.id)).length;
    final examples = _allExamples();
    final summary = concepts.where((c) => c.kind == '공식 정리' || c.title.contains('요약')).toList();
    final curId = _open?.pages.first.concept.id;
    final items = <Widget>[];
    String? unit;
    for (final c in concepts) {
      if (c.unit.isNotEmpty && c.unit != unit) {
        unit = c.unit;
        items.add(Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(c.unit, style: AppText.note)));
      }
      items.add(_tocTile(app, c, curId));
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 20, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('목차', subtitle: '이해함 $done / ${concepts.length}${review > 0 ? ' · 다시 볼 곳 $review' : ''}'),
          Expanded(child: ListView(padding: const EdgeInsets.only(bottom: 16), children: items)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (examples.isNotEmpty)
              OutlinedButton(
                key: const Key('book-all-examples'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () {
                  Navigator.of(context).pop();
                  _flush();
                  SolveScreen.open(context,
                      title: '예제 모아 풀기', problems: examples, backLabel: '개념으로', solutionAfterGrade: true);
                },
                child: Text('예제만 모아 풀기 · ${examples.length}'),
              ),
            if (summary.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(44, 48)),
                onPressed: () {
                  Navigator.of(context).pop();
                  final i = _pages.indexWhere((p) => p.concept.id == summary.last.id);
                  if (i >= 0) _go(i);
                },
                child: const Text('시험 직전 요약'),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _tocTile(AppState app, Concept c, String? curId) => LedgerRow(
        c.title,
        key: Key('toc-${c.id}'),
        accent: c.id == curId,
        value: '${c.pdf!.pages.first}쪽',
        note: app.isConceptRead(c.id) ? '이해함' : (app.isConceptReview(c.id) ? '다시 볼 곳' : null),
        onTap: () {
          Navigator.of(context).pop();
          final i = _pages.indexWhere((p) => p.concept.id == c.id);
          if (i >= 0) _go(i);
        },
      );
}

/// "풀어 보기" 단추가 놓이는 자리. 예제 글을 덮지 않게 쪽의 바깥 여백에 둔다.
/// 교재의 예제 영역은 글 너비를 거의 다 쓰고 위아래에도 글이 붙어 있어, 늘 비는 곳은 쪽 가장자리뿐이다.
/// (올린 교재의 예제 5117개를 재 보면 오른쪽 여백은 41pt 이상 비어 있다)
class SolveSpot {
  const SolveSpot(this.rect, this.side);
  final Rect rect;

  /// 1 = 예제 오른쪽 여백, -1 = 왼쪽 여백, 0 = 여백이 없어 예제 바로 위 한 줄.
  final int side;

  static const double _w = 28, _h = 34, _mark = 13; // 화면 px
  static const double _least = 20; // 글자가 읽히는 가장 좁은 폭 (화면 px)
  static const double _off = 4; // 예제 테두리에서 떨어진 거리 (포인트)
  static const double _margin = 130; // 이보다 넓으면 여백이 아니라 옆 단의 글일 수 있다 (포인트)

  /// [k] 종이 단위/포인트, [px] 화면 1px 의 종이 길이. 쪽 왼쪽 위가 원점인 종이 좌표로 돌려준다.
  static SolveSpot of(BookPage p, PdfBox e, double k, double px, {bool solved = false}) {
    final h = (_h + (solved ? _mark : 0)) * px;
    final top = math.max(0.0, math.min(e.y0 * k, p.height * k - h));
    double room(double pt) => pt > _margin ? 0 : (pt - _off) * k - px;
    final right = room(p.width - e.x1), left = room(e.x0);
    if (right >= _least * px) {
      return SolveSpot(Rect.fromLTWH((e.x1 + _off) * k, top, math.min(_w * px, right), h), 1);
    }
    if (left >= _least * px) {
      final w = math.min(_w * px, left);
      return SolveSpot(Rect.fromLTWH((e.x0 - _off) * k - w, top, w, h), -1);
    }
    final w = (54 + (solved ? _mark : 0)) * px, line = 18 * px;
    return SolveSpot(Rect.fromLTWH(math.max(0, e.x1 * k - w), math.max(0, e.y0 * k - line - px), w, line), 0);
  }

  SolveSpot shift(Offset o) => SolveSpot(rect.shift(o), side);

  /// 손가락으로 누르는 자리. [min] 보다 작지 않게, 모자라는 만큼은 글 쪽이 아니라 바깥쪽으로 넓힌다.
  Rect touch(double min) {
    final w = math.max(min, rect.width), h = math.max(min, rect.height);
    final x = switch (side) { 1 => rect.left, -1 => rect.right - w, _ => rect.center.dx - w / 2 };
    return Rect.fromLTWH(x.clamp(0.0, math.max(0.0, kPageWidth - w)), rect.center.dy - h / 2, w, h);
  }
}

/// 예제 옆 "풀어 보기". 종이와 함께 커지고 작아진다. 푼 예제는 맞음·틀림 표시가 붙는다.
class _SolveChip extends StatelessWidget {
  const _SolveChip(this.correct, {required this.px, this.line = false});
  final bool? correct;
  final double px;

  /// 한 줄로 (여백이 없어 예제 위에 놓일 때).
  final bool line;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(6 * px)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Flex(direction: line ? Axis.horizontal : Axis.vertical, mainAxisSize: MainAxisSize.min, children: [
            Text(line ? '풀어 보기' : '풀어\n보기',
                semanticsLabel: '풀어 보기',
                textAlign: TextAlign.center,
                style: AppText.note.copyWith(
                    fontSize: 11 * px, height: 1.25, color: AppColors.accent, fontWeight: FontWeight.w600)),
            if (correct != null) SolvedMark(correct: correct, size: 13 * px),
          ]),
        ),
      );
}
