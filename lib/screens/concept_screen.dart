import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../ink/ink_canvas.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_rail.dart';
import '../ink/shape_hint.dart';
import '../services/note_sync.dart';
import '../widgets/analysis_panels.dart' show AnswerTally;
import '../widgets/math_text.dart';
import '../widgets/problem_card.dart' show showsOrigin;
import '../widgets/study_tracked.dart';
import 'lesson3d_screen.dart';
import 'solve_screen.dart';

/// 종이에 필기하며 읽는 화면의 틀 (개념 · 개념책). 도구는 풀이 화면과 같은 자리에서 종이 옆을 차지한다.
/// 보통은 위에 제목, 종이 아래에 [bar]. 가로로 든 폰은 높이가 모자라니 [bar] 대신 제목 줄에 [compact] 를 둔다.
class InkPageFrame extends StatelessWidget {
  const InkPageFrame({
    super.key,
    this.scaffoldKey,
    this.drawer,
    required this.title,
    this.lead,
    this.actions = const [],
    this.ink,
    required this.onSettingsChanged,
    required this.onResetView,
    required this.page,
    this.bar,
    this.compact = const [],
  });
  final Key? scaffoldKey;
  final Widget? drawer;
  final String title;

  /// 제목 앞 버튼 (목차).
  final Widget? lead;
  final List<Widget> actions;

  /// 필기. 없으면(3D 수업·불러오는 중) 도구도 없다.
  final InkController? ink;
  final VoidCallback onSettingsChanged;
  final VoidCallback onResetView;
  final Widget page;
  final Widget? bar;
  final List<Widget> compact;

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    final foot = l.short ? null : bar;
    final c = ink;
    final body = c == null
        ? Column(children: [Expanded(child: page), if (foot != null) foot])
        : InkSideTools(
            controller: c,
            onSettingsChanged: onSettingsChanged,
            onResetView: onResetView,
            axis: l.penTools,
            footer: foot,
            child: page,
          );
    final name = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (l.short) {
      return Scaffold(
        key: scaffoldKey,
        drawer: drawer,
        body: SafeArea(
          child: Column(children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(children: [
                const BackButton(),
                if (lead != null) ...[lead!, const SizedBox(width: 4)],
                Expanded(child: DefaultTextStyle.merge(style: AppText.row, child: name)),
                ...actions,
                ...compact,
                const SizedBox(width: 8),
              ]),
            ),
            Expanded(child: body),
          ]),
        ),
      );
    }
    return Scaffold(
      key: scaffoldKey,
      drawer: drawer,
      appBar: AppBar(
        leading: const BackButton(),
        titleSpacing: 0,
        title: lead == null ? name : Row(children: [lead!, const SizedBox(width: 4), Expanded(child: name)]),
        actions: actions.isEmpty ? null : [...actions, const SizedBox(width: 8)],
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}

/// 개념 페이지 읽기 — 교재의 개념·실전개념·공식 정리를 종이처럼 펼쳐 놓고 펜으로 필기한다.
/// 필기는 개념마다 자동 저장되고, 연 개념은 "읽음" 으로 표시된다.
class ConceptScreen extends StatefulWidget {
  const ConceptScreen({super.key, required this.concepts, required this.index, this.workbookId, this.color});

  /// 앞뒤로 넘길 개념들 (교재 안 개념 전부, 또는 하나).
  final List<Concept> concepts;
  final int index;

  /// 교재 안에서 열었으면 그 교재 — "이 개념 문제 풀기" 가 이 교재의 문제만 고른다.
  final String? workbookId;
  final Color? color;

  static Future<void> open(BuildContext context,
      {required List<Concept> concepts, int index = 0, String? workbookId, Color? color}) {
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StudyTracked(workbookId: workbookId, child: ConceptScreen(concepts: concepts, index: index, workbookId: workbookId, color: color)),
    ));
  }

  @override
  State<ConceptScreen> createState() => _ConceptScreenState();
}

class _ConceptScreenState extends State<ConceptScreen> with WidgetsBindingObserver {
  late AppState _app;
  bool _init = false;
  late int _index = widget.index.clamp(0, widget.concepts.length - 1);
  late int _goal = _index; // 넘어가는 중인 개념 (다 불러오면 _index 가 된다)
  InkController? _ink;
  NoteSession? _note;
  final Map<int, (NoteSession, InkController)> _near = {}; // 앞뒤 개념의 필기. 넘기는 동안 비치고, 넘기면 바로 뜬다
  Timer? _save;
  final GlobalKey<InkCanvasState> _canvas = GlobalKey<InkCanvasState>();
  final GlobalKey _sheetKey = GlobalKey();
  int _loadSeq = 0;
  bool _dirty = false;

  Concept get _c => widget.concepts[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_init) {
      _init = true;
      _app = AppScope.read(context);
      WidgetsBinding.instance.addObserver(this);
      _open(_index);
    }
  }

  Future<void> _open(int i) async {
    _flush();
    _goal = i;
    final seq = ++_loadSeq;
    final concept = widget.concepts[i];
    final (note, c) = _near.remove(i) ?? await _paper(i);
    if (!mounted || seq != _loadSeq) return _close((note, c));
    _flush(); // 여는 사이에 앞 종이에 더 쓴 획
    final old = _ink, oldNote = _note;
    if (old != null && oldNote != null) {
      old.committed.removeListener(_changed);
      old.clearSelection();
      old.cancelPlacing();
      c.tool = old.tool;
      _near[_index] = (oldNote, old);
    }
    c.committed.addListener(_changed);
    _note = note;
    setState(() {
      _index = i;
      _ink = c;
    });
    _app.setConceptRead(concept.id, true);
    _canvas.currentState?.resetView();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare(seq));
    // 글이 길면 종이도 그만큼 길게 (글을 다 그린 뒤 높이를 잰다)
    for (final ms in [0, 400]) {
      Future<void>.delayed(Duration(milliseconds: ms), _fitPage);
    }
  }

  /// 필기를 읽어 놓은 종이.
  Future<(NoteSession, InkController)> _paper(int i) async {
    final note = await _app.notes.open(_app.conceptNotePath(widget.concepts[i].id));
    final doc = note.load();
    final c = InkController(settings: _app.ink);
    if (!doc.isEmpty) c.load(doc);
    note
      ..beforeRemote = _flush
      ..onRemote = (put, drop, height) {
        c.mergeRemote(put, drop, pageHeight: height);
        return true;
      };
    return (note, c);
  }

  void _close((NoteSession, InkController) paper) {
    paper.$1.close();
    WidgetsBinding.instance.addPostFrameCallback((_) => paper.$2.dispose());
  }

  /// 앞뒤 개념의 필기를 미리 연다. 나머지는 닫는다.
  Future<void> _prepare(int seq) async {
    if (!mounted || seq != _loadSeq) return;
    final want = [for (final i in [_index + 1, _index - 1]) if (i >= 0 && i < widget.concepts.length) i];
    _near.removeWhere((i, p) {
      if (want.contains(i)) return false;
      _close(p);
      return true;
    });
    for (final i in want) {
      if (_near.containsKey(i)) continue;
      final p = await _paper(i);
      if (!mounted || seq != _loadSeq || _near.containsKey(i)) return _close(p);
      _near[i] = p;
    }
  }

  bool _canStep(int dir) => _goal + dir >= 0 && _goal + dir < widget.concepts.length;
  void _step(int dir) {
    if (_canStep(dir)) _open(_goal + dir);
  }

  /// 버튼: 손으로 넘길 때와 같은 책장이 넘어간다 (3D 수업은 바로).
  void _turnBy(int dir) {
    final sheet = _canvas.currentState;
    sheet == null ? _step(dir) : sheet.turn(dir);
  }

  /// 넘기는 동안 밑에 비치는 앞뒤 개념 (필기까지, 보기만). 3D 수업은 웹 화면이라 비치지 않는다.
  Widget? _peek(BuildContext context, int dir) {
    if (!_canStep(dir)) return null;
    final c = widget.concepts[_goal + dir], ink = _near[_goal + dir]?.$2;
    if (c.lesson3d.isNotEmpty || ink == null) return null;
    return Stack(children: [
      ConceptSheet(key: ValueKey('peek-${c.id}'), concept: c, serif: _app.settings.examFont),
      Positioned.fill(child: CustomPaint(painter: CommittedInkPainter(ink))),
    ]);
  }

  void _fitPage() {
    if (!mounted) return;
    final box = _sheetKey.currentContext?.findRenderObject();
    final c = _ink;
    if (box is! RenderBox || !box.hasSize || c == null) return;
    final want = box.size.height + 360;
    if (c.pageHeight < want) setState(() => c.pageHeight = want);
  }

  void _changed() {
    _dirty = true;
    _save?.cancel();
    _save = Timer(const Duration(seconds: 1), _flush);
  }

  void _flush() {
    _save?.cancel();
    final c = _ink;
    if (c == null || !_dirty) return;
    _dirty = false;
    _note?.save(c.toDocument());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 다른 앱으로 넘어가거나 꺼지기 전에 필기를 바로 저장
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.inactive) _flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flush();
    final c = _ink, note = _note;
    if (c != null && note != null) {
      c.committed.removeListener(_changed);
      _close((note, c));
    }
    _near.values.forEach(_close);
    super.dispose();
  }

  List<Problem> _problems() {
    final bank = _app.bank;
    final w = widget.workbookId == null ? null : bank.workbook(widget.workbookId!);
    return bank.problemsExplainedBy(_c, within: w == null ? null : [for (final x in _app.bookOf(w).workbooks) ...bank.problemsOf(x)]);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = _c;
    final ink = _ink;
    final read = app.isConceptRead(c.id);
    final ps = _problems();
    final lesson = c.lesson3d.isNotEmpty;
    void solve() => SolveScreen.open(context,
        title: c.title.isEmpty ? '개념 문제' : '${c.title} · 문제',
        problems: ps,
        backLabel: '개념으로',
        solutionAfterGrade: true);
    TextButton turn(String key, String label, int dir) => TextButton(
          key: Key(key),
          style: TextButton.styleFrom(minimumSize: const Size(56, 48)),
          onPressed: _canStep(dir) ? () => _turnBy(dir) : null,
          child: Text(label),
        );
    final prev = turn('lesson-prev', '이전', -1), next = turn('lesson-next', '다음', 1);
    final many = widget.concepts.length > 1;
    final solveButton = ps.isEmpty
        ? null
        : FilledButton(
            key: const Key('concept-solve'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: solve,
            child: Text('문제 풀기 · ${ps.length}문항', maxLines: 1, softWrap: false));
    return InkPageFrame(
      title: c.title.isEmpty ? '개념' : c.title,
      actions: [
        if (many) Text('${_index + 1} / ${widget.concepts.length}', style: AppText.note),
        TextButton(
          key: const Key('concept-read'),
          style: TextButton.styleFrom(
              minimumSize: const Size(56, 48), foregroundColor: read ? AppColors.ink : AppColors.inkMuted),
          onPressed: () => app.setConceptRead(c.id, !read),
          child: Text(read ? '읽음' : '안 읽음', semanticsLabel: read ? '읽음 표시 빼기' : '읽음으로 표시'),
        ),
      ],
      ink: lesson ? null : ink,
      onSettingsChanged: () => app.updateInk((_) {}),
      onResetView: () => _canvas.currentState?.resetView(),
      page: lesson
          ? Lesson3DView(key: ValueKey('lesson-${c.id}'), html: c.lesson3d)
          : ColoredBox(
              color: AppColors.paperDeep,
              child: ink == null
                  ? const Center(child: CircularProgressIndicator())
                  : Stack(children: [
                      Positioned.fill(
                        child: InkCanvas(
                          key: _canvas,
                          controller: ink,
                          onTurn: _step,
                          canTurn: _canStep,
                          peek: _peek,
                          underlay: NotificationListener<SizeChangedLayoutNotification>(
                            // 그림이 다 풀려 높이가 정해지면(또는 바뀌면) 종이도 그만큼 늘린다
                            onNotification: (_) {
                              WidgetsBinding.instance.addPostFrameCallback((_) => _fitPage());
                              return false;
                            },
                            child: SizeChangedLayoutNotifier(
                              child: ConceptSheet(key: _sheetKey, concept: c, serif: app.settings.examFont),
                            ),
                          ),
                        ),
                      ),
                      Positioned(left: 0, right: 0, bottom: 16, child: Center(child: ShapeSnapHint(controller: ink))),
                      Positioned(left: 16, right: 16, bottom: 52, child: Center(child: PlacingHint(controller: ink))),
                    ]),
            ),
      bar: !many && ps.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Row(mainAxisAlignment: many ? MainAxisAlignment.spaceBetween : MainAxisAlignment.center, children: [
                if (many) prev,
                if (solveButton != null)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [AnswerTally(app, ps), solveButton]),
                    ),
                  ),
                if (many) next,
              ]),
            ),
      compact: [if (many) ...[prev, next], if (solveButton != null) ...[AnswerTally(app, ps), solveButton]],
    );
  }
}

/// 종이(너비 1000) 위에 놓이는 개념 한 장: 종류 · 제목 · 본문.
/// PDF 쪽 이미지([Concept.images])가 있으면 제목·본문 대신 그 쪽들을 종이 너비에 꼭 맞게 위아래로 펼친다 (PDF 그대로).
class ConceptSheet extends StatefulWidget {
  const ConceptSheet({super.key, required this.concept, this.serif = true});
  final Concept concept;
  final bool serif;

  @override
  State<ConceptSheet> createState() => _ConceptSheetState();
}

class _ConceptSheetState extends State<ConceptSheet> {
  List<Uint8List?> _pages = const [];

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(ConceptSheet old) {
    super.didUpdateWidget(old);
    if (old.concept.id != widget.concept.id || !identical(old.concept.images, widget.concept.images)) _decode();
  }

  /// `data:image/…;base64,…` 를 한 번만 풀어 둔다 (그릴 때마다 풀면 느리다).
  void _decode() {
    _pages = [
      for (final u in widget.concept.images)
        u.startsWith('data:') && u.contains(',')
            ? () {
                try {
                  return base64Decode(u.substring(u.indexOf(',') + 1));
                } catch (_) {
                  return null;
                }
              }()
            : null,
    ];
  }

  Widget _page(int i) {
    final bytes = i < _pages.length ? _pages[i] : null;
    final url = widget.concept.images[i];
    // 2000px 로 풀어 두 배까지 확대해도 선명하게 (너무 큰 그림이 메모리를 먹지 않게 상한)
    final image = bytes != null
        ? Image.memory(bytes, width: 1000, fit: BoxFit.fitWidth, cacheWidth: 2000, filterQuality: FilterQuality.medium, gaplessPlayback: true)
        : Image.network(url, width: 1000, fit: BoxFit.fitWidth, cacheWidth: 2000, errorBuilder: (_, __, ___) => const SizedBox(height: 200));
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.concept;
    if (c.images.isNotEmpty) {
      return SizedBox(
        width: 1000,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < c.images.length; i++) _page(i),
          if (c.body.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(64, 24, 64, 24),
              child: MathText(c.body, style: const TextStyle(fontSize: 27, height: 1.85, color: AppColors.ink)),
            ),
        ]),
      );
    }
    final face = widget.serif ? AppTheme.serif : AppTheme.font;
    return SizedBox(
      width: 1000,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(64, 72, 64, 40),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // 이 종이에 쓴 필기는 자리(좌표)로 저장된다. 머리 줄 높이를 바꾸면 예전 필기가 글에서 밀리니 그대로 둔다.
          SizedBox(
            height: c.topic.isEmpty ? 28.75 : 33,
            child: Text(c.topic.isEmpty ? c.kind : '${c.kind} · ${c.topic}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note.copyWith(fontSize: 21, height: 1.3)),
          ),
          const SizedBox(height: 14),
          if (c.title.isNotEmpty)
            Text(c.title,
                style: TextStyle(fontSize: 44, fontWeight: FontWeight.w600, height: 1.25, fontFamily: face, letterSpacing: -1)),
          const SizedBox(height: 43),
          MathText(c.body, style: TextStyle(fontSize: 27, height: 1.85, fontFamily: face, color: AppColors.ink)),
          if (showsOrigin(context) && (c.source ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(c.source!, style: const TextStyle(fontSize: 20, color: AppColors.inkMuted)),
            ),
        ]),
      ),
    );
  }
}
