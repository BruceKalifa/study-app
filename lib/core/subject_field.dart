import 'problem.dart';

/// 교재 목록에서 과목을 묶는 분야와, 그 안에서 배우는 순서.
/// 과목 이름으로 정하므로 새 과목이 올라와도 앱을 고칠 일이 없다. 이름으로 알 수 없는 과목은 교재 파일의 `field` 로 정해 준다.
const List<String> kFields = ['수학', '물리', '화학', '생명과학', '공학', '컴퓨터'];
const String kOtherField = '그 밖의 과목';

/// 위에서부터 처음 맞는 줄이 그 과목의 분야. 줄 순서가 곧 배우는 순서다.
final List<(RegExp, String)> _known = [
  for (final (pattern, field) in const [
    ('미분적분|미적분', '수학'),
    ('선형\\s*대수', '수학'),
    ('공업\\s*수학|공학\\s*수학', '수학'),
    ('미분\\s*방정식', '수학'),
    ('이산\\s*수학', '수학'),
    ('수치\\s*해석', '수학'),
    ('확률|통계(?!\\s*열?\\s*역학)', '수학'),
    ('수학|대수학|해석학|정수론|복소', '수학'),
    ('일반\\s*물리', '물리'),
    ('물리(?!\\s*화학)|고전\\s*역학|양자|전자기|통계\\s*열?\\s*역학|광학', '물리'),
    ('생물|생명|생화학|생리학', '생명과학'),
    ('일반\\s*화학', '화학'),
    ('유기\\s*화학', '화학'),
    ('물리\\s*화학', '화학'),
    ('분석\\s*화학', '화학'),
    ('기기\\s*분석', '화학'),
    ('무기\\s*화학', '화학'),
    ('전기\\s*화학', '화학'),
    ('고분자', '화학'),
    ('화학(?!\\s*공학)', '화학'),
    ('인공\\s*지능|기계\\s*학습|머신\\s*러닝|딥\\s*러닝|프로그래밍|자료\\s*구조|알고리즘|컴퓨터|소프트웨어|데이터', '컴퓨터'),
    ('양론', '공학'),
    ('정역학', '공학'),
    ('동역학', '공학'),
    ('열역학', '공학'),
    ('유체', '공학'),
    ('전달|열전달', '공학'),
    ('반응\\s*공학', '공학'),
    ('분리', '공학'),
    ('제어', '공학'),
    ('공학|공정|역학|소재|재료|회로|설계', '공학'),
  ])
    (RegExp(pattern), field),
];

int _rank(Subject s) {
  final i = _known.indexWhere((k) => k.$1.hasMatch(s.name));
  return i < 0 ? _known.length : i;
}

/// 과목의 분야 이름. 중·고등·인적성 과목은 원래 교과군 이름을 그대로 쓴다.
String fieldOf(Subject s) {
  if (s.field.isNotEmpty) return s.field;
  if (s.level != 'univ' && s.group.isNotEmpty && s.group != 'univ') return SubjectGroup.byId(s.group)?.name ?? kOtherField;
  final i = _rank(s);
  return i < _known.length ? _known[i].$2 : kOtherField;
}

/// 분야 순서: [kFields] → 교재 파일이 새로 정한 분야(이름순) → 그 밖의 과목.
int compareFields(String a, String b) {
  int at(String f) {
    if (f == kOtherField) return kFields.length + 1;
    final i = kFields.indexOf(f);
    return i < 0 ? kFields.length : i;
  }

  final d = at(a) - at(b);
  return d != 0 ? d : a.compareTo(b);
}

/// 목록에서 과목이 놓이는 순서: 분야 → 배우는 순서 → 이름 (1·2·3, Ⅰ·Ⅱ·Ⅲ, I·II·III 모두 차례대로).
int compareSubjects(Subject a, Subject b) {
  final f = compareFields(fieldOf(a), fieldOf(b));
  if (f != 0) return f;
  final r = _rank(a) - _rank(b);
  return r != 0 ? r : a.name.compareTo(b.name);
}
