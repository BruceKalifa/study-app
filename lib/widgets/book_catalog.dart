import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../core/subject_field.dart';
import '../screens/course_screen.dart';
import 'book_rows.dart';

/// 교재 찾기의 과목 책 목록: 학교 코스 바로가기, 검색, 분야 고르기, 분야별 책 목록.
/// 과목이 수십 개여도 한 과목이 한 줄이고, 같은 과목이면 이 학생에게 맞는 판이 먼저 온다.
class BookCatalog extends StatefulWidget {
  const BookCatalog({
    super.key,
    required this.books,
    required this.grades,
    required this.isSelected,
    required this.onToggle,
    this.initialCourse,
    this.browsing = true,
  });

  /// 보일 과목 책들 (순서는 여기서 정한다).
  final List<BookGroup> books;
  final List<String> grades;
  final bool Function(String workbookId) isSelected;
  final ValueChanged<BookGroup> onToggle;

  /// 이 과목의 분야를 처음에 골라 둔다.
  final String? initialCourse;

  /// 책을 열어 볼 수 있는 화면인지 (가입할 때는 고르기만 한다).
  final bool browsing;

  @override
  State<BookCatalog> createState() => _BookCatalogState();
}

class _BookCatalogState extends State<BookCatalog> {
  final _search = TextEditingController();
  String? _field;
  bool _init = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _plain(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();

  /// 책 이름, 과목 이름, 분야, 학교, 개념 장 제목에서 찾는다.
  bool _match(AppState app, BookGroup g, String field, String query) {
    final hay = [
      g.title,
      app.bank.subject(g.course)?.name ?? '',
      field,
      ...g.schools,
      for (final w in g.workbooks)
        for (final c in app.bank.conceptsOf(w)) c.title,
    ].map(_plain);
    return hay.any((h) => h.contains(query));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    String fieldOfBook(BookGroup g) {
      final s = app.bank.subject(g.course);
      return s == null ? kOtherField : fieldOf(s);
    }

    final all = orderBooks(widget.books, app.bank, widget.grades);
    final fields = <String>{for (final g in all) fieldOfBook(g)}.toList()..sort(compareFields);
    if (!_init) {
      _init = true;
      final want = widget.initialCourse == null ? null : app.bank.subject(widget.initialCourse!);
      if (want != null && all.any((g) => g.course == want.id)) _field = fieldOf(want);
    }
    if (!fields.contains(_field)) _field = null;
    final query = _plain(_search.text);
    // 검색은 고른 분야와 상관없이 전체에서
    final shown = [
      for (final g in all)
        if (query.isEmpty ? (_field == null || fieldOfBook(g) == _field) : _match(app, g, fieldOfBook(g), query)) g
    ];
    final by = <String, List<BookGroup>>{};
    for (final g in shown) {
      (by[fieldOfBook(g)] ??= <BookGroup>[]).add(g);
    }

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      final search = TextField(
        key: const Key('book-search'),
        controller: _search,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded),
          hintText: '과목이나 배우는 내용으로 찾기',
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '지우기', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_search.clear)),
        ),
        onChanged: (_) => setState(() {}),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.browsing) const CourseShortcuts(padding: EdgeInsets.only(bottom: 24)),
        search,
        if (fields.length > 1 && query.isEmpty) ...[
          const SizedBox(height: 8),
          Wrap(children: [
            for (final f in <String?>[null, ...fields])
              TextButton(
                key: Key('field-${f ?? '전체'}'),
                style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    foregroundColor: _field == f ? AppColors.ink : AppColors.inkMuted),
                onPressed: () => setState(() => _field = f),
                child: Text(f ?? '전체',
                    style: TextStyle(
                        fontWeight: _field == f ? FontWeight.w800 : FontWeight.w600,
                        decoration: _field == f ? TextDecoration.underline : null,
                        decorationThickness: 2)),
              ),
          ]),
        ],
        const SizedBox(height: 20),
        if (shown.isEmpty)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Text('찾는 교재가 없어요. 다른 말로 찾아보세요', textAlign: TextAlign.center, style: kBookNote)),
        for (final e in by.entries) ...[
          QuietHead(e.key, note: '${{for (final g in e.value) g.course}.length}과목'),
          _rows(e.value, wide: wide),
          const SizedBox(height: 36),
        ],
      ]);
    });
  }

  /// 넓은 화면은 두 줄로 나누되, 위에서 아래로 읽는 순서와 같은 과목끼리 붙은 것을 지킨다.
  Widget _rows(List<BookGroup> books, {required bool wide}) {
    final subjects = <List<BookGroup>>[];
    for (final g in books) {
      if (subjects.isNotEmpty && subjects.last.first.course == g.course) {
        subjects.last.add(g);
      } else {
        subjects.add([g]);
      }
    }
    Widget column(Iterable<List<BookGroup>> part) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final same in part)
            for (final (i, g) in same.indexed)
              BookRow(
                group: g,
                quiet: i > 0,
                canOpen: widget.browsing,
                selected: g.workbooks.any((w) => widget.isSelected(w.id)),
                onToggle: () => widget.onToggle(g),
              ),
        ]);
    if (!wide || subjects.length < 2) return column(subjects);
    // 줄 수가 비슷해지는 곳에서 나눈다
    var cut = 0, n = 0;
    while (cut < subjects.length - 1 && n < books.length / 2) {
      n += subjects[cut++].length;
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: column(subjects.take(cut))),
      const SizedBox(width: 48),
      Expanded(child: column(subjects.skip(cut))),
    ]);
  }
}

/// 다음에 담을 만한 교재 몇 권 (홈). 학교에 따라 달라진다.
class RecommendedBooks extends StatelessWidget {
  const RecommendedBooks({super.key});

  @override
  Widget build(BuildContext context) {
    final books = AppScope.of(context).recommendedBooks();
    if (books.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const QuietHead('추천 교재'),
        for (final g in books) BookRow(group: g),
      ]),
    );
  }
}

/// 이 과정의 학생에게 보일 과목 책 ([everyone] 이면 다른 과정 것까지).
List<BookGroup> catalogBooks(AppState app, List<String> grades, {bool everyone = false}) => [
      for (final g in groupBooks(app.catalog))
        if (g.isBook && (everyone || gradesOverlap(app.bank.subject(g.course)?.grades ?? const [], grades))) g
    ];
