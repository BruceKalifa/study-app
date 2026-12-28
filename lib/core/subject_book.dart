/// 과목 책: 1권(개념 → N제 → 실전모의고사)과 2권(해설)이 한 권으로 묶인 교재.
/// 교재 파일에는 문제집(Workbook) 여러 개로 들어 있고, `book` 값이 같은 것끼리 한 권이 된다.
library;

import 'problem.dart';
import 'problem_bank.dart';
import 'subject_field.dart';

/// 교재 목록의 한 칸 — 과목 책 한 권, 시리즈 한 묶음, 또는 문제집 하나.
class BookGroup {
  const BookGroup(this.workbooks);

  /// 과목 책이면 개념 → N제 → 모의고사 순서, 시리즈면 회차 순서.
  final List<Workbook> workbooks;

  Workbook get first => workbooks.first;
  bool get isBook => first.book.isNotEmpty;
  bool get isSeries => !isBook && workbooks.length > 1;

  String get id => isBook ? first.book : (isSeries ? 'series-${first.series.trim()}' : first.id);
  String get title => isBook
      ? (first.bookTitle.isEmpty ? first.title : first.bookTitle)
      : (isSeries ? first.series.trim() : first.title);
  String get course => first.course;

  /// 이름만 ("미분적분학1 한양대판" → "미분적분학1"). 어느 판인지는 [edition] 박스로 옆에 적는다.
  String get name {
    var t = title;
    for (final s in schools) {
      t = t.replaceFirst(RegExp('\\s*${RegExp.escape(s)}\\s*판\$'), '');
    }
    return t.isEmpty ? title : t;
  }

  /// 이름 옆 박스에 적을 말: "한양대", 학교를 가리지 않는 과목 책은 "대학공통". 과목 책이 아니면 없다.
  /// 인적성처럼 대학 과목이 아닌 책에는 '대학공통' 이 맞지 않아 붙이지 않는다.
  String? get edition => schools.isNotEmpty ? schools.join(' · ') : (isBook && !kJobCourses.contains(course) ? kCommonEdition : null);

  /// 어느 학교 판인지 (비면 일반판).
  Set<String> get schools => {for (final w in workbooks) ...w.schools};

  int get problemCount => workbooks.fold(0, (n, w) => n + w.problemIds.length);
  int get conceptCount => workbooks.fold(0, (n, w) => n + w.conceptIds.length);
}

const String kCommonEdition = '대학공통';

/// 취업 준비 과목 (인적성 · NCS).
const Set<String> kJobCourses = {'apt', 'ncs'};

/// 같은 과목 책끼리 묶는다. [series] 면 시리즈(FLOW TYPE …)도 한 칸으로. 처음 나온 순서를 지킨다.
List<BookGroup> groupBooks(Iterable<Workbook> workbooks, {bool series = false}) {
  final by = <String, List<Workbook>>{};
  for (final w in workbooks) {
    final s = w.series.trim();
    final key = w.book.isNotEmpty ? 'book:${w.book}' : (series && s.isNotEmpty ? 'series:$s' : 'id:${w.id}');
    (by[key] ??= <Workbook>[]).add(w);
  }
  return [
    for (final e in by.entries)
      BookGroup(e.key.startsWith('book:') ? _stable(e.value, (a, b) => a.stageIndex - b.stageIndex) : e.value),
  ];
}

/// List.sort 는 같은 값의 순서를 지켜 주지 않는다.
List<T> _stable<T>(List<T> list, int Function(T a, T b) compare) {
  final l = list.indexed.toList()
    ..sort((a, b) {
      final d = compare(a.$2, b.$2);
      return d != 0 ? d : a.$1 - b.$1;
    });
  return [for (final (_, x) in l) x];
}

// ---------------------------------------------------------------- 학교

/// 이 학생에게 보일 판인지: 모든 대학 공통판이거나 내가 고른 학교 판. 다른 학교 판은 보이지 않는다 (2026-12-28 Une).
bool editionFor(Iterable<String> schools, List<String> grades) => schools.isEmpty || schools.any(grades.contains);

/// 같은 과목 안에서 먼저 보일 순서: 내 학교 판(고른 차례대로) → 일반판 → 다른 학교 판.
int schoolRank(Iterable<String> schools, List<String> grades) {
  if (schools.isEmpty) return grades.length;
  final mine = [for (final s in schools) grades.indexOf(s)].where((i) => i >= 0);
  return mine.isEmpty ? grades.length + 1 : mine.reduce((a, b) => a < b ? a : b);
}

/// 과목 순서대로, 같은 과목이면 이 학생에게 맞는 판부터.
List<BookGroup> orderBooks(Iterable<BookGroup> books, ProblemBank bank, List<String> grades) =>
    _stable(books.toList(), (a, b) {
      final x = bank.subject(a.course), y = bank.subject(b.course);
      if (x != null && y != null && x.id != y.id) {
        final d = compareSubjects(x, y);
        return d != 0 ? d : x.id.compareTo(y.id);
      }
      if (x == null || y == null) return (x == null ? 1 : 0) - (y == null ? 1 : 0);
      return schoolRank(a.schools, grades) - schoolRank(b.schools, grades);
    });

/// 한 학교의 교재를 과목 순서대로 모은 것 ("한양대 코스"). 교재에 붙은 학교 표시에서 저절로 생긴다.
class SchoolCourse {
  const SchoolCourse(this.school, this.books, {required this.mine});
  final String school;
  final List<BookGroup> books;

  /// 이 학생이 고른 학교인지.
  final bool mine;
  String get title => '$school 코스';
}

/// 교재가 있는 학교마다 하나씩. 내 학교가 맨 앞(고른 차례대로), 나머지는 학교 목록 순서.
List<SchoolCourse> schoolCourses(ProblemBank bank, Iterable<Workbook> catalog, List<String> grades) {
  final groups = groupBooks(catalog, series: true);
  final by = <String, List<BookGroup>>{};
  for (final g in groups) {
    for (final s in g.schools) {
      (by[s] ??= <BookGroup>[]).add(g);
    }
  }
  int at(String s) {
    final mine = grades.indexOf(s);
    if (mine >= 0) return mine;
    final i = kUniversities.indexOf(s);
    return grades.length + (i < 0 ? kUniversities.length : i);
  }

  return [
    for (final s in _stable(by.keys.toList(), (a, b) => at(a) - at(b)))
      SchoolCourse(s, orderBooks(by[s]!, bank, [s]), mine: grades.contains(s)),
  ];
}

// ---------------------------------------------------------------- 책 한 권의 속

enum BookPart {
  example('예제'),
  practice('N제'),
  mock('실전모의고사');

  const BookPart(this.label);
  final String label;
}

/// 문항 묶음 하나: N제의 한 단원, 모의고사 한 회, 개념 한 장의 예제.
class BookSection {
  const BookSection(this.part, this.title, this.problems, this.numbers, {this.minutes});
  final BookPart part;
  final String title;
  final List<Problem> problems;

  /// [problems] 와 짝이 되는 문항 번호.
  final List<String> numbers;

  /// 정해진 시험 시간(분). 없으면 null.
  final int? minutes;

  /// 화면 제목에 쓰는 이름: "N제 · 극한과 연속", "실전모의고사 1회".
  String get fullTitle {
    if (title.isEmpty) return part.label;
    final named = part == BookPart.mock ? _mockRe.hasMatch(title) : title.contains(part.label);
    return named ? title : '${part.label} · $title';
  }
}

/// 개념 한 장과 그 안의 예제.
class BookChapter {
  const BookChapter(this.concept, this.examples);
  final Concept concept;
  final BookSection? examples;
}

final _mockRe = RegExp('모의고사');
final _practiceRe = RegExp('N\\s*제|연습\\s*문제');

class SubjectBook {
  const SubjectBook._(this.group, this.chapters, this.practice, this.mocks);
  final BookGroup group;
  final List<BookChapter> chapters;
  final List<BookSection> practice;
  final List<BookSection> mocks;

  List<Concept> get concepts => [for (final c in chapters) c.concept];

  /// 책에 나오는 순서대로: 예제 → N제 → 모의고사.
  List<BookSection> get sections => [
        for (final c in chapters)
          if (c.examples case final e?) e,
        ...practice,
        ...mocks,
      ];

  /// 책 전체의 예제를 순서대로 모은 것. 예제가 없는 책이면 null.
  BookSection? get examples => _joined('', chapters);

  /// 단원마다 예제를 모은 것 (예제가 있는 단원만). 단원 이름이 없는 개념은 개념 이름으로.
  List<BookSection> get exampleUnits {
    final by = <String, List<BookChapter>>{};
    for (final c in chapters) {
      final unit = c.concept.unit.trim();
      (by[unit.isEmpty ? c.concept.title.trim() : unit] ??= <BookChapter>[]).add(c);
    }
    return [
      for (final e in by.entries)
        if (_joined(e.key, e.value) case final s?) s,
    ];
  }

  static BookSection? _joined(String title, Iterable<BookChapter> chapters) {
    final parts = [for (final c in chapters) if (c.examples case final e?) e];
    if (parts.isEmpty) return null;
    return BookSection(BookPart.example, title, [for (final e in parts) ...e.problems], [for (final e in parts) ...e.numbers]);
  }

  factory SubjectBook.of(ProblemBank bank, BookGroup group) {
    final concepts = <Concept>[];
    final seenConcept = <String>{};
    for (final w in group.workbooks) {
      for (final c in bank.conceptsOf(w)) {
        if (seenConcept.add(c.id)) concepts.add(c);
      }
    }
    // 개념 쪽 위에 얹힌 예제: 문항 id → 몇 번째 개념
    final onPage = <String, int>{
      for (final (i, c) in concepts.indexed)
        for (final e in c.pdf?.examples ?? const <PdfExample>[]) e.problem: i,
    };
    final examples = [for (final _ in concepts) <Problem>[]];
    final practice = <(Workbook, Problem)>[], mocks = <(Workbook, Problem)>[];
    final seen = <String>{};
    for (final w in group.workbooks) {
      for (final p in bank.problemsOf(w)) {
        if (!seen.add(p.id)) continue;
        final at = onPage[p.id];
        if (at != null) {
          examples[at].add(p);
        } else if (w.stage == '모의고사' || _mockRe.hasMatch(p.section)) {
          mocks.add((w, p));
        } else {
          final own = w.stage == '개념' && !_practiceRe.hasMatch(p.section) ? _chapterOf(p, concepts) : -1;
          own >= 0 ? examples[own].add(p) : practice.add((w, p));
        }
      }
    }
    return SubjectBook._(
      group,
      [
        for (final (i, c) in concepts.indexed)
          BookChapter(
              c, examples[i].isEmpty ? null : _section(BookPart.example, c.title.isEmpty ? c.unit : c.title, examples[i], 0)),
      ],
      _split(BookPart.practice, group, practice),
      _split(BookPart.mock, group, mocks),
    );
  }

  static int _chapterOf(Problem p, List<Concept> concepts) {
    final keys = {p.section.trim(), p.unit.trim()}..remove('');
    return concepts.indexWhere((c) => keys.contains(c.section.trim()) || keys.contains(c.title.trim()) || keys.contains(c.unit.trim()));
  }

  static BookSection _section(BookPart part, String title, List<Problem> ps, int from, {int? minutes}) => BookSection(
      part, title, ps, [for (final (i, p) in ps.indexed) p.no.isEmpty ? '${from + i + 1}' : p.no],
      minutes: minutes);

  /// 목차(section)로 나눈다. N제에 목차가 하나뿐이면 단원으로. 문제집이 회차마다 따로면 문제집 이름으로.
  static List<BookSection> _split(BookPart part, BookGroup group, List<(Workbook, Problem)> items) {
    if (items.isEmpty) return const [];
    final perBook = {for (final (w, _) in items) w.id}.length > 1;
    final sections = {for (final (_, p) in items) p.section.trim()};
    final byUnit = part == BookPart.practice && sections.length == 1;
    final by = <String, (String, List<Problem>, int?)>{};
    for (final (w, p) in items) {
      final s = byUnit ? p.unit.trim() : p.section.trim();
      final title = s.isEmpty && perBook ? w.title.replaceFirst(group.title, '').trim() : s;
      by.putIfAbsent(perBook ? '${w.id}|$s' : s, () => (title, <Problem>[], w.minutes[s] ?? w.minutes[''])).$2.add(p);
    }
    final out = <BookSection>[];
    var n = 0;
    for (final (title, ps, minutes) in by.values) {
      out.add(_section(part, title, ps, part == BookPart.mock ? 0 : n, minutes: minutes));
      n += ps.length;
    }
    return out;
  }
}
