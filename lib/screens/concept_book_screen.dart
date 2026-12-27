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

class _ConceptBookScreenState extends State<ConceptBookScreen> with WidgetsBindingObserver {
  late AppState _app;
  late final List<BookPage> _pages = bookPages(widget.concepts);
  int _cursor = 0; // 보이는 첫 쪽
  int _reading = 0; // 마지막으로 편 쪽 (두 쪽 펼침으로 갔다 와도 이 쪽으로 돌아온다)
  bool _spread = false; // 두 쪽 펼침
  InkController? _ink;
  List<BookPage> _shown = const [];
  List<NoteSession> _notes = const []; // _shown 과 같은 순서
  bool _inkSpread = false; // _ink 가 두 쪽 펼침 자리에 놓여 있나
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
    for (final n in _notes) {
      n.close();
    }
    final c = _ink;
    if (c != null) {
      c.committed.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
    }
    super.dispose();
  }

  // ── 쪽 배치 (종이 좌표: 너비 1000) ──
  double get _slotWidth => 1000 * _place(_inkSpread, 0).$1; // 지금 보이는 쪽의 너비

  Offset _origin(int slot) => Offset(slot * (_slotWidth + _gap), 0);

  double _scaleOf(BookPage p) => _slotWidth / p.width; // 종이 단위 / 포인트

  /// 저장할 때 쓰는 쪽 좌표(쪽 너비 1000) → 화면의 종이 좌표: (배율, 옮길 자리).
  static (double, Offset) _place(bool spread, int slot) {
    final w = spread ? (1000 - _gap) / 2 : 1000.0;
    return (w / 1000, Offset(slot * (w + _gap), 0));
  }

  List<BookPage> _visible(int cursor) {
    if (_pages.isEmpty) return const [];
    final a = cursor.clamp(0, _pages.length - 1);
    return [_pages[a], if (_spread && a + 1 < _pages.length) _pages[a + 1]];
  }

  int _alignCursor(int i) => _spread ? i - i % 2 : i;

  Future<void> _load() async {
    _flush();
    _loading = true;
    final seq = ++_seq;
    final shown = _visible(_cursor);
    final spread = _spread;
    final notes = <NoteSession>[];
    final strokes = <InkStroke>[];
    var height = 0.0;
    for (var slot = 0; slot < shown.length; slot++) {
      final p = shown[slot];
      height = math.max(height, p.height / p.width * 1000 * _place(spread, slot).$1);
      notes.add(await _app.notes.open(_app.conceptPageNotePath(p.concept.id, p.page)));
    }
    if (!mounted || seq != _seq) {
      for (final n in notes) {
        n.close();
      }
      return;
    }
    _loading = false;
    _flush(); // 여는 사이에 앞 쪽에 더 쓴 획
    for (final n in _notes) {
      n.close();
    }
    for (var slot = 0; slot < shown.length; slot++) {
      final (k, o) = _place(spread, slot);
      strokes.addAll([for (final s in notes[slot].load().strokes) _map(s, k, o)]);
    }
    final old = _ink;
    if (old != null) {
      old.committed.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    final c = InkController(
        document: InkDocument(strokes: strokes, pageHeight: height + 40), settings: _app.ink, autoExtend: false);
    if (old != null) c.tool = old.tool;
    c.committed.addListener(_changed);
    for (var slot = 0; slot < shown.length; slot++) {
      final (k, o) = _place(spread, slot);
      notes[slot]
        ..beforeRemote = _flush
        ..onRemote = (put, drop, _) {
          c.mergeRemote([for (final s in put) _map(s, k, o)], drop);
          return true;
        };
    }
    setState(() {
      _ink = c;
      _shown = shown;
      _notes = notes;
      _inkSpread = spread;
    });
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
    final c = _ink;
    if (c == null || !_dirty) return;
    _dirty = false;
    final shown = _shown;
    final per = [for (final _ in shown) <InkStroke>[]];
    for (final s in c.strokes) {
      if (s.points.isEmpty) continue;
      final cx = s.points.map((p) => p.x).reduce((a, b) => a + b) / s.points.length;
      final slot = shown.length > 1 && cx > 500 ? 1 : 0;
      final (k, o) = _place(_inkSpread, slot);
      per[slot].add(_map(_map(s, 1, -o), 1 / k, Offset.zero));
    }
    for (var slot = 0; slot < shown.length; slot++) {
      final p = shown[slot];
      final doc = InkDocument(strokes: per[slot], pageHeight: 1000 * p.height / p.width);
      _notes[slot].save(doc);
    }
  }

  void _go(int cursor) {
    _reading = cursor.clamp(0, math.max(0, _pages.length - 1));
    final n = _alignCursor(_reading);
    if (n == _cursor && _ink != null) return;
    _flush();
    setState(() => _cursor = n);
    _load();
    _canvas.currentState?.resetView();
  }

  void _step(int dir) => _go(_cursor + dir * (_spread ? 2 : 1));

  // ── 예제 ──
  bool _onTap(Offset pos, bool stylus) {
    for (var slot = 0; slot < _shown.length; slot++) {
      final p = _shown[slot];
      final k = _scaleOf(p);
      final o = _origin(slot);
      for (final e in p.examples) {
        final r = Rect.fromLTRB(o.dx + e.rect.x0 * k, o.dy + e.rect.y0 * k, o.dx + e.rect.x1 * k, o.dy + e.rect.y1 * k);
        final chip = _chipRect(r);
        if (chip.inflate(math.max(6, (44 / _fit - chip.height) / 2)).contains(pos)) {
          _solve(e);
          return true;
        }
      }
    }
    return false;
  }

  /// 종이 1000 이 화면에서 차지하는 배율 (확대하지 않았을 때).
  double _fit = 1;

  /// "풀어 보기" 단추 자리 — 예제 영역 오른쪽 위. 폰에서는 종이가 작게 보이니 그만큼 크게 놓는다.
  Rect _chipRect(Rect example) {
    final w = (76 / _fit).clamp(96.0, 180.0), h = (28 / _fit).clamp(30.0, 66.0);
    return Rect.fromLTWH(example.right - w, example.top - 2 - (h - 30), w, h);
  }

  void _solve(PdfExample e) {
    final p = _app.bank.byId(e.problem);
    if (p == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 예제 문제를 교재에서 찾지 못했어요')));
      return;
    }
    _flush();
    final c = _shown.isEmpty ? null : _shown.first.concept;
    SolveScreen.open(context, title: c == null || c.title.isEmpty ? '예제' : '${c.title} · 예제', problems: [p]);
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
    final spread = l.wide && !l.short && l.size.width > l.size.height;
    if (spread != _spread || (_ink == null && !_loading)) {
      final was = _ink != null;
      if (was) _flush();
      _spread = spread;
      _cursor = _alignCursor(_reading);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final ink = _ink;
    final cur = _shown.isEmpty ? (_pages.isEmpty ? null : _pages[_cursor]) : _shown.first;
    final concept = cur?.concept;
    final last = _shown.isEmpty ? _cursor : _cursor + _shown.length - 1;
    // 폰 세로: 아래 줄이 좁아 쪽 막대를 종이 바로 밑에 따로 둔다
    final tight = !l.short && l.size.width < 664;
    final paper = LayoutBuilder(builder: (context, box) {
      _fit = box.maxWidth <= 0 ? 1 : box.maxWidth / 1000;
      if (ink == null) return const Center(child: CircularProgressIndicator());
      return Stack(children: [
        Positioned.fill(
          child: InkCanvas(
            key: _canvas,
            controller: ink,
            paperColor: AppColors.paperDeep,
            onTapPage: _onTap,
            underlay: _spreadView(),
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
      bar: _pages.isEmpty ? null : _bar(app, concept, last, slider: !tight),
      compact: [
        if (_pages.isNotEmpty) ...[
          _prev(),
          _pageLabel(),
          _next(last),
          if (l.size.width >= 760) SizedBox(width: 140, child: _slider()),
          if (concept != null) ..._marks(app, concept),
        ],
      ],
    );
  }

  /// 종이(너비 1000) 위에 놓이는 쪽들 + 예제 "풀어 보기" 단추.
  Widget _spreadView() {
    final shown = _shown;
    if (shown.isEmpty) return const SizedBox(height: 400);
    return SizedBox(
      width: 1000,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var slot = 0; slot < shown.length; slot++) ...[
          if (slot > 0) const SizedBox(width: _gap),
          SizedBox(
            width: _slotWidth,
            child: PdfRegionView(
              key: ValueKey('page-${shown[slot].doc}-${shown[slot].page}'),
              doc: shown[slot].doc,
              page: shown[slot].page,
              rect: PdfBox(0, 0, shown[slot].width, shown[slot].height),
              overlay: LayoutBuilder(builder: (context, box) {
                final p = shown[slot];
                final k = box.maxWidth / p.width;
                return Stack(children: [
                  for (final e in p.examples)
                    Positioned.fromRect(
                      rect: _chipRect(Rect.fromLTRB(e.rect.x0 * k, e.rect.y0 * k, e.rect.x1 * k, e.rect.y1 * k)),
                      child: IgnorePointer(child: _SolveChip(_app.lastResult(e.problem))),
                    ),
                ]);
              }),
            ),
          ),
        ],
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

  Widget _prev() => _turn(Icons.chevron_left_rounded, '이전 쪽', _cursor > 0 ? () => _step(-1) : null);
  Widget _next(int last) =>
      _turn(Icons.chevron_right_rounded, '다음 쪽', last < _pages.length - 1 ? () => _step(1) : null);

  Widget _pageLabel() => Row(mainAxisSize: MainAxisSize.min, children: [
        Text(
            _shown.length > 1
                ? '${_shown.first.page}–${_shown.last.page}쪽'
                : '${_shown.isEmpty ? '' : _shown.first.page}쪽',
            style: AppText.row),
        Text(' / ${_pages.length}', style: AppText.note),
      ]);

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

  Widget _bar(AppState app, Concept? c, int last, {required bool slider}) {
    final marks = c == null ? const <Widget>[] : _marks(app, c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
      child: Row(children: [
        _prev(),
        _pageLabel(),
        _next(last),
        if (slider) ...[
          Expanded(child: _slider()),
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
    final curId = _shown.isEmpty ? null : _shown.first.concept.id;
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
                  SolveScreen.open(context, title: '예제 모아 풀기', problems: examples);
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

/// 예제 옆 "풀어 보기". 종이와 함께 커지고 작아진다. 푼 예제는 맞음·틀림 표시가 붙는다.
class _SolveChip extends StatelessWidget {
  const _SolveChip(this.correct);
  final bool? correct;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: FittedBox(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('풀어 보기', style: AppText.note.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600)),
            if (correct != null) ...[const SizedBox(width: 3), SolvedMark(correct: correct, size: 15)],
          ])),
        ),
      );
}
