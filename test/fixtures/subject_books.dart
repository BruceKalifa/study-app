// 지어낸 과목 책 — 시험과 화면 그림에만 쓴다. (진짜 교재 내용은 저장소에 넣지 않는다.)
import 'dart:convert';
import 'dart:io' show gzip;

/// 과목 책 하나: 개념 장들(예제 포함) · N제 · 실전모의고사. 교재 파일 모양 그대로.
/// [chapters]: 장 제목들. [school] 이 있으면 그 학교 판. [explicit] 가 false 면 `book` 값 없이 (앱이 알아서 묶는지).
Map<String, dynamic> subjectBookJson({
  required String id,
  required String subjectId,
  required String subject,
  List<String> chapters = const ['첫째 장', '둘째 장'],
  int perChapter = 3,
  int mocks = 2,
  int perMock = 4,
  String school = '',
  bool explicit = true,
  bool numbered = true,
  String color = '#2F6F8F',
}) {
  final title = school.isEmpty ? subject : '$subject $school판';
  Map<String, dynamic> problem(String pid, int seed, String unit, String section, String no) => {
        'id': pid,
        'unit': unit,
        'topic': unit,
        'section': section,
        if (numbered && no.isNotEmpty) 'no': no,
        'difficulty': 2 + seed % 3,
        'type': 'short',
        'stem': '\$f(x)=x^2+${seed}x\$ 일 때 \$f(1)\$의 값을 구하시오.',
        'answer': '${seed + 1}',
        'solution': '\$x=1\$을 넣으면 \$f(1)=1+$seed=${seed + 1}\$이다.\n\n따라서 구하는 값은 \$${seed + 1}\$이다.',
      };
  final examples = [
    for (final (i, c) in chapters.indexed) problem('$id-e${i + 1}', i + 1, c, c, ''),
  ];
  final practice = [
    for (final (i, c) in chapters.indexed)
      for (var k = 1; k <= perChapter; k++)
        problem('$id-n${i + 1}-$k', i * perChapter + k, c, c, 'N${'${i + 1}'.padLeft(2, '0')}-$k'),
  ];
  final exams = [
    for (var r = 1; r <= mocks; r++)
      for (var k = 1; k <= perMock; k++) problem('$id-m$r-$k', r * 10 + k, chapters[k % chapters.length], '실전모의고사 $r회', '$k'),
  ];
  Map<String, dynamic> workbook(String part, String name, List<Map<String, dynamic>> ps, [List<String> concepts = const []]) => {
        'id': '$id-$part',
        'title': '$title $name',
        'course': subjectId,
        'stage': name,
        'scope': '전 범위',
        'problems': [for (final p in ps) p['id']],
        if (concepts.isNotEmpty) 'concepts': concepts,
        if (school.isNotEmpty) 'schools': [school],
        if (explicit) 'book': id,
        if (explicit) 'bookTitle': title,
      };
  return {
    'format': 'pulinote-bundle',
    'version': 1,
    'id': id,
    'title': title,
    'courses': [
      {
        'subject': subject,
        'subjectId': subjectId,
        'color': color,
        'group': 'univ',
        'level': 'univ',
        'grades': ['대학생'],
        'concepts': [
          for (final (i, c) in chapters.indexed)
            {'id': '$id-c${i + 1}', 'title': c, 'unit': c, 'section': c, 'body': '$c 에서 배울 것을 먼저 읽어요.'},
        ],
        'problems': [...examples, ...practice, ...exams],
      }
    ],
    // 일부러 순서를 섞어 둔다 — 앱이 개념 → N제 → 모의고사로 세운다
    'workbooks': [
      workbook('mock', '모의고사', exams),
      workbook('concept', '개념', examples, [for (var i = 1; i <= chapters.length; i++) '$id-c$i']),
      workbook('practice', 'N제', practice),
    ],
  };
}

List<int> subjectBooksFile(List<Map<String, dynamic>> books) =>
    gzip.encode(utf8.encode(jsonEncode({'format': 'pulinote-collection', 'books': books})));

/// 과목 37개 규모의 서가: 일반판 29과목, 한양대판 8과목, 다른 학교 판 하나.
List<Map<String, dynamic>> manySubjectBooks() {
  const names = [
    '고분자화학', '공업수학I', '공업수학II', '공업수학III', '공정제어', '기기분석', '물리화학', '미분적분학I', '미분적분학II', '반응공학', //
    '분리공정', '선형대수', '수치해석', '에너지소재', '열역학', '유기화학', '유체역학', '이산수학', '인공지능과기계학습', '일반물리학I', '일반물리학II',
    '일반생물학', '일반화학I', '일반화학II', '전기화학', '전달현상', '정역학', '화공양론', '확률및통계',
  ];
  const own = ['공업수학I', '공업수학II', '미분적분학I', '미분적분학II', '일반물리학I', '일반물리학II', '일반화학I', '일반화학II'];
  const chapters = ['기본 개념', '표현과 계산', '기본 법칙', '여러 가지 응용', '근사와 오차', '경계 조건', '보존량', '종합 정리'];
  Map<String, dynamic> make(String name, String school) {
    final i = names.indexOf(name);
    return subjectBookJson(
        id: 'b$i${const {'한양대': '-hyu', '인하대': '-inha'}[school] ?? ''}', subjectId: 's$i', subject: name, chapters: chapters, perChapter: 6, mocks: 4, perMock: 8, school: school);
  }

  return [
    for (final n in names) make(n, ''),
    for (final n in own) make(n, '한양대'),
    make('일반물리학I', '인하대'),
  ];
}
