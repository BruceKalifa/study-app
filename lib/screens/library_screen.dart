import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/billing_parts.dart' show LockedBookList;
import '../core/subject_book.dart';
import '../widgets/book_rows.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/workbook_card.dart';
import 'exam_setup.dart';
import 'open_book.dart';
import 'series_screen.dart';
import 'solve_screen.dart';
import 'workbook_store_screen.dart';

enum _Filter { all, unsolved, wrong, bookmarked }

/// 문제를 묶어 보여 주는 방법: 교재별 · 단원별.
enum _GroupBy { book, unit }

/// Problem browser for one course (units, filters, search).
class CourseBrowser extends StatefulWidget {
  const CourseBrowser({super.key, this.initialSubject, this.standalone = false});
  final String? initialSubject;
  final bool standalone;

  /// 10 variants across subjects, weighted toward weak/wrong problems.
  static void openQuickVariant(BuildContext context, {String? subjectId}) {
    final app = AppScope.read(context);
    final rnd = math.Random();
    final pool = app.bank.all.where((p) => app.hasVariant(p) && (subjectId == null || p.subjectId == subjectId)).toList();
    if (pool.isEmpty) return;
    pool.sort((a, b) {
      double score(Problem p) {
        final s = app.stateOf(p.id);
        final acc = s.attempts == 0 ? 0.6 : s.correct / s.attempts;
        return acc + (s.inWrongNote ? -0.5 : 0) + rnd.nextDouble() * 0.5;
      }

      return score(a).compareTo(score(b));
    });
    final picked = pool.take(10).map(app.makeVariant).toList()..shuffle(rnd);
    SolveScreen.open(context, title: '변형문제 10', problems: picked, mode: 'variant');
  }

  @override
  State<CourseBrowser> createState() => _CourseBrowserState();
}

class _CourseBrowserState extends State<CourseBrowser> {
  String? _subject;
  _Filter _filter = _Filter.all;
  _GroupBy _group = _GroupBy.book;
  int? _difficulty;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _subject = widget.initialSubject;
  }

  bool _match(AppState app, Problem p) {
    final st = app.stateOf(p.id);
    switch (_filter) {
      case _Filter.all:
        break;
      case _Filter.unsolved:
        if (st.attempts > 0) return false;
        break;
      case _Filter.wrong:
        if (!st.inWrongNote) return false;
        break;
      case _Filter.bookmarked:
        if (!st.bookmarked) return false;
        break;
    }
    if (_difficulty != null && p.difficulty != _difficulty) return false;
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      final hay = '${p.topic} ${p.unit} ${MathText.plain(p.stem)} ${p.tags.join(' ')}'.toLowerCase();
      if (!hay.contains(q)) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final subjects = app.bank.subjects;
    final sel = _subject == null ? null : app.bank.subject(_subject!);
    final shown = sel == null ? subjects : [sel];

    final title = sel?.name ?? '교재';
    final search = TextField(
      decoration: const InputDecoration(prefixIcon: Icon(Icons.search_outlined), hintText: '유형, 단원, 내용'),
      onChanged: (v) => setState(() => _query = v.trim()),
    );
    final content = LayoutBuilder(builder: (context, box) {
      final pad = bookPagePadding(context, box.maxWidth);
      return CustomScrollView(slivers: [
        SliverPadding(
          padding: pad.copyWith(top: widget.standalone ? 4 : pad.top, bottom: 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (box.maxWidth < 600) ...[
                PageTitle(title),
                const SizedBox(height: 14),
                search,
              ] else
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: PageTitle(title)),
                  const SizedBox(width: 24),
                  SizedBox(width: 280, child: search),
                ]),
              const SizedBox(height: 12),
              Wrap(spacing: 28, crossAxisAlignment: WrapCrossAlignment.center, children: [
                TextTabs<_GroupBy>(
                  items: const [(_GroupBy.book, '교재별'), (_GroupBy.unit, '단원별')],
                  selected: _group,
                  onChanged: (g) => setState(() => _group = g),
                  keyOf: (g) => Key('browse-by-${g.name}'),
                ),
                if (!widget.standalone)
                  _Pick<String?>(
                    items: [(null, '전체 과목'), for (final s in subjects) (s.id, s.name)],
                    selected: _subject,
                    onChanged: (v) => setState(() => _subject = v),
                  ),
                _Pick<_Filter>(
                  items: const [
                    (_Filter.all, '모든 문제'),
                    (_Filter.unsolved, '안 푼 문제'),
                    (_Filter.wrong, '오답'),
                    (_Filter.bookmarked, '북마크'),
                  ],
                  selected: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                ),
                _Pick<int?>(
                  items: [(null, '모든 난이도'), for (var d = 1; d <= 5; d++) (d, '난이도 $d')],
                  selected: _difficulty,
                  onChanged: (v) => setState(() => _difficulty = v),
                ),
              ]),
            ]),
          ),
        ),
        for (final sliver in _group == _GroupBy.book ? _bookSlivers(context, app) : [for (final s in shown) ..._subjectSlivers(context, app, s)])
          SliverPadding(padding: EdgeInsets.only(left: pad.left, right: pad.right), sliver: SliverToBoxAdapter(child: sliver)),
        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ]);
    });

    if (!widget.standalone) return content;
    return Scaffold(
      appBar: AppBar(
        actions: [
          TextButton(onPressed: () => showExamSetup(context, subjectId: _subject), child: const Text('시험처럼 풀기')),
          TextButton(
              onPressed: () => CourseBrowser.openQuickVariant(context, subjectId: _subject), child: const Text('변형문제 10개')),
          if (kEndlessEnabled)
            TextButton(
                key: const Key('course-endless'),
                onPressed: () => SolveScreen.endless(context, courseId: _subject),
                child: const Text('무한 풀기')),
          SizedBox(width: AppLayout.of(context).gutter - 12),
        ],
      ),
      body: content,
    );
  }

  /// 교재별 보기 — 내 교재 먼저, 그다음 그 밖의 교재. 시리즈(FLOW TYPE…)끼리 묶는다.
  List<Widget> _bookSlivers(BuildContext context, AppState app) {
    bool inSubject(Workbook w) => _subject == null || app.bank.coursesOf(w).contains(_subject);
    final books = [
      for (final w in app.bank.workbooks)
        if (inSubject(w) && app.canSee(w) && app.bank.problemsOf(w).any((p) => _match(app, p))) w,
    ];
    final mine = [for (final w in books) if (app.hasWorkbook(w.id)) w];
    final rest = [for (final w in books) if (!app.hasWorkbook(w.id)) w];
    // 선생님은 담는 교재가 따로 없으니 한 묶음으로
    final sections = app.isTeacher ? [('교재', books)] : [('내 교재', mine), ('그 밖의 교재', rest)];
    final out = <Widget>[];
    for (final (title, list) in sections) {
      if (list.isEmpty) continue;
      out.add(Padding(
        padding: const EdgeInsets.only(top: 24),
        child: SectionHeader(title, subtitle: '${groupBooks(list).length}권'),
      ));
      // 과목 책은 한 줄로 (개념 · N제 · 모의고사를 따로 늘어놓지 않는다)
      for (final g in groupBooks(list)) {
        out.add(g.isBook ? BookRow(group: app.bookOf(g.first), canToggle: !app.isTeacher) : _BookRow(workbook: g.first));
      }
    }
    if (out.isEmpty) out.add(const EmptyState(title: '조건에 맞는 교재가 없어요'));
    return out;
  }

  List<Widget> _subjectSlivers(BuildContext context, AppState app, Subject s) {
    final out = <Widget>[];
    for (final unit in s.units) {
      final all = s.problemsInUnit(unit);
      final ps = all.where((p) => _match(app, p)).toList();
      if (ps.isEmpty) continue;
      final solved = all.where((p) => app.isSolved(p.id)).length;
      final tally = app.byUnit['${s.id}|$unit'];
      out.add(Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader(
            _subject == null ? '${s.name} · $unit' : unit,
            subtitle: '$solved / ${all.length}'
                '${tally != null && tally.solved > 0 ? ', 정답률 ${pct(tally.accuracy)}' : ''}',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (kEndlessEnabled) ...[
                SectionAction('무한 풀기', onTap: () => SolveScreen.endless(context, courseId: s.id, unit: unit, title: unit)),
              ],
              SectionAction('변형', onTap: () {
                final vs = ps.where(app.hasVariant).map(app.makeVariant).toList();
                SolveScreen.open(context, title: '$unit · 변형', problems: vs, mode: 'variant');
              }),
              SectionAction('${ps.length}문제 풀기', onTap: () => SolveScreen.open(context, title: unit, problems: ps)),
            ]),
          ),
          for (final (i, p) in ps.indexed)
            _ProblemRow(
                problem: p, onTap: () => SolveScreen.open(context, title: unit, problems: ps.sublist(i) + ps.sublist(0, i))),
        ]),
      ));
    }
    if (out.isEmpty && _subject != null) out.add(const EmptyState(title: '조건에 맞는 문제가 없어요'));
    return out;
  }
}

/// 글자 하나로 된 고르기: 누르면 목록이 열린다.
class _Pick<T> extends StatelessWidget {
  const _Pick({required this.items, required this.selected, required this.onChanged});

  /// (값, 이름). 첫 칸은 "모두".
  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final at = items.indexWhere((e) => e.$1 == selected);
    return PopupMenuButton<int>(
      tooltip: '',
      initialValue: at,
      onSelected: (i) => onChanged(items[i].$1),
      itemBuilder: (_) => [for (final (i, e) in items.indexed) PopupMenuItem(value: i, child: Text(e.$2))],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(at < 0 ? items.first.$2 : items[at].$2,
              style: AppText.row.copyWith(fontWeight: FontWeight.w400, color: at > 0 ? AppColors.ink : AppColors.inkMuted)),
          const SizedBox(width: 2),
          const Icon(Icons.expand_more, size: 18, color: AppColors.inkMuted),
        ]),
      ),
    );
  }
}

/// 교재별 보기의 한 줄 — 제목 · 범위 · 진도. 누르면 그 교재 화면으로.
class _BookRow extends StatelessWidget {
  const _BookRow({required this.workbook});
  final Workbook workbook;

  @override
  Widget build(BuildContext context) {
    final w = workbook;
    final (done, total) = AppScope.of(context).workbookProgress(w);
    return BookProgressRow(
      key: Key('book-row-${w.id}'),
      title: BookGroup([w]).name,
      tag: EditionBox.of(BookGroup([w])),
      note: [
        if (w.series.isNotEmpty) w.series,
        if (w.scope.isNotEmpty) w.scope,
        if (w.stage.isNotEmpty) stageLabel(w.stage),
      ].join(' · '),
      done: done,
      total: total,
      onTap: () => openWorkbook(context, w),
    );
  }
}

class _ProblemRow extends StatelessWidget {
  const _ProblemRow({required this.problem, required this.onTap});
  final Problem problem;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = problem;
    final st = app.stateOf(p.id);
    final stem = MathText.plain(p.stem).replaceAll('\n', ' ').trim();
    final most = AppLayout.of(context).narrow ? 24 : 60;
    return LedgerRow(
      p.topic.isEmpty ? p.unit : p.topic,
      note: [
        '난이도 ${p.difficulty}',
        p.isChoice ? '객관식' : (p.isEssay ? '서술형' : '단답형'),
        if (p.passageId != null) '지문',
        if (app.hasVariant(p)) '변형 있음',
        stem.length > most ? '${stem.substring(0, most).trimRight()}…' : stem,
      ].join(' · '),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (st.bookmarked) const Icon(Icons.bookmark_outline, size: 18, color: AppColors.inkSoft, semanticLabel: '북마크'),
        if (st.attempts > 0) ...[
          const SizedBox(width: 8),
          SolvedMark(correct: app.lastResult(p.id), size: 22),
        ],
      ]),
      onTap: onTap,
    );
  }
}

/// Standalone page for one subject (from dashboard cards).
class SubjectScreen extends StatelessWidget {
  const SubjectScreen({super.key, required this.subjectId});
  final String subjectId;

  @override
  Widget build(BuildContext context) => CourseBrowser(initialSubject: subjectId, standalone: true);
}


/// 내 교재: 학생이 담은 교재만. 새 교재는 "교재 담기"(커리큘럼별 카탈로그)에서.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  static void openQuickVariant(BuildContext context, {String? subjectId}) =>
      CourseBrowser.openQuickVariant(context, subjectId: subjectId);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final books = app.myBooks;
    // 과목 책은 과목마다 한 권이라 한자리에 과목 순서로, 나머지 교재는 예전처럼 과목별로
    final subjectBooks = orderBooks([for (final g in books) if (g.isBook) g], app.bank, app.learner.grades);
    final locked = app.myLockedBooks;
    final byCourse = <String, List<Workbook>>{};
    for (final g in books) {
      if (!g.isBook) byCourse.putIfAbsent(g.course, () => []).add(g.first);
    }
    final solved = books.fold<int>(0, (n, w) => n + app.bookProgress(w).$1);
    final total = books.fold<int>(0, (n, w) => n + app.bookProgress(w).$2);

    final add = FilledButton(
      key: const Key('lib-add'),
      onPressed: () => WorkbookStoreScreen.open(context),
      child: const Text('교재 담기'),
    );
    return LayoutBuilder(
      builder: (context, box) => ListView(
        padding: bookPagePadding(context, box.maxWidth),
        children: [
          PageTitle(
            '내 교재',
            note: books.isEmpty
                ? (locked.isEmpty ? '담은 교재가 없어요' : '담아 둔 교재 ${locked.length}권이 잠겨 있어요')
                : '${books.length}권, $total문항 가운데 $solved문항 풀이',
            trailing: books.isEmpty
                ? add
                : Wrap(spacing: 8, runSpacing: 8, children: [
                    if (box.maxWidth < 560) add,
                    TextButton(
                        onPressed: () => showExamSetup(context),
                        style: TextButton.styleFrom(minimumSize: const Size(44, 52)),
                        child: const Text('시험처럼 풀기')),
                    if (box.maxWidth >= 560) add,
                  ]),
          ),
          const SizedBox(height: 28),
          if (subjectBooks.isNotEmpty) ...[
            SectionHeader('과목 교재', subtitle: '${subjectBooks.length}권'),
            for (final g in subjectBooks) BookCard(group: g),
            const SizedBox(height: 32),
          ],
          for (final e in byCourse.entries) ...[
            _CourseHeader(courseId: e.key),
            // 같은 시리즈(FLOW TYPE…)는 한 줄로 묶고, 누르면 회차를 고른다
            for (final g in groupBySeries(e.value)) g.length == 1 ? WorkbookCard(workbook: g.first) : _SeriesRow(books: g),
            const SizedBox(height: 32),
          ],
          LockedBookList(books: locked),
        ],
      ),
    );
  }
}

/// 시리즈 한 줄 — "FLOW TYPE, 11회차". 누르면 회차 고르기로.
class _SeriesRow extends StatelessWidget {
  const _SeriesRow({required this.books});
  final List<Workbook> books;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final series = books.first.series.trim();
    var done = 0, total = 0, finished = 0;
    for (final w in books) {
      final (d, t) = app.workbookProgress(w);
      done += d;
      total += t;
      if (t > 0 && d == t) finished++;
    }
    return BookProgressRow(
      key: Key('seriescard-$series'),
      title: series,
      note: finished == 0 ? '${books.length}회차' : '${books.length}회차 가운데 $finished회차 끝',
      done: done,
      total: total,
      onTap: () => SeriesScreen.open(context, series),
    );
  }
}

class _CourseHeader extends StatelessWidget {
  const _CourseHeader({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = app.bank.subject(courseId);
    final t = app.subjectTally(courseId);
    return SectionHeader(
      c?.name ?? courseId,
      subtitle: t.solved > 0 ? '정답률 ${pct(t.accuracy)}' : null,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (kEndlessEnabled) ...[
          SectionAction('무한 풀기', onTap: () => SolveScreen.endless(context, courseId: courseId, title: c?.name)),
        ],
        SectionAction('더 담기', onTap: () => WorkbookStoreScreen.open(context, course: courseId)),
      ]),
    );
  }
}
