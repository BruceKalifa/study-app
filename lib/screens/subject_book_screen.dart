import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/book_rows.dart';
import 'answer_key_screen.dart';
import 'open_book.dart';
import 'solution_screen.dart';
import 'solve_screen.dart';

/// 과목 책 한 권: 1권(개념 → N제 → 실전모의고사)과 2권(해설).
/// 넓은 화면은 왼쪽에 책 이름·진도, 오른쪽에 차례. 폰에서는 위아래로.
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
  static final _flush = TextButton.styleFrom(
      minimumSize: const Size(48, 48), padding: EdgeInsets.zero, alignment: Alignment.centerLeft, foregroundColor: AppColors.accent);

  int _volume = 1;

  /// 처음 모습과 반대로 접거나 펼친 묶음.
  final Set<String> _flipped = {};

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final group = app.bookById(widget.bookId);
    if (group == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('교재를 찾을 수 없어요')));
    final book = SubjectBook.of(app.bank, group);
    final next = app.nextInBook(book);

    return Scaffold(
      appBar: AppBar(actions: [_menu(app, book), const SizedBox(width: 8)]),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final contents = _volume == 1 ? _volume1(app, book, next) : _volume2(app, book);
          if (box.maxWidth < 900) {
            final side = box.maxWidth < 600 ? 20.0 : 40.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(side, 4, side, 48),
              children: [..._summary(app, book, next), const SizedBox(height: 28), _tabs(), const SizedBox(height: 20), ...contents],
            );
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 392,
              child: ListView(padding: const EdgeInsets.fromLTRB(40, 4, 32, 40), children: _summary(app, book, next)),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(40, 4, 56, 56),
                children: [_tabs(), const SizedBox(height: 20), ...contents],
              ),
            ),
          ]);
        }),
      ),
    );
  }

  void _solve(SubjectBook book, BookSection s, int from, {bool exam = false}) =>
      solveSection(context, book, s, from, exam: exam);

  void _read(SubjectBook book, Concept c) {
    final w = book.group.workbooks.firstWhere((w) => w.conceptIds.contains(c.id), orElse: () => book.group.first);
    openConcept(context,
        concepts: book.concepts, c: c, workbookId: w.id, color: Color(AppScope.read(context).bank.subject(w.course)?.color ?? 0xFF5B6475));
  }

  // ------------------------------------------------------------ 책 이름 · 진도

  List<Widget> _summary(AppState app, SubjectBook book, (BookSection, int)? next) {
    final g = book.group;
    final (done, total) = app.bookProgress(g);
    final wrong = [
      for (final s in book.sections)
        for (final p in s.problems)
          if (app.stateOf(p.id).inWrongNote) p
    ];
    final unread = book.concepts.where((c) => !app.isConceptRead(c.id)).firstOrNull;
    final start = next ?? (book.sections.isEmpty ? null : (book.sections.first, 0));
    return [
      Text(app.bank.subject(g.course)?.name ?? '', style: kBookNote.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      Text(g.title, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -1.1, height: 1.25)),
      const SizedBox(height: 28),
      if (total > 0) MarkedProgress(done: done, total: total),
      const SizedBox(height: 24),
      if (start != null) ...[
        FilledButton(
          key: const Key('book-continue'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.accent, minimumSize: const Size.fromHeight(54)),
          onPressed: () => _solve(book, start.$1, start.$2),
          child: Text(next == null ? '처음부터 다시 풀기' : (done == 0 ? '풀기 시작' : '이어서 풀기')),
        ),
        const SizedBox(height: 8),
        Text(next == null ? '모든 문항을 풀었어요' : '${start.$1.fullTitle}, ${start.$1.numbers[start.$2]}번부터', style: kBookNote),
        const SizedBox(height: 16),
      ],
      if (book.concepts.isNotEmpty)
        OutlinedButton(
          key: const Key('book-read'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () => _read(book, unread ?? book.concepts.first),
          child: Text(unread == null ? '개념 다시 읽기' : '개념 이어서 읽기'),
        ),
      if (wrong.isNotEmpty) ...[
        const SizedBox(height: 4),
        TextButton(
          key: const Key('book-wrong'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => SolveScreen.open(context, title: '${g.title} · 다시 풀기', problems: wrong, mode: 'review'),
          child: Text('틀린 ${wrong.length}문항 다시 풀기'),
        ),
      ],
      if (!app.isTeacher && !app.hasBook(g)) ...[
        const SizedBox(height: 4),
        TextButton(
          key: const Key('book-shelf'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppColors.accent),
          onPressed: () => toggleBook(context, g),
          child: const Text('내 교재에 담기'),
        ),
      ],
    ];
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

  Widget _tabs() => Row(children: [
        for (final (v, name, what) in const [(1, '1권', '본책'), (2, '2권', '해설')]) ...[
          Semantics(
            selected: _volume == v,
            button: true,
            child: InkWell(
              key: Key('volume-$v'),
              onTap: () => setState(() => _volume = v),
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: _volume == v ? AppColors.ink : AppColors.paper, width: 2))),
                child: Text('$name $what',
                    style: TextStyle(
                        fontSize: 17,
                        letterSpacing: -0.3,
                        fontWeight: _volume == v ? FontWeight.w800 : FontWeight.w600,
                        color: _volume == v ? AppColors.ink : AppColors.inkMuted)),
              ),
            ),
          ),
          const SizedBox(width: 28),
        ],
      ]);

  // ------------------------------------------------------------ 1권

  List<Widget> _volume1(AppState app, SubjectBook book, (BookSection, int)? next) {
    final read = book.concepts.where((c) => app.isConceptRead(c.id)).length;
    final perUnit = <String, int>{};
    for (final c in book.concepts) {
      perUnit[c.unit] = (perUnit[c.unit] ?? 0) + 1;
    }
    String? unit;
    return [
      if (book.chapters.isNotEmpty) ...[
        QuietHead('개념', note: read == 0 ? '${book.chapters.length}장' : '${book.chapters.length}장 가운데 $read장 읽음'),
        for (final (i, ch) in book.chapters.indexed) ...[
          // 한 단원에 개념이 여럿이면 단원 이름을 한 번 적는다
          if (ch.concept.unit != unit && (unit = ch.concept.unit).isNotEmpty && perUnit[unit]! > 1)
            Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(unit, style: kBookNote)),
          _ChapterRow(
            index: i + 1,
            chapter: ch,
            onRead: () => _read(book, ch.concept),
            onExamples: ch.examples == null ? null : () => _solve(book, ch.examples!, 0),
          ),
        ],
        const SizedBox(height: 40),
      ],
      for (final (part, sections) in [(BookPart.practice, book.practice), (BookPart.mock, book.mocks)])
        if (sections.isNotEmpty) ...[
          QuietHead(part.label, note: _partNote(app, part, sections)),
          for (final s in sections)
            _section(app, s, startsOpen: identical(s, next?.$1), onNumber: (i) => _solve(book, s, i), actions: [
              TextButton(
                style: _flush,
                key: Key('solve-${s.fullTitle}'),
                onPressed: () {
                  final i = s.problems.indexWhere((p) => !app.isSolved(p.id));
                  _solve(book, s, i < 0 ? 0 : i);
                },
                child: Text(s.problems.every((p) => app.isSolved(p.id)) ? '다시 풀기' : '풀기'),
              ),
              if (part == BookPart.mock)
                TextButton(
                  style: _flush,
                  key: Key('exam-${s.fullTitle}'),
                  onPressed: () => _solve(book, s, 0, exam: true),
                  child: const Text('시험처럼 풀기'),
                ),
            ]),
          const SizedBox(height: 40),
        ],
    ];
  }

  static String _partNote(AppState app, BookPart part, List<BookSection> sections) {
    final total = sections.fold(0, (n, s) => n + s.problems.length);
    final done = sections.fold(0, (n, s) => n + s.problems.where((p) => app.isSolved(p.id)).length);
    return [
      if (part == BookPart.mock) '${sections.length}회',
      done == 0 ? '$total문항' : '$total문항 가운데 $done문항 풀이',
    ].join(' · ');
  }

  // ------------------------------------------------------------ 2권

  List<Widget> _volume2(AppState app, SubjectBook book) {
    if (!book.sections.any((s) => s.problems.any((p) => p.hasSolution))) {
      return const [Padding(padding: EdgeInsets.symmetric(vertical: 28), child: Text('아직 해설이 없는 교재예요', style: kBookNote))];
    }
    return [
      const Text('문항 번호를 누르면 해설이 열려요. 아직 안 푼 문항은 보여 주기 전에 한 번 물어봐요.', style: kBookNote),
      const SizedBox(height: 16),
      for (final part in BookPart.values)
        if (book.sections.any((s) => s.part == part)) ...[
          QuietHead('${part.label} 해설'),
          for (final s in book.sections)
            if (s.part == part)
              _section(app, s,
                  startsOpen: true,
                  solutions: true,
                  onNumber: (i) => SolutionScreen.open(context, book: book, section: s, index: i)),
          const SizedBox(height: 40),
        ],
    ];
  }

  // ------------------------------------------------------------ 문항 번호 묶음

  Widget _section(AppState app, BookSection s,
      {required bool startsOpen, required ValueChanged<int> onNumber, List<Widget> actions = const [], bool solutions = false}) {
    final id = '$_volume-${s.fullTitle}';
    final open = startsOpen != _flipped.contains(id);
    final done = s.problems.where((p) => app.isSolved(p.id)).length;
    final name = Text(s.title.isEmpty ? s.part.label : s.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.3, height: 1.3));
    final numbers = [
      for (final (i, p) in s.problems.indexed)
        _Number(
          key: Key('${solutions ? 'solution' : 'problem'}-${p.id}'),
          label: s.numbers[i],
          state: app.isSolved(p.id) ? app.stateOf(p.id).lastCorrect : null,
          onTap: solutions && !p.hasSolution ? null : () => onNumber(i),
        ),
    ];
    const line = BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line)));
    // 번호 몇 개뿐이면 접지 않고 한 줄에
    if (actions.isEmpty && s.problems.length <= 2) {
      return Container(
        decoration: line,
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(children: [Expanded(child: name), const SizedBox(width: 12), ...numbers]),
      );
    }
    return Container(
      decoration: line,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: Key('section-${s.fullTitle}'),
          onTap: () => setState(() => _flipped.remove(id) || _flipped.add(id)),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Expanded(child: name),
              const SizedBox(width: 12),
              Text(solutions || done == 0 ? '${s.problems.length}문항' : '$done / ${s.problems.length}', style: kBookNote),
              const SizedBox(width: 6),
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.inkMuted, size: 22),
            ]),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(children: numbers),
              if (actions.isNotEmpty) Wrap(spacing: 16, children: actions),
            ]),
          ),
      ]),
    );
  }
}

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
    final title = c.title.isEmpty ? (c.unit.isEmpty ? '개념' : c.unit) : c.title;
    return InkWell(
      key: Key('chapter-${c.id}'),
      onTap: onRead,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          SizedBox(width: 36, child: Text('$index', style: kBookNote.copyWith(fontSize: 15))),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.3, height: 1.3)),
            ),
          ),
          if (examples != null)
            TextButton(
              key: Key('examples-${c.id}'),
              onPressed: onExamples,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppColors.inkSoft),
              child: Text('예제 ${examples.problems.length}', style: kBookNote.copyWith(color: AppColors.inkSoft)),
            ),
          SizedBox(
            width: 28,
            child: app.isConceptReview(c.id)
                ? const Icon(Icons.bookmark_rounded, size: 19, color: AppColors.review, semanticLabel: '다시 볼 곳')
                : app.isConceptRead(c.id)
                    ? const Icon(Icons.check_rounded, size: 19, color: AppColors.correct, semanticLabel: '읽음')
                    : null,
          ),
        ]),
      ),
    );
  }
}

/// 문항 번호 하나. 맞았으면 초록 밑줄, 틀렸으면 빨간 숫자와 밑줄, 아직이면 옅게.
class _Number extends StatelessWidget {
  const _Number({super.key, required this.label, required this.state, required this.onTap});
  final String label;
  final bool? state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final mark = s == null ? null : (s ? AppColors.correct : AppColors.wrong);
    return Semantics(
      button: true,
      label: '$label번${s == null ? '' : (s ? ', 맞음' : ', 틀림')}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
          padding: const EdgeInsets.only(right: 14),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 11),
            Text(label,
                style: TextStyle(
                    fontSize: 15.5,
                    height: 1.3,
                    fontFeatures: AppColors.tabular,
                    fontWeight: s == null ? FontWeight.w500 : FontWeight.w700,
                    color: onTap == null
                        ? AppColors.lineStrong
                        : s == null
                            ? AppColors.inkSoft
                            : (s ? AppColors.ink : AppColors.wrong))),
            const SizedBox(height: 3),
            Container(width: 16, height: 2, color: mark),
          ]),
        ),
      ),
    );
  }
}
