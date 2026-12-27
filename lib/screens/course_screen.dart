import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/subject_book.dart';
import '../core/subject_field.dart';
import '../widgets/book_rows.dart';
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
    if (course == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('아직 이 학교 교재가 없어요')));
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
      rows.add(BookRow(group: g, index: i + 1));
    }

    final summary = <Widget>[
      Text(course.title, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1.2, height: 1.2)),
      const SizedBox(height: 8),
      Text('$school판 교재 ${course.books.length}권을 과목 순서대로 모았어요',
          style: const TextStyle(fontSize: 15, height: 1.6, color: AppColors.inkSoft)),
      const SizedBox(height: 28),
      MarkedProgress(done: done, total: total),
      const SizedBox(height: 24),
      if (next != null) ...[
        FilledButton(
          key: const Key('course-continue'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.accent, minimumSize: const Size.fromHeight(54)),
          onPressed: () => continueBook(context, next!),
          child: const Text('이어서 풀기'),
        ),
        const SizedBox(height: 8),
        Text(next.title, style: kBookNote),
        const SizedBox(height: 16),
      ],
      if (left.isNotEmpty)
        _addAll(context, app, left, main: next == null)
      else if (open.isNotEmpty)
        const Text('모든 교재를 내 교재에 담았어요', style: kBookNote),
    ];
    final more = others.isEmpty
        ? const <Widget>[]
        : [const SizedBox(height: 40), OtherCourses(courses: others, replace: true)];

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 900) {
            final side = box.maxWidth < 600 ? 20.0 : 40.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(side, 4, side, 48),
              children: [...summary, const SizedBox(height: 32), ...rows, ...more],
            );
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 392, child: ListView(padding: const EdgeInsets.fromLTRB(40, 4, 32, 40), children: [...summary, ...more])),
            Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(40, 4, 56, 56), children: rows)),
          ]);
        }),
      ),
    );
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

    final text = Text(left.length == 1 ? '남은 1권 담기' : '${left.length}권 모두 담기');
    return main
        ? FilledButton(
            key: const Key('course-add-all'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.accent, minimumSize: const Size.fromHeight(54)),
            onPressed: add,
            child: text)
        : OutlinedButton(
            key: const Key('course-add-all'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: add,
            child: text);
  }
}

/// 홈과 교재 찾기에 놓는 "한양대 코스 바로가기". 교재가 있는 학교가 없으면 아무것도 보이지 않는다.
class CourseShortcuts extends StatelessWidget {
  const CourseShortcuts({super.key, this.showOthers = true, this.padding = EdgeInsets.zero});

  /// 내 학교 코스가 있을 때도 다른 학교 코스를 함께 보일지. 내 학교 코스가 없으면 늘 보인다.
  final bool showOthers;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.courses;
    if (all.isEmpty) return const SizedBox.shrink();
    final mine = [for (final c in all) if (c.mine) c];
    final others = [for (final c in all) if (!c.mine) c];
    return Padding(
      padding: padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, c) in mine.indexed) _MyCourse(course: c, first: i == 0),
        if (others.isNotEmpty && (showOthers || mine.isEmpty)) ...[
          if (mine.isNotEmpty) const SizedBox(height: 10),
          OtherCourses(courses: others, label: mine.isEmpty ? '학교별 코스' : '다른 학교 코스'),
        ],
      ]),
    );
  }
}

class _MyCourse extends StatelessWidget {
  const _MyCourse({required this.course, required this.first});
  final SchoolCourse course;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    var done = 0;
    for (final g in course.books) {
      done += app.bookProgress(g).$1;
    }
    final names = <String>{for (final g in course.books) app.bank.subject(g.course)?.name ?? g.title}.toList();
    const line = BorderSide(color: AppColors.lineStrong);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: Key('course-${course.school}'),
        onTap: () => CourseScreen.open(context, course.school),
        child: Container(
          decoration: BoxDecoration(border: Border(top: first ? line : BorderSide.none, bottom: line)),
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${course.title} 바로가기', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                const SizedBox(height: 4),
                Text(
                    [
                      names.length > 1 ? '${names.first}부터 ${names.last}까지 ${course.books.length}권' : '${names.first} ${course.books.length}권',
                      if (done > 0) '$done문항 풀이',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: kBookNote),
              ]),
            ),
            const SizedBox(width: 12),
            const Icon(Icons.arrow_forward_rounded, size: 22),
          ]),
        ),
      ),
    );
  }
}

/// 다른 학교 코스로 가는 조용한 한 줄.
class OtherCourses extends StatelessWidget {
  const OtherCourses({super.key, required this.courses, this.label = '다른 학교 코스', this.replace = false});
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
