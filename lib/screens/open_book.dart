import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import 'concept_book_screen.dart';
import 'concept_screen.dart';
import 'series_screen.dart';
import 'solve_screen.dart';
import 'subject_book_screen.dart';
import 'subscription_screen.dart';
import 'workbook_screen.dart';

/// 교재를 여는 단 하나의 길. 목록·코스·홈 어디에서 눌러도 여기를 지난다.
/// 잠긴 교재는 여기서 막는다.
Future<void> openBook(BuildContext context, BookGroup g) async {
  final app = AppScope.read(context);
  if (app.isLockedBook(g)) {
    return SubscriptionScreen.open(context, subjectId: g.course);
  }
  if (app.isWaitingBook(g)) {
    app.hurryBook(g); // 같은 화면에서 기다리다가 다 받으면 열린다
    if (g.id == g.first.id) return WorkbookScreen.open(context, g.first.id); // 받기 전이라 책처럼 보이던 문제집
  }
  if (g.isBook) return SubjectBookScreen.open(context, g.id);
  if (g.isSeries) return SeriesScreen.open(context, g.title, onlyMine: false);
  return WorkbookScreen.open(context, g.first.id);
}

/// 문제집 id 로 열기 — 과목 책의 일부면 그 책이 열린다.
Future<void> openWorkbook(BuildContext context, Workbook w) => openBook(context, AppScope.read(context).bookOf(w));

/// 과목 책의 한 묶음을 [from] 번째 문항부터 푼다. 담지 않은 책이면 담고 시작한다.
Future<void> solveSection(BuildContext context, SubjectBook book, BookSection s, int from, {bool exam = false}) {
  final app = AppScope.read(context);
  final had = app.hasBook(book.group);
  app.addBook(book.group);
  if (!had && !app.isTeacher) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('「${book.group.title}」을(를) 내 교재에 담았어요')));
  }
  return SolveScreen.open(
    context,
    title: exam ? '${s.fullTitle} · 시험' : s.fullTitle,
    problems: [...s.problems.sublist(from), ...s.problems.sublist(0, from)],
    mode: exam ? 'exam' : 'practice',
    timeLimitMs: exam ? Workbook.limitMs(s.minutes, s.problems.length) : null,
  );
}

/// 이 책을 풀던 데서 바로 이어 푼다. 과목 책이 아니거나 다 풀었으면 책을 연다.
Future<void> continueBook(BuildContext context, BookGroup g) {
  final app = AppScope.read(context);
  final book = g.isBook && !app.isLockedBook(g) ? SubjectBook.of(app.bank, g) : null;
  final next = book == null ? null : app.nextInBook(book);
  return next == null ? openBook(context, g) : solveSection(context, book!, next.$1, next.$2);
}

/// 개념 [c] 를 펼친다. [concepts] 는 앞뒤로 넘기는 순서.
Future<void> openConcept(BuildContext context,
    {required List<Concept> concepts, required Concept c, required String workbookId, Color? color}) {
  // 원본 PDF 개념책: 쪽을 넘겨 읽는 책 화면
  final list = c.pdf == null ? concepts : [for (final x in concepts) if (x.pdf != null) x];
  final at = list.indexWhere((x) => x.id == c.id);
  final i = at < 0 ? 0 : at;
  return c.pdf == null
      ? ConceptScreen.open(context, concepts: list, index: i, workbookId: workbookId, color: color ?? AppColors.blue)
      : ConceptBookScreen.open(context, concepts: list, index: i, workbookId: workbookId, color: color);
}
