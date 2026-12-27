import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart' show LockedBook;
import '../widgets/billing_parts.dart' show LockedBookList;
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/book_catalog.dart';
import '../widgets/book_rows.dart' show QuietHead, toggleBook;
import '../widgets/common.dart';
import '../widgets/workbook_card.dart' show stageColor, workbookLevelColor;
import 'dashboard_screen.dart' show courseIcon;
import 'course_screen.dart' show CourseShortcuts;
import 'open_book.dart';
import 'series_screen.dart';

/// 교재 고르기: 과목 → 커리큘럼 단계(개념 → 유형 → 기출 → 연습문제 → 모의고사) → 내 교재에 담기.
class WorkbookStoreScreen extends StatelessWidget {
  const WorkbookStoreScreen({super.key, this.initialCourse});
  final String? initialCourse;

  static Future<void> open(BuildContext context, {String? course}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => WorkbookStoreScreen(initialCourse: course)));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final n = app.myBooks.length;
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 32.0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('교재 고르기'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Pill(n == 0 ? '내 교재 비어 있음' : '내 교재 $n권', icon: Icons.collections_bookmark_rounded, color: AppColors.ink),
            ),
          ),
        ],
      ),
      body: WorkbookCatalog(
        grades: app.learner.grades,
        initialCourse: initialCourse,
        isSelected: app.hasWorkbook,
        onToggle: (w) {
          final had = app.hasWorkbook(w.id);
          if (had) {
            app.removeWorkbook(w.id);
          } else {
            app.addWorkbook(w.id);
          }
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(had ? '「${w.title}」을(를) 내 교재에서 뺐어요' : '「${w.title}」을(를) 내 교재에 담았어요'),
            ));
        },
        onToggleGroup: (books, add) {
          if (books.first.book.isNotEmpty) return toggleBook(context, BookGroup(books));
          for (final w in books) {
            if (add) {
              app.addWorkbook(w.id);
            } else {
              app.removeWorkbook(w.id);
            }
          }
          final name = books.first.series.trim();
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(add ? '「$name」 ${books.length}회차를 내 교재에 담았어요' : '「$name」을(를) 내 교재에서 뺐어요'),
            ));
        },
        onOpen: (w) => openWorkbook(context, w),
        padding: EdgeInsets.fromLTRB(side, 12, side, 40),
      ),
    );
  }
}

/// The catalog itself — also used inside onboarding.
class WorkbookCatalog extends StatefulWidget {
  const WorkbookCatalog({
    super.key,
    required this.grades,
    required this.isSelected,
    required this.onToggle,
    this.onOpen,
    this.onToggleGroup,
    this.initialCourse,
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
  });

  final List<String> grades;
  final bool Function(String workbookId) isSelected;
  final ValueChanged<Workbook> onToggle;
  final ValueChanged<Workbook>? onOpen;

  /// 시리즈(FLOW TYPE 처럼 회차가 나뉜 교재) 한 권을 담거나 뺄 때. 없으면 회차마다 [onToggle] 을 부른다.
  final void Function(List<Workbook> books, bool add)? onToggleGroup;
  final String? initialCourse;
  final EdgeInsets padding;

  /// Inside another scroll view (onboarding).
  final bool shrinkWrap;

  @override
  State<WorkbookCatalog> createState() => _WorkbookCatalogState();
}

class _WorkbookCatalogState extends State<WorkbookCatalog> {
  String? _course;
  String? _scope;
  bool _allGrades = false;

  /// 시리즈와 과목 책은 한 권으로 담는다: 시리즈는 다 담겨 있을 때만 빼고, 아니면 빠진 회차까지 모두 담는다.
  void _toggleGroup(List<Workbook> books) {
    bool on(Workbook b) => widget.isSelected(b.id);
    final add = !(books.first.book.isNotEmpty ? books.any(on) : books.every(on));
    final cb = widget.onToggleGroup;
    if (cb != null) {
      cb(books, add);
      return;
    }
    for (final b in books) {
      if (widget.isSelected(b.id) != add) widget.onToggle(b);
    }
  }

  /// 이용권이 없어 잠긴 교재 (이름만 보인다).
  static List<LockedBook> _locked(AppState app) => [
        for (final b in app.billing.lockedBooks)
          if (b.workbook != null && b.workbook!.book.isEmpty) b // 과목 책은 위의 목록에 자물쇠로 보인다
      ];

  List<Subject> _courses(AppState app) {
    final withBooks = {
      for (final b in _locked(app)) b.subjectId,
      for (final w in app.bank.workbooks)
        if (w.book.isEmpty) ...app.bank.coursesOf(w)
    };
    return [
      for (final s in app.bank.subjects)
        if (withBooks.contains(s.id) && (_allGrades || gradesOverlap(s.grades, widget.grades))) s
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final courses = _courses(app);
    if (_course == null || !courses.any((c) => c.id == _course)) {
      final want = widget.initialCourse;
      _course = courses.any((c) => c.id == want) ? want : (courses.isEmpty ? null : courses.first.id);
      _scope = null;
    }
    final course = _course == null ? null : app.bank.subject(_course!);
    // 과목 책(1권·2권)은 위의 목록에 한 줄씩, 나머지 교재는 아래에 예전처럼 과목별로
    final subjectBooks = catalogBooks(app, widget.grades, everyone: _allGrades);
    final books = course == null
        ? <Workbook>[]
        : [
            for (final g in orderBooks([
              for (final w in app.workbooksForCourse(course.id))
                if (w.book.isEmpty) BookGroup([w])
            ], app.bank, widget.grades))
              g.first
          ];
    final locked = [for (final b in _locked(app)) if (b.subjectId == course?.id) b];
    final scopes = <String>{for (final w in books) if (w.scope.isNotEmpty) w.scope}.toList();
    final shown = [for (final w in books) if (_scope == null || w.scope == _scope) w];
    final stages = <String>{for (final w in shown) w.stage}.toList()
      ..sort((a, b) => kWorkbookStages.indexOf(a).compareTo(kWorkbookStages.indexOf(b)));
    final bookGroups = groupBySeries(books);
    final mine = bookGroups.where((g) => g.any((w) => widget.isSelected(w.id))).length;

    final children = <Widget>[
      if (subjectBooks.isNotEmpty) ...[
        BookCatalog(
          books: subjectBooks,
          grades: widget.grades,
          initialCourse: widget.initialCourse,
          browsing: widget.onOpen != null,
          isSelected: widget.isSelected,
          onToggle: (g) => _toggleGroup(g.workbooks),
        ),
        if (course != null) const Padding(padding: EdgeInsets.only(bottom: 14), child: QuietHead('다른 교재')),
      ] else if (widget.onOpen != null)
        const CourseShortcuts(padding: EdgeInsets.only(bottom: 24)),
      // course chips
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final c in courses)
          ChoiceChip(
            key: Key('store-course-${c.id}'),
            avatar: Icon(courseIcon(c), size: 17, color: _course == c.id ? Colors.white : Color(c.color)),
            label: Text(c.name),
            selected: _course == c.id,
            selectedColor: Color(c.color),
            labelStyle: TextStyle(color: _course == c.id ? Colors.white : AppColors.ink, fontWeight: FontWeight.w700),
            onSelected: (_) => setState(() {
              _course = c.id;
              _scope = null;
            }),
          ),
        TextButton(
          onPressed: () => setState(() => _allGrades = !_allGrades),
          child: Text(_allGrades ? '${widget.grades.join(' · ')} 과목만 보기' : '다른 과정 과목도 보기'),
        ),
      ]),
      const SizedBox(height: 22),
      if (course == null && subjectBooks.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 30),
          child: EmptyState(icon: Icons.menu_book_rounded, title: '아직 교재가 없어요', message: '새 교재가 올라오면 여기에서 고를 수 있어요.'),
        )
      else if (course != null) ...[
        // curriculum path
        if (books.isNotEmpty || locked.isEmpty) ...[
        _CurriculumPath(
          color: Color(course.color),
          counts: {for (final s in kWorkbookStages) s: shown.where((w) => w.stage == s).length},
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Text('${course.name} · 교재 ${bookGroups.length}권${mine > 0 ? ' · 내 교재 $mine권' : ''}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
          ),
          if (scopes.length > 1)
            Wrap(spacing: 6, children: [
              ChoiceChip(label: const Text('전체 범위'), selected: _scope == null, onSelected: (_) => setState(() => _scope = null)),
              for (final s in scopes)
                ChoiceChip(
                  key: Key('store-scope-$s'),
                  label: Text(s),
                  selected: _scope == s,
                  onSelected: (_) => setState(() => _scope = s),
                ),
            ]),
        ]),
        const SizedBox(height: 8),
        ],
        for (final stage in stages) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 10),
            child: Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: stageColor(stage), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(stageLabel(stage), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
              const SizedBox(width: 8),
              Text(_stageHint(stage), style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ]),
          ),
          LayoutBuilder(builder: (context, box) {
            final cols = box.maxWidth >= 1100 ? 3 : (box.maxWidth >= 640 ? 2 : 1);
            final w = (box.maxWidth - (cols - 1) * 14) / cols;
            return Wrap(spacing: 14, runSpacing: 14, children: [
              for (final g in groupBySeries(shown.where((x) => x.stage == stage)))
                SizedBox(
                  width: w,
                  child: g.length == 1
                      ? _BookTile(
                          book: g.first,
                          color: Color(course.color),
                          selected: widget.isSelected(g.first.id),
                          onToggle: () => widget.onToggle(g.first),
                          onOpen: widget.onOpen == null ? null : () => widget.onOpen!(g.first),
                        )
                      : _SeriesTile(
                          books: g,
                          color: Color(course.color),
                          isSelected: widget.isSelected,
                          onToggle: () => _toggleGroup(g),
                          onOpen: widget.onOpen == null
                              ? null
                              : () => SeriesScreen.open(context, g.first.series.trim(), onlyMine: false),
                        ),
                ),
            ]);
          }),
        ],
        if (locked.isNotEmpty) ...[SizedBox(height: books.isEmpty ? 4 : 32), LockedBookList(books: locked)],
      ],
    ];

    if (widget.shrinkWrap) {
      return Padding(
        padding: widget.padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
    }
    return ListView(padding: widget.padding, children: children);
  }

  static String _stageHint(String stage) => switch (stage) {
        '개념' => '기본 개념을 문제로 익혀요',
        '유형' => '자주 나오는 유형을 정리해요',
        '기출' => '학교 시험·기출 문제',
        'N제' => '배운 내용을 여러 문제로 익혀요',
        '모의고사' => '시간을 재고 한 회씩',
        _ => '',
      };
}

/// 책등처럼 좁은 칸에 쓰는 단계 이름: 네 글자는 두 글자씩 두 줄로.
String _spineLabel(String stage) {
  final l = stageLabel(stage);
  return l.length == 4 ? '${l.substring(0, 2)}\n${l.substring(2)}' : l;
}

/// 개념 → 유형 → 기출 → 연습문제 → 모의고사
class _CurriculumPath extends StatelessWidget {
  const _CurriculumPath({required this.color, required this.counts});
  final Color color;
  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          const Text('커리큘럼', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
          const SizedBox(width: 16),
          for (var i = 0; i < kWorkbookStages.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.arrow_forward_rounded, size: 18, color: AppColors.inkMuted),
              ),
            Opacity(
              opacity: (counts[kWorkbookStages[i]] ?? 0) > 0 ? 1 : 0.4,
              child: Pill(
                '${stageLabel(kWorkbookStages[i])} ${counts[kWorkbookStages[i]] ?? 0}',
                color: stageColor(kWorkbookStages[i]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({required this.book, required this.color, required this.selected, required this.onToggle, this.onOpen});
  final Workbook book;
  final Color color;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (done, total) = app.workbookProgress(book);
    final meta = [
      if (book.scope.isNotEmpty) book.scope,
      '${book.problemIds.length}문항',
      book.level,
      if (book.publisher.isNotEmpty) book.publisher,
    ].join(' · ');
    return Material(
      color: selected ? color.withValues(alpha: 0.06) : AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('store-book-${book.id}'),
        borderRadius: BorderRadius.circular(18),
        onTap: onOpen ?? onToggle,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? color : AppColors.line, width: selected ? 2 : 1),
          ),
          child: Row(children: [
            // book spine
            Container(
              width: 44,
              height: 60,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(4), right: Radius.circular(10)),
              ),
              alignment: Alignment.center,
              child: Text(_spineLabel(book.stage),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5, height: 1.1)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.25)),
                const SizedBox(height: 3),
                Text(meta, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: workbookLevelColor(book.level))),
                if (book.desc.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(book.desc,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ],
                if (done > 0) ...[
                  const SizedBox(height: 6),
                  Text('$done/$total 풀었어요', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            selected
                ? FilledButton.icon(
                    key: Key('store-add-${book.id}'),
                    onPressed: onToggle,
                    style: FilledButton.styleFrom(backgroundColor: color, minimumSize: const Size(0, 44)),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('담김'),
                  )
                : OutlinedButton.icon(
                    key: Key('store-add-${book.id}'),
                    onPressed: onToggle,
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('담기'),
                  ),
          ]),
        ),
      ),
    );
  }
}

/// 시리즈 한 권 — "FLOW TYPE · 6회차". 한 번 담으면 회차가 전부 내 교재에 들어가고,
/// 누르면 회차 목록이 열린다.
class _SeriesTile extends StatelessWidget {
  const _SeriesTile({required this.books, required this.color, required this.isSelected, required this.onToggle, this.onOpen});
  final List<Workbook> books;
  final Color color;
  final bool Function(String workbookId) isSelected;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final first = books.first;
    final series = first.series.trim();
    final picked = books.where((b) => isSelected(b.id)).length;
    final all = picked == books.length;
    var done = 0, total = 0;
    for (final b in books) {
      final (d, t) = app.workbookProgress(b);
      done += d;
      total += t;
    }
    final problems = books.fold<int>(0, (n, b) => n + b.problemIds.length);
    final meta = [
      '${books.length}회차',
      '$problems문항',
      first.level,
      if (first.publisher.isNotEmpty) first.publisher,
    ].join(' · ');
    return Material(
      color: picked > 0 ? color.withValues(alpha: 0.06) : AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('store-book-series-$series'),
        borderRadius: BorderRadius.circular(18),
        onTap: onOpen ?? onToggle,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: picked > 0 ? color : AppColors.line, width: picked > 0 ? 2 : 1),
          ),
          child: Row(children: [
            Container(
              width: 44,
              height: 60,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(4), right: Radius.circular(10)),
              ),
              alignment: Alignment.center,
              child: Text(_spineLabel(first.stage),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5, height: 1.1)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(series,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.25)),
                const SizedBox(height: 3),
                Text(meta, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: workbookLevelColor(first.level))),
                if (done > 0) ...[
                  const SizedBox(height: 6),
                  Text('$done/$total 풀었어요', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            all
                ? FilledButton.icon(
                    key: Key('store-add-series-$series'),
                    onPressed: onToggle,
                    style: FilledButton.styleFrom(backgroundColor: color, minimumSize: const Size(0, 44)),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('담김'),
                  )
                : OutlinedButton.icon(
                    key: Key('store-add-series-$series'),
                    onPressed: onToggle,
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(picked == 0 ? '담기' : '모두 담기'),
                  ),
          ]),
        ),
      ),
    );
  }
}
