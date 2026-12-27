import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/subject_book.dart';
import '../core/subject_field.dart';
import '../widgets/book_rows.dart';
import '../widgets/common.dart';
import 'open_book.dart';

/// 학교별 코스 ("한양대 코스"): 그 학교 판 교재를 과목 순서대로 이어 보여 준다.
/// 교재에 붙은 학교 표시에서 저절로 만들어진다.
class CourseScreen extends StatelessWidget {
  const CourseScreen({super.key, required this.school});
  final String school;

  static Future<void> open(BuildContext context, String school) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CourseScreen(school: school)));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.courses;
    final course = all.where((c) => c.school == school).firstOrNull;
    if (course == null) return Scaffold(appBar: AppBar(), body: const EmptyState(title: '이 학교 교재가 아직 없어요'));
    final others = [for (final c in all) if (c.school != school) c];
    final open = [for (final g in course.books) if (!app.isLockedBook(g)) g];
    final left = [for (final g in open) if (!app.hasBook(g)) g];
    var done = 0, total = 0;
    BookGroup? next; // 담은 책 가운데 아직 덜 푼 첫 책
    for (final g in course.books) {
      final (d, t) = app.bookProgress(g);
      done += d;
      total += t;
      if (next == null && d < t && !app.isLockedBook(g) && app.hasBook(g)) next = g;
    }

    final rows = <Widget>[];
    String? field;
    for (final (i, g) in course.books.indexed) {
      final s = app.bank.subject(g.course);
      final f = s == null ? kOtherField : fieldOf(s);
      if (f != field) {
        if (field != null) rows.add(const SizedBox(height: 32));
        field = f;
        rows.add(QuietHead(f));
      }
      rows.add(BookRow(group: g, index: i + 1, current: identical(g, next)));
    }

    final l = AppLayout.of(context);
    final count = '교재 ${course.books.length}권, $total문항 가운데 $done문항 풀이';
    final (d, t) = next == null ? (done, total) : app.bookProgress(next);
    final cont = next == null
        ? null
        : FilledButton(
            key: const Key('course-continue'),
            onPressed: () => continueBook(context, next!),
            child: const Text('이어서 풀기'),
          );
    final summary = <Widget>[
      if (!l.short) ...[PageTitle(course.title, note: count), const SizedBox(height: 24)],
      FocusPanel(
        padding: l.short ? const EdgeInsets.all(20) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (next != null) ...[TaggedName(Text(next.name, style: AppText.row), tag: EditionBox.of(next)), const SizedBox(height: 4)],
          MarkedProgress(done: d, total: t),
          const SizedBox(height: 20),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (cont != null) cont,
            if (left.isNotEmpty) _addAll(context, app, left, main: next == null),
          ]),
          if (left.isEmpty && open.isNotEmpty)
            const Padding(padding: EdgeInsets.only(top: 8), child: Text('모두 내 교재에 담았어요', style: kBookNote)),
        ]),
      ),
    ];
    final more = others.isEmpty
        ? const <Widget>[]
        : [const SizedBox(height: 32), OtherCourses(courses: others, replace: true)];

    // 그 학교 코스는 그 학교의 색으로
    return Theme(
        data: AppTheme.light(SchoolLook.forApp(app, grades: [school])),
        child: Scaffold(
      appBar: AppBar(
        toolbarHeight: l.short ? 48 : null,
        title: l.short ? Text(course.title) : null,
        actions: [if (l.short) Padding(padding: EdgeInsets.only(right: l.gutter), child: Text(count, style: AppText.note))],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, box) {
          final side = l.gutter;
          // 태블릿과 가로로 든 폰: 왼쪽에 진도와 버튼, 오른쪽에 교재 차례
          if (box.maxWidth < 900 && !l.short) {
            return ListView(
              padding: EdgeInsets.fromLTRB(side, 4, side, 48),
              children: [
                ...summary,
                const SizedBox(height: 28),
                ...rows,
                ...more,
              ],
            );
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: l.short ? 320 : 440,
              child: ListView(padding: EdgeInsets.fromLTRB(side, 4, 0, 32), children: [...summary, ...more]),
            ),
            Expanded(
              child: ListView(
                  padding: EdgeInsets.fromLTRB(l.short ? 40 : 72, 4, bookPagePadding(context, box.maxWidth).right, 48), children: rows),
            ),
          ]);
        }),
      ),
    ));
  }

  Widget _addAll(BuildContext context, AppState app, List<BookGroup> left, {required bool main}) {
    void add() {
      for (final g in left) {
        app.addBook(g);
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('교재 ${left.length}권을 내 교재에 담았어요')));
    }

    const key = Key('course-add-all');
    final text = Text(left.length == 1 ? '남은 1권 담기' : '${left.length}권 모두 담기');
    return main ? FilledButton(key: key, onPressed: add, child: text) : TextButton(
            key: key, style: TextButton.styleFrom(minimumSize: const Size(44, 52)), onPressed: add, child: text);
  }
}

/// 홈과 교재 찾기에 놓는 "한양대 코스 바로가기". 교재가 있는 학교가 없으면 아무것도 보이지 않는다.
class CourseShortcuts extends StatelessWidget {
  const CourseShortcuts({super.key, this.showOthers = true, this.heading, this.padding = EdgeInsets.zero});

  /// 내 학교 코스가 있을 때도 다른 학교 코스를 함께 보일지. 내 학교 코스가 없으면 늘 보인다.
  final bool showOthers;

  /// 구획 이름. 이미 구획 안에 있으면 비운다.
  final String? heading;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.courses;
    if (all.isEmpty) return const SizedBox.shrink();
    final mine = [for (final c in all) if (c.mine) c];
    final others = [for (final c in all) if (!c.mine) c];
    final children = <Widget>[
      for (final c in mine)
        LedgerRow(c.title, key: Key('course-${c.school}'), value: '${c.books.length}권', onTap: () => CourseScreen.open(context, c.school)),
      if (others.isNotEmpty && (showOthers || mine.isEmpty))
        OtherCourses(courses: others, label: mine.isEmpty ? '학교별 코스' : '다른 학교'),
    ];
    return Padding(
      padding: padding,
      child: heading == null
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)
          : Section(heading!, children: children),
    );
  }
}

/// 다른 학교 코스로 가는 조용한 한 줄.
class OtherCourses extends StatelessWidget {
  const OtherCourses({super.key, required this.courses, this.label = '다른 학교', this.replace = false});
  final List<SchoolCourse> courses;
  final String label;

  /// 지금 코스 화면을 바꿔 연다 (뒤로 가기가 쌓이지 않게).
  final bool replace;

  @override
  Widget build(BuildContext context) => Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        Padding(padding: const EdgeInsets.only(right: 8), child: Text(label, style: kBookNote)),
        for (final c in courses)
          TextButton(
            key: Key('course-${c.school}'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: () => replace
                ? Navigator.of(context)
                    .pushReplacement(MaterialPageRoute<void>(builder: (_) => CourseScreen(school: c.school)))
                : CourseScreen.open(context, c.school),
            child: Text(c.school),
          ),
      ]);
}
