import '../core/problem.dart';
import '../core/subject_book.dart';
import 'app_state.dart';
import 'billing.dart' show LockedBook;

/// 교재를 "책 한 권" 단위로 다루는 길. 저장은 예전 그대로 문제집 id 로 하므로 담은 교재와 풀이 기록이 바뀌지 않는다.
extension BookShelf on AppState {
  /// 교재 찾기·코스에 보일 문제집 전부. 여기에는 있고 문제 은행([bank])에는 없는 것은
  /// 아직 받는 중이거나([isWaitingBook]) 잠긴 교재([isLockedBook])다.
  List<Workbook> get catalog => catalogFor(learner.grades);

  /// 이 학년·학교를 고른 학생에게 보일 문제집. 가입하면서 고르는 중에는 아직 저장하지 않은 값으로 부른다.
  List<Workbook> catalogFor(List<String> grades) => [
        for (final w in _everyWorkbook)
          if (canSee(w, grades)) w
      ];

  Iterable<Workbook> get _everyWorkbook => [
        ...bank.workbooks,
        ...waitingWorkbooks,
        for (final b in billing.lockedBooks) b.workbook ?? _notHere(b),
      ];

  /// 학생에게는 내 학교 판과 공통판만 보인다. 이미 담아 둔 책은 다른 학교 판이어도 그대로 두고, 선생님은 모두 본다.
  bool canSee(Workbook w, [List<String>? grades]) =>
      isTeacher || editionFor(w.schools, grades ?? learner.grades) || hasWorkbook(w.id);

  /// 받는 중인 것 가운데 이 학생에게 보일 문제집.
  List<Workbook> get arriving => [for (final w in waitingWorkbooks) if (canSee(w)) w];

  /// 아직 받지 않은 잠긴 교재: 이름만 안다. 학교는 제목의 "한양대판" 에서 읽는다.
  static Workbook _notHere(LockedBook b) => Workbook(
        id: 'locked:${b.title}',
        title: b.title,
        course: b.subjectId,
        book: 'locked:${b.title}',
        schools: [if (schoolInTitle(b.title) case final s?) s],
      );

  Workbook? lockedWorkbook(String id) => _everyWorkbook.where((w) => w.id == id).firstOrNull;

  /// 잠겨서 지금 열 수 없는 교재인지.
  bool isLockedBook(BookGroup g) =>
      g.workbooks.every((w) => bank.workbook(w.id) == null && !isWaitingWorkbook(w.id));

  /// 볼 수 있지만 아직 받지 않은 교재인지.
  bool isWaitingBook(BookGroup g) =>
      g.workbooks.every((w) => bank.workbook(w.id) == null) && g.workbooks.any((w) => isWaitingWorkbook(w.id));

  /// 받는 중인 책을 책 id 나 문제집 id 로.
  BookGroup? waitingBookById(String id) =>
      groupBooks(waitingWorkbooks).where((g) => g.id == id || g.workbooks.any((w) => w.id == id)).firstOrNull;

  /// 이 문제집이 든 책 (과목 책이 아니면 문제집 하나짜리 묶음).
  BookGroup bookOf(Workbook w) => w.book.isEmpty
      ? BookGroup([w])
      : groupBooks([
          for (final x in [...bank.workbooks, ...waitingWorkbooks])
            if (x.book == w.book) x
        ]).first;

  BookGroup? bookById(String id) {
    for (final w in bank.workbooks) {
      if (w.book == id) return bookOf(w);
    }
    return null;
  }

  /// 내 교재를 책 단위로 (담은 순서). 시리즈는 예전처럼 회차마다 따로 센다.
  List<BookGroup> get myBooks {
    final coming = {for (final w in waitingWorkbooks) w.id: w};
    final mine = [
      for (final id in learner.workbooks)
        if (bank.workbook(id) ?? coming[id] case final w?) w
    ];
    return [for (final g in groupBooks(mine)) g.isBook ? bookOf(g.first) : g];
  }

  /// 과목 책은 일부만 담겨 있어도(책에 새 부분이 더해졌을 때) 담은 책이다. 시리즈는 모든 회차가 있어야 한다.
  bool hasBook(BookGroup g) =>
      g.isBook ? g.workbooks.any((w) => hasWorkbook(w.id)) : g.workbooks.every((w) => hasWorkbook(w.id));

  void addBook(BookGroup g) {
    for (final w in g.workbooks) {
      addWorkbook(w.id);
    }
  }

  void removeBook(BookGroup g) {
    for (final w in g.workbooks) {
      removeWorkbook(w.id);
    }
  }

  /// 받은 교재를 바로 내 교재에 담을지. 서버의 과목 책은 수십 권이 한꺼번에 오므로 담지 않고 교재 찾기에만 올린다.
  /// 이미 담은 책에 새 부분이 더해졌으면 그 부분도 담는다. 나머지 교재와 직접 넣은 파일은 예전처럼 바로 담는다.
  bool shelvesOnArrival(Workbook w, {required bool fromServer}) => w.book.isEmpty || !fromServer || hasBook(bookOf(w));

  /// (푼 문항, 전체 문항)
  (int, int) bookProgress(BookGroup g) {
    var done = 0, total = 0;
    for (final w in g.workbooks) {
      final (d, t) = workbookProgress(w);
      done += d;
      total += t;
    }
    return (done, total);
  }

  /// 책 순서대로 처음 안 푼 문항이 있는 묶음과 그 자리. 다 풀었으면 null.
  (BookSection, int)? nextInBook(SubjectBook book) {
    for (final s in book.sections) {
      final i = s.problems.indexWhere((p) => !isSolved(p.id));
      if (i >= 0) return (s, i);
    }
    return null;
  }

  /// 내 학교 코스 (선생님은 모든 학교).
  List<SchoolCourse> get courses =>
      [for (final c in schoolCourses(bank, catalog, learner.grades)) if (c.mine || isTeacher) c];

  /// 다음에 담을 만한 책: 아직 담지 않은 과목마다 이 학생에게 맞는 판 하나씩, 과목 순서대로.
  List<BookGroup> recommendedBooks({int limit = 3}) {
    final taken = {for (final g in myBooks) if (g.isBook) g.course};
    final open = {for (final s in coursesForGrades(learner.grades)) s.id};
    final out = <BookGroup>[];
    for (final g in orderBooks(groupBooks(catalog).where((g) => g.isBook), bank, learner.grades)) {
      if (out.length == limit) break;
      if (!open.contains(g.course) || isLockedBook(g) || !taken.add(g.course)) continue;
      out.add(g);
    }
    return out;
  }
}
