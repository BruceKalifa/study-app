import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart' show LockedBook;
import '../widgets/billing_parts.dart' show LockedBookList;
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/book_catalog.dart';
import '../widgets/book_rows.dart' show ShelfButton, bookPagePadding, toggleBook;
import '../widgets/common.dart';
import 'book_wait.dart' show BooksArriving;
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
    final short = AppLayout.of(context).short;
    final mine = n == 0 ? '담은 교재 없음' : '내 교재 $n권';
    final pad = bookPagePadding(context, MediaQuery.sizeOf(context).width);
    return Scaffold(
      // 가로로 든 폰은 제목을 위 막대에 둔다
      appBar: AppBar(
        toolbarHeight: short ? 48 : null,
        title: short ? const Text('교재 고르기') : null,
        actions: [if (short) Padding(padding: EdgeInsets.only(right: pad.right), child: Text(mine, style: AppText.note))],
      ),
      body: SafeArea(
        top: false,
        child: WorkbookCatalog(
        head: short ? null : Padding(padding: const EdgeInsets.only(bottom: 20), child: PageTitle('교재 고르기', note: mine)),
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
        padding: pad.copyWith(top: 4),
        ),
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
    this.head,
    this.onOpen,
    this.onToggleGroup,
    this.initialCourse,
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
  });

  /// 목록 맨 위에 함께 밀리는 제목.
  final Widget? head;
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
  List<LockedBook> _locked(AppState app) => [
        for (final b in app.billing.lockedBooks)
          if (b.workbook case final w? when w.book.isEmpty && app.canSee(w, widget.grades)) b // 과목 책은 위의 목록에 자물쇠로 보인다
      ];

  List<Subject> _courses(AppState app) {
    final withBooks = {
      for (final b in _locked(app)) b.subjectId,
      for (final w in app.bank.workbooks)
        if (w.book.isEmpty && app.canSee(w, widget.grades)) ...app.bank.coursesOf(w)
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
                if (w.book.isEmpty && app.canSee(w, widget.grades)) BookGroup([w])
            ], app.bank, widget.grades))
              g.first
          ];
    final locked = [for (final b in _locked(app)) if (b.subjectId == course?.id) b];
    final scopes = <String>{for (final w in books) if (w.scope.isNotEmpty) w.scope}.toList();
    final shown = [for (final w in books) if (_scope == null || w.scope == _scope) w];
    final stages = <String>{for (final w in shown) w.stage}.toList()
      ..sort((a, b) => kWorkbookStages.indexOf(a).compareTo(kWorkbookStages.indexOf(b)));

    final other = SectionAction(_allGrades ? '${widget.grades.join(', ')} 과목만' : '다른 과정도 보기',
        onTap: () => setState(() => _allGrades = !_allGrades));
    void scope(String? s) => setState(() => _scope = s);

    final children = <Widget>[
      if (widget.head != null) widget.head!,
      const BooksArriving(),
      if (subjectBooks.isNotEmpty)
        BookCatalog(
          books: subjectBooks,
          grades: widget.grades,
          initialCourse: widget.initialCourse,
          browsing: widget.onOpen != null,
          isSelected: widget.isSelected,
          onToggle: (g) => _toggleGroup(g.workbooks),
        )
      else if (widget.onOpen != null)
        const CourseShortcuts(heading: '학교 코스', padding: EdgeInsets.only(bottom: 24)),
      if (course == null) ...[
        if (subjectBooks.isEmpty) EmptyState(title: app.bookSyncing ? '교재 목록을 불러오고 있어요' : '아직 교재가 없어요'),
        Align(alignment: Alignment.centerLeft, child: other),
      ] else ...[
        SectionHeader(subjectBooks.isEmpty ? '과목' : '다른 교재', trailing: other),
        TextTabs<String>(
          items: [for (final c in courses) (c.id, c.name)],
          selected: course.id,
          onChanged: (id) => setState(() {
            _course = id;
            _scope = null;
          }),
          keyOf: (id) => Key('store-course-$id'),
        ),
        if (scopes.length > 1)
          TextTabs<String?>(
            items: [(null, '전체 범위'), for (final s in scopes) (s, s)],
            selected: _scope,
            onChanged: scope,
            keyOf: (s) => s == null ? null : Key('store-scope-$s'),
          ),
        for (final stage in stages) ...[
          const SizedBox(height: 24),
          SectionHeader(stageLabel(stage), subtitle: '${groupBySeries(shown.where((x) => x.stage == stage)).length}권'),
          for (final g in groupBySeries(shown.where((x) => x.stage == stage)))
            g.length == 1
                ? _BookLine(
                    book: g.first,
                    selected: widget.isSelected(g.first.id),
                    onToggle: () => widget.onToggle(g.first),
                    onOpen: widget.onOpen == null ? null : () => widget.onOpen!(g.first),
                  )
                : _SeriesLine(
                    books: g,
                    isSelected: widget.isSelected,
                    onToggle: () => _toggleGroup(g),
                    onOpen: widget.onOpen == null
                        ? null
                        : () => SeriesScreen.open(context, g.first.series.trim(), onlyMine: false),
                  ),
        ],
        if (locked.isNotEmpty) ...[const SizedBox(height: 32), LockedBookList(books: locked)],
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
}

/// 교재 한 줄: 이름, 구성, 담기.
class _BookLine extends StatelessWidget {
  const _BookLine({required this.book, required this.selected, required this.onToggle, this.onOpen});
  final Workbook book;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final (done, _) = AppScope.of(context).workbookProgress(book);
    final meta = [
      if (book.scope.isNotEmpty) book.scope,
      '${book.problemIds.length}문항',
      if (book.level.isNotEmpty) book.level,
      if (book.publisher.isNotEmpty) book.publisher,
      if (done > 0) '$done문항 풀이',
    ].join(' · ');
    return LedgerRow(
      book.title,
      key: Key('store-book-${book.id}'),
      note: book.desc.isEmpty ? meta : '$meta\n${book.desc}',
      trailing: ShelfButton(key: Key('store-add-${book.id}'), on: selected, onPressed: onToggle),
      onTap: onOpen ?? onToggle,
    );
  }
}

/// 시리즈 한 줄 — "FLOW TYPE, 6회차". 한 번 담으면 회차가 전부 내 교재에 들어가고, 누르면 회차 목록이 열린다.
class _SeriesLine extends StatelessWidget {
  const _SeriesLine({required this.books, required this.isSelected, required this.onToggle, this.onOpen});
  final List<Workbook> books;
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
    final done = books.fold<int>(0, (n, b) => n + app.workbookProgress(b).$1);
    return LedgerRow(
      series,
      key: Key('store-book-series-$series'),
      note: [
        '${books.length}회차',
        '${books.fold<int>(0, (n, b) => n + b.problemIds.length)}문항',
        if (first.level.isNotEmpty) first.level,
        if (first.publisher.isNotEmpty) first.publisher,
        if (done > 0) '$done문항 풀이',
      ].join(' · '),
      trailing: ShelfButton(
          key: Key('store-add-series-$series'),
          on: all,
          onPressed: onToggle,
          label: all ? null : (picked == 0 ? '담기' : '모두 담기')),
      onTap: onOpen ?? onToggle,
    );
  }
}
