import 'package:flutter/material.dart';

import '../app/analysis.dart';
import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/home_line.dart';
import '../app/layout.dart';
import '../app/learner.dart' show TodoItem;
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/billing_parts.dart' show LockedBookList, LockedNotice, lockLine;
import '../widgets/book_catalog.dart' show RecommendedBooks;
import '../widgets/book_rows.dart';
import '../widgets/common.dart';
import '../widgets/logo.dart';
import 'course_screen.dart' show CourseShortcuts;
import 'exam_setup.dart';
import 'open_book.dart';
import 'solve_screen.dart';
import 'subscription_screen.dart';
import 'workbook_store_screen.dart';

/// 홈: 풀던 교재 → 오늘 할 일 → 내 교재 → 추천·바로가기 → 오늘 공부 한 줄.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.onNavigate});
  final ValueChanged<int> onNavigate;

  /// 홈에 늘어놓는 교재 수 (나머지는 전체 보기).
  static const _shown = 6;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final books = app.myBooks;
    final locked = app.myLockedBooks;
    final l = AppLayout.of(context);

    return LayoutBuilder(builder: (context, box) {
      final gap = SizedBox(height: l.short ? 16 : (l.narrow ? 28 : 36));
      final today = _TodaySection(onNavigate: onNavigate);
      final shelf = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('내 교재',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              SectionAction('교재 담기', key: const Key('home-add-books'), onTap: () => WorkbookStoreScreen.open(context)),
              if (books.isNotEmpty) ...[SectionAction('전체 보기', onTap: () => onNavigate(1))],
            ])),
        for (final g in books.take(_shown)) BookCard(group: g, brief: true),
        if (locked.isNotEmpty) ...[
          const SizedBox(height: 12),
          books.isEmpty ? LockedBookList(books: locked) : LockedNotice('담아 둔 교재 ${locked.length}권이 잠겨 있어요.'),
        ],
      ]);
      final hasShelf = books.isNotEmpty || locked.isNotEmpty;
      final recommended = app.recommendedBooks().isEmpty ? null : const RecommendedBooks();
      final shortcuts = app.courses.isEmpty && books.isEmpty
          ? null
          : Section('바로가기', children: [
              const CourseShortcuts(showOthers: false),
              if (books.isNotEmpty) LedgerRow('시험처럼 풀기', onTap: () => showExamSetup(context)),
            ]);

      return ListView(
        padding: bookPagePadding(context, box.maxWidth),
        children: [
          _Head(books: books, onNavigate: onNavigate),
          gap,
          // 가로로 든 폰은 높이가 모자라 나란히 놓는다
          if (l.short && hasShelf)
            _Pair(today, shelf)
          else ...[
            today,
            if (hasShelf) ...[gap, shelf],
          ],
          gap,
          if (recommended != null && shortcuts != null && (l.wide || l.short))
            _Pair(recommended, shortcuts)
          else ...[
            if (recommended != null) recommended,
            if (recommended != null && shortcuts != null) gap,
            if (shortcuts != null) shortcuts,
          ],
          if (kEndlessEnabled && books.isNotEmpty) ...[gap, const _Endless()],
          const SizedBox(height: 20),
          _StudyLine(onOpen: () => onNavigate(3)),
        ],
      );
    });
  }
}

class _Pair extends StatelessWidget {
  const _Pair(this.left, this.right);
  final Widget left, right;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: left),
        SizedBox(width: AppLayout.of(context).short ? 32 : 56),
        Expanded(child: right),
      ]);
}

/// 날짜, 풀던 교재, 이어서 풀기.
class _Head extends StatelessWidget {
  const _Head({required this.books, required this.onNavigate});
  final List<BookGroup> books;
  final ValueChanged<int> onNavigate;

  /// 가장 최근에 푼 책 가운데 아직 덜 푼 것. 푼 것이 없으면 담은 순서대로 첫 책.
  static BookGroup? _current(AppState app, List<BookGroup> books) {
    BookGroup? best;
    var at = -1;
    for (final g in books) {
      final (done, total) = app.bookProgress(g);
      if (done >= total || app.isLockedBook(g)) continue;
      var last = 0;
      for (final w in g.workbooks) {
        for (final id in w.problemIds) {
          final t = app.stateOf(id).lastAt;
          if (t > last) last = t;
        }
      }
      if (last > at) (at, best) = (last, g);
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final locked = app.myLockedBooks;
    final now = DateTime.now();
    final g = _current(app, books);

    late final String title;
    Widget? tag;
    String? note;
    late final Widget button;
    if (g != null) {
      final started = app.bookProgress(g).$1 > 0;
      title = g.name;
      tag = EditionBox.of(g, large: true);
      VoidCallback go = () => continueBook(context, g);
      if (g.isBook) {
        final next = app.nextInBook(SubjectBook.of(app.bank, g));
        if (next != null) note = '${next.$1.fullTitle}, ${next.$1.numbers[next.$2]}번부터';
      } else {
        final w = g.first;
        final ps = app.bank.problemsOf(w);
        final from = ps.indexWhere((p) => !app.isSolved(p.id));
        if (from >= 0) {
          note = '${from + 1}번부터';
          go = () => SolveScreen.open(context, title: w.title, problems: [...ps.sublist(from), ...ps.sublist(0, from)]);
        }
      }
      button = FilledButton(key: const Key('home-continue'), onPressed: go, child: Text(started ? '이어서 풀기' : '풀기 시작'));
    } else if (books.isNotEmpty && books.every((b) => app.bookProgress(b).$2 == 0)) {
      // 읽을거리만 있는 책
      title = books.first.name;
      tag = EditionBox.of(books.first, large: true);
      button = FilledButton(onPressed: () => openBook(context, books.first), child: const Text('교재 펴기'));
    } else {
      final shut = books.isEmpty && locked.isNotEmpty;
      title = shut ? '교재가 잠겨 있어요' : (books.isEmpty ? '담은 교재가 없어요' : '담은 교재를 다 풀었어요');
      note = shut ? lockLine(app.billing) : null;
      button = FilledButton(
        key: const Key('daily-pick-books'),
        onPressed: () => shut ? SubscriptionScreen.open(context) : WorkbookStoreScreen.open(context),
        child: Text(shut ? '교재 다시 열기' : (books.isEmpty ? '교재 고르기' : '교재 더 담기')),
      );
    }

    final l = app.learner;
    final layout = AppLayout.of(context);
    final hello = HomeHello(HomeLine.at(now, l.grades), oneLine: layout.short);
    final date = Row(children: [
      Text('${now.month}월 ${now.day}일 ${'월화수목금토일'[now.weekday - 1]}요일', style: AppText.note),
      // 가로로 든 폰은 높이가 모자라 날짜 옆에
      if (layout.short) Expanded(child: Padding(padding: const EdgeInsets.only(left: 16), child: hello)),
      if (l.examDate > 0)
        Flexible(
          flex: layout.short ? 0 : 1,
          fit: layout.short ? FlexFit.loose : FlexFit.tight,
          child: Align(
            widthFactor: layout.short ? 1 : null,
            alignment: Alignment.centerRight,
            child: InkWell(
              onTap: () => onNavigate(3),
              child: Container(
                constraints: BoxConstraints(minHeight: 44, minWidth: 44, maxWidth: layout.short ? 150 : double.infinity),
                padding: const EdgeInsets.only(left: 16),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(l.examName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note)),
                  if (l.examName.isNotEmpty) const SizedBox(width: 8),
                  Text(app.dDay > 0 ? 'D-${app.dDay}' : (app.dDay == 0 ? 'D-DAY' : 'D+${-app.dDay}'),
                      style: AppText.note.copyWith(color: AppColors.ink, fontWeight: FontWeight.w500)),
                ]),
              ),
            ),
          ),
        ),
    ]);

    final done = g == null ? null : app.bookProgress(g);
    final short = layout.short;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 옆 메뉴가 있으면 로고는 메뉴 맨 위에 있다
      if (!layout.sideMenu) ...[
        const Align(alignment: Alignment.centerLeft, child: LogoWord(height: 38)),
        const SizedBox(height: 14),
      ],
      date,
      if (!short) hello,
      SizedBox(height: short ? (l.examDate > 0 ? 2 : 10) : 16),
      FocusPanel(
        padding: short ? const EdgeInsets.symmetric(horizontal: 24, vertical: 16) : null,
        child: LayoutBuilder(builder: (context, box) {
          final narrow = box.maxWidth < 560;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageTitle(title, tag: tag, note: note, trailing: narrow ? null : button),
            if (done != null && done.$1 > 0 && !short) ...[
              SizedBox(height: narrow ? 14 : 22),
              AccuracyBar(value: done.$1 / done.$2),
            ],
            if (narrow) ...[const SizedBox(height: 18), Align(alignment: Alignment.centerLeft, child: button)],
          ]);
        }),
      ),
    ]);
  }
}

/// 시간대 인사와 그 학교의 구호 (어느 학과 것인지 작게). 조용한 글 한 줄.
class HomeHello extends StatelessWidget {
  const HomeHello(this.line, {super.key, required this.oneLine});
  final HomeLine line;

  /// 한 줄 자리뿐인 곳(가로로 든 폰). 다 안 들어가면 인사말을 빼고, 그래도 길면
  /// 구호가 잘리지 않게 두 줄로 (시험 날짜가 있을 때뿐이라 그 줄 높이 안에 들어간다).
  final bool oneLine;

  @override
  Widget build(BuildContext context) {
    final w = line.word;
    InlineSpan text({bool greet = true}) => TextSpan(style: AppText.note, children: [
          if (greet || w == null) TextSpan(text: line.greeting),
          if (w != null) ...[
            TextSpan(
                text: '${greet ? '  ' : ''}${w.text}',
                style: const TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
            if (w.from.isNotEmpty) TextSpan(text: '  ${w.from}', style: const TextStyle(fontSize: 12.5)),
          ],
        ]);
    Widget show(InlineSpan span) =>
        Text.rich(span, key: const Key('home-hello'), maxLines: 2, overflow: TextOverflow.ellipsis);
    if (!oneLine || w == null) return show(text());
    return LayoutBuilder(builder: (context, box) {
      final p = TextPainter(
          text: TextSpan(style: DefaultTextStyle.of(context).style, children: [text()]),
          maxLines: 1,
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context))
        ..layout(maxWidth: box.maxWidth);
      final fits = !p.didExceedMaxLines;
      p.dispose();
      return show(text(greet: fits));
    });
  }
}

/// 오늘 할 일: 오늘 세트를 까닭별로 한 줄씩, 선생님 답변, 내가 적은 일.
class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.onNavigate});
  final ValueChanged<int> onNavigate;

  static const _parts = [
    ('오답 다시 풀기', {'twin', 'variant', 'similar', 'review'}),
    ('약한 유형', {'weak'}),
    ('오늘 진도', {'new'}),
  ];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final set = app.dailySet;
    final all = app.dailyProblems;
    void solve(String title, List<Problem> ps) {
      final left = [for (final p in ps) if (!set.done.contains(p.id)) p];
      SolveScreen.open(context, title: title, problems: left.isEmpty ? ps : left, mode: 'daily');
    }

    final rows = <Widget>[];
    for (final (label, why) in _parts) {
      final ps = [for (final p in all) if (why.contains(set.reasons[p.id])) p];
      if (ps.isEmpty) continue;
      final done = ps.where((p) => set.done.contains(p.id)).length;
      final finished = done == ps.length;
      final value = finished ? '끝' : (done == 0 ? '${ps.length}문항' : '$done / ${ps.length}');
      rows.add(LedgerRow(label, value: value, quiet: finished, onTap: () => solve(label, ps)));
    }
    final todos = app.todayTodos;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('오늘 할 일',
          trailing: all.isEmpty
              ? null
              : SectionAction(set.complete ? '한 번 더 풀기' : '모두 풀기',
                  key: const Key('daily-start'), onTap: () => solve('오늘 할 일', all))),
      ...rows,
      if (app.unreadAnswers > 0)
        LedgerRow('선생님 답변', key: const Key('home-answers'), value: '${app.unreadAnswers}개', onTap: () => onNavigate(4)),
      for (final t in todos.take(4)) _TodoRow(todo: t),
      LedgerRow(todos.length > 4 ? '적어 둔 일 ${todos.length - 4}개 더 보기' : '할 일 적기', quiet: true, onTap: () => onNavigate(3)),
    ]);
  }
}

/// 내가 적은 일 한 줄. 누르면 했음 / 안 했음.
class _TodoRow extends StatelessWidget {
  const _TodoRow({required this.todo});
  final TodoItem todo;

  @override
  Widget build(BuildContext context) => Semantics(
        checked: todo.done,
        child: LedgerRow(
          todo.text,
          quiet: todo.done,
          trailing: Icon(todo.done ? Icons.check_box_outlined : Icons.check_box_outline_blank,
              size: 20, color: AppColors.inkMuted),
          onTap: () => AppScope.read(context).toggleTodo(todo.id),
        ),
      );
}

/// 오늘 문제를 푼 시간과 푼 문제 수 한 줄. 타이머는 학습 관리에 있다.
class _StudyLine extends StatelessWidget {
  const _StudyLine({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final min = app.todayTotalStudyMs ~/ 60000;
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: const Key('home-study'),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text('오늘 푼 시간 ${min >= 60 ? '${min ~/ 60}시간 ${min % 60}분' : '$min분'} · 푼 문제 ${app.todayCount}',
              style: AppText.note),
        ),
      ),
    );
  }
}

/// 1:02:03 / 12:03
String fmtStudy(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// 무한 풀기 (내 교재 전체, 교재마다, 약한 유형). [kEndlessEnabled] 가 true 일 때만 보인다.
class _Endless extends StatelessWidget {
  const _Endless();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Section('무한 풀기', children: [
      LedgerRow('내 교재 전체',
          key: const Key('endless-all'), onTap: () => SolveScreen.endless(context, title: '내 교재 전체')),
      for (final w in app.myWorkbooks.take(6))
        LedgerRow(w.title,
            key: Key('endless-wb-${w.id}'), onTap: () => SolveScreen.endless(context, workbookId: w.id, title: w.title)),
      for (final StudyStat(:subjectId, name: topic, accuracy: acc) in app.weakTopics.take(4))
        LedgerRow(topic,
            value: '정답률 ${pct(acc)}',
            onTap: () => SolveScreen.endless(context, courseId: subjectId, topic: topic, title: topic)),
    ]);
  }
}
