import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/analysis_panels.dart' show AnswerTally;
import '../widgets/book_rows.dart' show toggleBook;
import '../widgets/common.dart';
import 'answer_key_screen.dart';
import 'book_wait.dart';
import 'open_book.dart';
import 'solution_screen.dart';
import 'solve_screen.dart';

/// 책 한 권을 펼친 틀 (과목 책 · 교재 · 회차 · 풀이 결과).
/// 태블릿과 가로로 든 폰은 왼쪽에 책 이름과 할 일, 오른쪽에 차례. 그 밖에는 위아래로.
class BookFrame extends StatelessWidget {
  const BookFrame({
    super.key,
    this.barTitle,
    this.barActions = const [],
    required this.title,
    this.tag,
    this.note,
    this.now,
    this.button,
    this.links = const [],
    this.tabs,
    this.contentsId,
    required this.contents,
  });
  final String? barTitle;
  final List<Widget> barActions;
  final String title;

  /// 이름 옆 작은 박스 (어느 학교 판인지).
  final Widget? tag;
  final String? note;

  /// 지금 할 일 하나 (어디부터인지)와 그 버튼.
  final String? now;
  final Widget? button;

  /// 나머지 할 수 있는 일 (글자 버튼).
  final List<Widget> links;
  final Widget? tabs;

  /// 이 값이 바뀌면 따로 넘기는 차례(두 단)를 맨 위부터 다시 보인다.
  final Object? contentsId;
  final List<Widget> contents;

  /// 차례가 담긴 스크롤.
  static const contentsKey = Key('book-contents');

  /// 왼쪽 끝이 본문에 맞는 글자 버튼.
  static final ButtonStyle link = TextButton.styleFrom(
      minimumSize: const Size(44, 48),
      padding: const EdgeInsets.only(right: 22),
      alignment: Alignment.centerLeft,
      foregroundColor: AppColors.inkSoft);

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    final two = l.wide || l.short;
    final head = <Widget>[
      PageTitle(title, tag: tag, note: note),
      SizedBox(height: l.short ? 12 : 22),
      if (button != null && now != null)
        FocusPanel(
          padding: l.short ? const EdgeInsets.all(16) : null,
          child: ActionRow(breakAt: 420, actions: [button!], child: Text(now!, style: AppText.row)),
        )
      else if (button != null)
        Align(alignment: Alignment.centerLeft, child: button),
      if (links.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(children: links)),
    ];
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: l.short ? 48 : null,
        title: barTitle == null ? null : Text(barTitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [...barActions, const SizedBox(width: 8)],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, box) {
          if (!two) {
            final side = math.max(l.gutter, (box.maxWidth - 760) / 2);
            return ListView(
              key: contentsKey,
              padding: EdgeInsets.fromLTRB(side, 4, side, 48),
              children: [
                ...head,
                const SizedBox(height: 24),
                if (tabs != null) ...[tabs!, const SizedBox(height: 16)],
                ...contents,
              ],
            );
          }
          final gap = l.short ? 32.0 : 64.0;
          final left = l.short ? math.min(330.0, box.maxWidth * .4) : 420.0;
          final right = math.max(l.gutter, box.maxWidth - left - gap - 760);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: left, child: ListView(padding: EdgeInsets.fromLTRB(l.gutter, 4, 0, 32), children: head)),
            SizedBox(width: gap),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (tabs != null) Padding(padding: EdgeInsets.only(right: right, bottom: 8), child: tabs),
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(contentsId),
                    child: ListView(key: contentsKey, padding: EdgeInsets.fromLTRB(0, 4, right, 48), children: contents),
                  ),
                ),
              ]),
            ),
          ]);
        }),
      ),
    );
  }
}

/// 과목 책 한 권: 1권(개념 → N제 → 실전모의고사)과 2권(해설). 책의 차례 면처럼 보인다.
class SubjectBookScreen extends StatefulWidget {
  const SubjectBookScreen({super.key, required this.bookId});
  final String bookId;

  /// 목록에서는 [openBook] 을 쓴다 (잠긴 교재를 거기서 막는다).
  static Future<void> open(BuildContext context, String bookId) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SubjectBookScreen(bookId: bookId)));

  @override
  State<SubjectBookScreen> createState() => _SubjectBookScreenState();
}

class _SubjectBookScreenState extends State<SubjectBookScreen> {
  /// 해설(2권)을 보는 중인가.
  bool _solutions = false;

  /// 직접 접거나 펼친 묶음. 풀기 시작한 묶음도 펼쳐 두어, 돌아왔을 때 방금 푼 표시가 보인다.
  final Map<String, bool> _open = {};

  /// 갈래마다 마지막으로 펼치거나 푼 묶음. 해설로 넘어가면 같은 단원 · 회차가 펼쳐진다.
  final Map<BookPart, String> _last = {};

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final group = app.bookById(widget.bookId);
    if (group == null) return BookWait(bookId: widget.bookId);
    final book = SubjectBook.of(app.bank, group);
    final next = app.nextInBook(book);
    // 본책에는 있는 갈래만, 해설에는 해설이 있는 갈래만
    final parts = [
      for (final p in BookPart.values)
        if (_solutions
            ? _sections(book, p).any((s) => s.problems.any((q) => q.hasSolution))
            : (p == BookPart.example ? book.chapters.isNotEmpty : _sections(book, p).isNotEmpty))
          p,
    ];
    final last = app.settings.bookParts[group.id];
    final part = parts.where((p) => p.name == last).firstOrNull ?? parts.firstOrNull ?? BookPart.example;

    final g = book.group;
    final (done, total) = app.bookProgress(g);
    final wrong = [
      for (final s in book.sections)
        for (final p in s.problems)
          if (app.stateOf(p.id).inWrongNote) p
    ];
    final unread = book.concepts.where((c) => !app.isConceptRead(c.id)).firstOrNull;
    final start = next ?? (book.sections.isEmpty ? null : (book.sections.first, 0));
    return BookFrame(
      barActions: [
        // 해설(2권)은 같은 갈래를 고른 채 드나든다
        TextButton(
          key: Key(_solutions ? 'volume-1' : 'volume-2'),
          style: TextButton.styleFrom(minimumSize: const Size(56, 48), foregroundColor: AppColors.inkSoft),
          onPressed: () => setState(() {
            _solutions = !_solutions;
            _open.removeWhere((id, _) => id.startsWith('true-'));
          }),
          child: Text(_solutions ? '문제' : '해설'),
        ),
        _menu(app, book),
      ],
      title: g.name,
      tag: EditionBox.of(g, large: true),
      note: total == 0 ? null : '$total문항 가운데 $done문항 풀이',
      button: start == null
          ? null
          : FilledButton(
              key: const Key('book-continue'),
              onPressed: () => _solve(book, start.$1, start.$2),
              child: Text(next == null ? '처음부터 다시 풀기' : (done == 0 ? '풀기 시작' : '이어서 풀기')),
            ),
      now: start == null
          ? null
          : (next == null ? '모든 문항을 풀었어요' : '${start.$1.fullTitle}, ${start.$1.numbers[start.$2]}번부터'),
      links: [
        if (wrong.isNotEmpty)
          TextButton(
            key: const Key('book-wrong'),
            style: BookFrame.link,
            onPressed: () => SolveScreen.open(context, title: '${g.title} · 다시 풀기', problems: wrong, mode: 'review'),
            child: Text('틀린 ${wrong.length}문항 다시 풀기'),
          ),
        if (!app.isTeacher && !app.hasBook(g))
          TextButton(
            key: const Key('book-shelf'),
            style: BookFrame.link,
            onPressed: () => toggleBook(context, g),
            child: const Text('내 교재에 담기'),
          ),
      ],
      tabs: parts.length < 2
          ? null
          : _PartPicker(
              parts: [for (final p in parts) (p, _progress(app, book, p))],
              selected: part,
              onChanged: (p) => _choose(p),
            ),
      contentsId: part,
      contents: [
        if (_solutions)
          ..._solutionList(app, book, part)
        else
          ...switch (part) {
            BookPart.example => _conceptList(app, book, unread),
            BookPart.practice => _practiceList(app, book, next?.$1),
            BookPart.mock => _mockList(app, book, next?.$1),
          },
      ],
    );
  }

  /// 갈래를 고른다. 교재마다 기억해 다시 들어와도 그대로다.
  void _choose(BookPart p) {
    final app = AppScope.read(context);
    if (app.settings.bookParts[widget.bookId] == p.name) return;
    app.updateSettings((s) => s.bookParts[widget.bookId] = p.name);
  }

  static List<BookSection> _sections(SubjectBook book, BookPart p) => switch (p) {
        BookPart.example => [for (final c in book.chapters) if (c.examples case final e?) e],
        BookPart.practice => book.practice,
        BookPart.mock => book.mocks,
      };

  /// 푼 문항 / 전체. 예제가 없는 개념은 읽은 장 / 전체.
  static String _progress(AppState app, SubjectBook book, BookPart part) {
    final ps = [for (final s in _sections(book, part)) ...s.problems];
    if (ps.isEmpty) return '${book.concepts.where((c) => app.isConceptRead(c.id)).length} / ${book.concepts.length}장';
    return '${ps.where((p) => app.isSolved(p.id)).length} / ${ps.length}';
  }

  /// 풀기 시작한 갈래와 묶음을 펼쳐 둔다. 돌아오면 방금 푼 곳이 보인다.
  void _solve(SubjectBook book, BookSection s, int from, {bool exam = false}) {
    _open['false-${s.fullTitle}'] = true;
    _last[s.part] = s.fullTitle;
    _choose(s.part);
    solveSection(context, book, s, from, exam: exam);
  }

  void _read(SubjectBook book, Concept c) {
    final w = book.group.workbooks.firstWhere((w) => w.conceptIds.contains(c.id), orElse: () => book.group.first);
    openConcept(context,
        concepts: book.concepts, c: c, workbookId: w.id, color: Color(AppScope.read(context).bank.subject(w.course)?.color ?? 0xFF5B6475));
  }

  Widget _menu(AppState app, SubjectBook book) => PopupMenuButton<VoidCallback>(
        key: const Key('book-menu'),
        tooltip: '더 보기',
        icon: const Icon(Icons.more_horiz_rounded),
        onSelected: (go) => go(),
        itemBuilder: (_) => [
          for (final w in book.group.workbooks)
            if (w.problemIds.isNotEmpty)
              PopupMenuItem(
                value: () => AnswerKeyScreen.open(context, w.id),
                child: Text(book.group.workbooks.length == 1 ? '답안표' : '답안표 · ${w.stage}'),
              ),
          if (!app.isTeacher && app.hasBook(book.group))
            PopupMenuItem(
              key: const Key('book-shelf-remove'),
              value: () => toggleBook(context, book.group),
              child: const Text('내 교재에서 빼기'),
            ),
        ],
      );

  // ------------------------------------------------------------ 갈래마다의 차례

  /// 고르는 줄이 없는(한 갈래뿐인) 책에서는 갈래 이름을 적는다. 그 아래는 이 갈래에서 할 수 있는 일.
  List<Widget> _head(String name, SubjectBook book, List<Widget> actions) {
    final alone = [book.chapters, book.practice, book.mocks].where((l) => l.isNotEmpty).length < 2;
    return [
      if (alone) SectionHeader(name),
      if (actions.isNotEmpty) Wrap(children: actions),
    ];
  }

  List<Widget> _conceptList(AppState app, SubjectBook book, Concept? unread) {
    final read = book.concepts.where((c) => app.isConceptRead(c.id)).length;
    final perUnit = <String, int>{};
    for (final c in book.concepts) {
      perUnit[c.unit] = (perUnit[c.unit] ?? 0) + 1;
    }
    String? unit;
    return [
      ..._head('개념', book, [
        if (book.examples != null)
          TextButton(
            key: const Key('book-examples'),
            style: BookFrame.link,
            onPressed: () => _pickExamples(app, book),
            child: const Text('예제만 모아 풀기'),
          ),
        if (book.concepts.isNotEmpty)
          TextButton(
            key: const Key('book-read'),
            style: BookFrame.link,
            onPressed: () => _read(book, unread ?? book.concepts.first),
            child: Text(unread == null ? '개념 다시 읽기' : '개념 이어서 읽기 · $read / ${book.concepts.length}장'),
          ),
      ]),
      for (final (i, ch) in book.chapters.indexed) ...[
        // 한 단원에 개념이 여럿이면 단원 이름을 한 번 적는다
        if (ch.concept.unit != unit && (unit = ch.concept.unit).isNotEmpty && perUnit[unit]! > 1)
          Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(unit, style: AppText.note)),
        _ChapterRow(
          index: i + 1,
          chapter: ch,
          onRead: () => _read(book, ch.concept),
          onExamples: ch.examples == null ? null : () => _solve(book, ch.examples!, 0),
        ),
      ],
    ];
  }

  static bool _left(AppState app, BookSection s) => s.problems.any((p) => !app.isSolved(p.id));

  Widget _solveLink(AppState app, SubjectBook book, BookSection s) => TextButton(
        style: BookFrame.link,
        key: Key('solve-${s.fullTitle}'),
        onPressed: () {
          final i = s.problems.indexWhere((p) => !app.isSolved(p.id));
          _solve(book, s, i < 0 ? 0 : i);
        },
        child: Text(_left(app, s) ? '풀기' : '다시 풀기'),
      );

  /// N제: 전체를 이어서 풀거나, 단원을 골라 푼다.
  List<Widget> _practiceList(AppState app, SubjectBook book, BookSection? now) {
    final all = BookSection(BookPart.practice, '', [for (final s in book.practice) ...s.problems],
        [for (final s in book.practice) ...s.numbers]);
    final from = all.problems.indexWhere((p) => !app.isSolved(p.id));
    final first = book.practice.where((s) => _left(app, s)).firstOrNull;
    return [
      ..._head(BookPart.practice.label, book, [
        if (book.practice.length > 1)
          TextButton(
            key: const Key('practice-all'),
            style: BookFrame.link,
            onPressed: () => _solve(book, all, from < 0 ? 0 : from),
            child: Text(from < 0 ? '전체 다시 풀기' : '전체 이어서 풀기'),
          ),
      ]),
      for (final s in book.practice)
        _section(app, s,
            now: identical(s, now),
            first: identical(s, first),
            onNumber: (i) => _solve(book, s, i),
            actions: [_solveLink(app, book, s)]),
    ];
  }

  /// 실전모의고사: 회차를 골라 시험처럼 풀거나 그냥 푼다.
  List<Widget> _mockList(AppState app, SubjectBook book, BookSection? now) {
    final first = book.mocks.where((s) => _left(app, s)).firstOrNull;
    return [
      ..._head(BookPart.mock.label, book, const []),
      for (final s in book.mocks)
        _section(app, s,
            now: identical(s, now),
            first: identical(s, first),
            note: s.minutes == null ? '${s.problems.length}문항' : '${s.problems.length}문항 · ${s.minutes}분',
            onNumber: (i) => _solve(book, s, i),
            actions: [
              TextButton(
                style: BookFrame.link,
                key: Key('exam-${s.fullTitle}'),
                onPressed: () => _solve(book, s, 0, exam: true),
                child: const Text('시험처럼 풀기'),
              ),
              _solveLink(app, book, s),
            ]),
    ];
  }

  // ------------------------------------------------------------ 해설

  /// 본책과 같은 차례. 본책에서 보던 단원 · 회차가 펼쳐져 있고, 번호를 누르면 바로 그 해설로 간다.
  List<Widget> _solutionList(AppState app, SubjectBook book, BookPart part) {
    final sections = [for (final s in _sections(book, part)) if (s.problems.any((p) => p.hasSolution)) s];
    if (sections.isEmpty) {
      return const [Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Text('아직 해설이 없는 교재예요', style: AppText.note))];
    }
    final at = sections.where((s) => s.fullTitle == _last[part]).firstOrNull ??
        sections.where((s) => _left(app, s)).firstOrNull ??
        sections.first;
    return [
      SectionHeader('${part.label} 해설'),
      for (final s in sections)
        _section(app, s,
            solutions: true,
            first: identical(s, at),
            note: part == BookPart.mock ? '${s.problems.length}문항' : null,
            onNumber: (i) => SolutionScreen.open(context, book: book, section: s, index: i)),
    ];
  }

  // ------------------------------------------------------------ 예제만 모아 풀기

  /// 책 전체의 안 푼 예제부터 · 틀린 예제만 · 단원별로 고른다. 고르면 판을 닫고 바로 푼다.
  Future<void> _pickExamples(AppState app, SubjectBook book) async {
    final all = book.examples!;
    List<Problem> open(BookSection s) => [for (final p in s.problems) if (!app.isSolved(p.id)) p];
    BookSection only(BookSection s, List<Problem> ps) =>
        BookSection(s.part, s.title, ps, [for (final p in ps) s.numbers[s.problems.indexOf(p)]]);
    final left = open(all);
    final wrong = [for (final p in all.problems) if (app.stateOf(p.id).inWrongNote) p];
    final done = all.problems.length - left.length;
    final units = book.exampleUnits;
    final picked = await showModalBottomSheet<(BookSection, bool)>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        left: false,
        right: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .86),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
            children: [
              SectionHeader('예제만 모아 풀기', subtitle: '${all.problems.length}문항 가운데 $done문항 풀이'),
              if (left.isNotEmpty)
                LedgerRow(done == 0 ? '처음부터 풀기' : '안 푼 예제부터 이어 풀기',
                    key: const Key('examples-continue'),
                    accent: true,
                    value: '${left.length}문항',
                    onTap: () => Navigator.pop(ctx, (only(all, left), false))),
              if (wrong.isNotEmpty)
                LedgerRow('틀린 예제만 다시 풀기',
                    key: const Key('examples-wrong'),
                    value: '${wrong.length}문항',
                    onTap: () => Navigator.pop(ctx, (only(all, wrong), true))),
              if (done > 0)
                LedgerRow('처음부터 다시 풀기',
                    key: const Key('examples-all'),
                    value: '${all.problems.length}문항',
                    onTap: () => Navigator.pop(ctx, (all, false))),
              if (units.length > 1) ...[
                const SizedBox(height: 18),
                const SectionHeader('단원별'),
                for (final (i, u) in units.indexed)
                  LedgerRow(u.title.isEmpty ? '그 밖의 예제' : u.title,
                      key: Key('examples-unit-$i'),
                      trailing: _done(app, u),
                      last: i == units.length - 1,
                      onTap: () {
                        final rest = open(u);
                        Navigator.pop(ctx, (rest.isEmpty ? u : only(u, rest), false));
                      }),
              ],
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final (s, review) = picked;
    if (review) {
      SolveScreen.open(context, title: '틀린 예제 다시 풀기', problems: s.problems, mode: 'review');
    } else {
      _solve(book, s, 0);
    }
  }

  // ------------------------------------------------------------ 문항 번호 묶음

  /// 줄 끝의 푼 표시: 맞힌 수 · 틀린 수, 푼 수 / 전체.
  Widget _done(AppState app, BookSection s, {bool accent = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
        AnswerTally(app, s.problems),
        Text('${s.problems.where((p) => app.isSolved(p.id)).length} / ${s.problems.length}',
            style: AppText.note.copyWith(color: accent ? SchoolLook.of(context).accent : AppColors.inkSoft)),
      ]);

  /// 한 줄: 이름 … 푼 수. 누르면 문항 번호가 펼쳐진다. 지금 풀 묶음([now])은 파랑이고,
  /// 이 갈래에서 처음 남은 묶음([first])은 처음부터 펼쳐져 있다.
  Widget _section(AppState app, BookSection s,
      {bool now = false,
      bool first = false,
      String? note,
      required ValueChanged<int> onNumber, List<Widget> actions = const [], bool solutions = false}) {
    final id = '$solutions-${s.fullTitle}';
    final open = _open[id] ?? (now || first);
    final name = s.title.isEmpty ? s.part.label : s.title;
    final numbers = [
      for (final (i, p) in s.problems.indexed)
        _Number(
          key: Key('${solutions ? 'solution' : 'problem'}-${p.id}'),
          label: s.numbers[i],
          state: app.lastResult(p.id),
          onTap: solutions && !p.hasSolution ? null : () => onNumber(i),
        ),
    ];
    // 번호 몇 개뿐이면 접지 않고 한 줄에
    if (actions.isEmpty && s.problems.length <= 2) {
      return LedgerRow(name, trailing: Row(mainAxisSize: MainAxisSize.min, children: numbers));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        expanded: open,
        child: LedgerRow(
          name,
          key: Key('section-${s.fullTitle}'),
          note: note,
          trailing: _done(app, s, accent: now),
          accent: now,
          last: open,
          onTap: () => setState(() {
            _open[id] = !open;
            if (!open) _last[s.part] = s.fullTitle;
          }),
        ),
      ),
      if (open) ...[
        Wrap(children: numbers),
        if (actions.isNotEmpty) Wrap(children: actions),
        const SizedBox(height: 8),
        const Divider(),
      ],
    ]);
  }
}

/// 풀 갈래 고르기: 이름 아래 푼 문항 / 전체. 고른 것만 옅은 면 위에 놓인다.
class _PartPicker extends StatelessWidget {
  const _PartPicker({required this.parts, required this.selected, required this.onChanged});
  final List<(BookPart, String)> parts;
  final BookPart selected;
  final ValueChanged<BookPart> onChanged;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Row(children: [
            for (final (p, progress) in parts)
              Expanded(
                child: Semantics(
                  selected: p == selected,
                  button: true,
                  child: InkWell(
                    key: Key('part-${p.name}'),
                    borderRadius: BorderRadius.circular(AppTheme.radius),
                    onTap: () => onChanged(p),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      decoration: BoxDecoration(
                          color: AppColors.paperDeep.withValues(alpha: p == selected ? 1 : 0),
                          borderRadius: BorderRadius.circular(AppTheme.radius)),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(p == BookPart.example ? '개념' : p.label,
                              style: AppText.row.copyWith(
                                  fontWeight: p == selected ? FontWeight.w600 : FontWeight.w400,
                                  color: p == selected ? AppColors.ink : AppColors.inkSoft)),
                        ),
                        FittedBox(fit: BoxFit.scaleDown, child: Text(progress, style: AppText.note)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

/// 개념 한 장: 번호, 이름 … 읽음, 예제 수.
class _ChapterRow extends StatelessWidget {
  const _ChapterRow({required this.index, required this.chapter, required this.onRead, this.onExamples});
  final int index;
  final BookChapter chapter;
  final VoidCallback onRead;
  final VoidCallback? onExamples;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = chapter.concept;
    final examples = chapter.examples;
    final mark = app.isConceptReview(c.id) ? '다시 볼 곳' : (app.isConceptRead(c.id) ? '읽음' : null);
    return LedgerRow(
      c.title.isEmpty ? (c.unit.isEmpty ? '개념' : c.unit) : c.title,
      key: Key('chapter-${c.id}'),
      lead: '$index',
      onTap: onRead,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (mark != null) Text(mark, style: AppText.note),
        if (examples != null)
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: AnswerTally(app, examples.problems),
          ),
        if (examples != null)
          SectionAction('예제 ${examples.problems.length}', key: Key('examples-${c.id}'), onTap: onExamples),
      ]),
    );
  }
}

/// 문항 번호 하나. 맞혔으면 초록 체크, 틀렸으면 빨강 X. 표시 자리는 늘 남겨 풀고 와도 줄이 밀리지 않는다.
class _Number extends StatelessWidget {
  const _Number({super.key, required this.label, required this.state, required this.onTap});
  final String label;
  final bool? state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return Semantics(
      button: true,
      label: '$label번${s == null ? '' : (s ? ', 맞음' : ', 틀림')}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 46),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label,
                    style: AppText.row.copyWith(
                        color: s != null ? SolvedMark.colorOf(s) : (onTap == null ? AppColors.lineStrong : AppColors.inkSoft))),
                const SizedBox(width: 2),
                SolvedMark(correct: s, size: 15),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
