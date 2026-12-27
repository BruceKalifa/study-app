import '../core/problem.dart' show isUniversity, kUnivGeneric;
import 'school_words.dart';

/// 학교·단과대·학과의 구호나 교훈 한 줄.
class SchoolWord {
  const SchoolWord(this.text, {this.from = ''});
  final String text;

  /// 어느 단과대·학과 것인지 (학교 전체 것이면 비운다).
  final String from;
}

/// 홈의 인사 한 줄: 시간대 인사 + 그 학교의 구호.
class HomeLine {
  const HomeLine(this.greeting, [this.word]);
  final String greeting;
  final SchoolWord? word;

  /// 아침 5~11, 낮 11~17, 저녁 17~22, 밤 22~5.
  static const _greetings = [
    ['아침이에요', '아침 공부 시간이에요', '이른 시간이네요'],
    ['낮이에요', '낮 공부 시간이에요', '한낮이에요'],
    ['저녁이에요', '저녁 공부 시간이에요', '해가 졌어요'],
    ['밤이에요', '밤 공부 시간이에요', '조용한 시간이에요'],
  ];

  static int partOf(int hour) => hour < 5 ? 3 : (hour < 11 ? 0 : (hour < 17 ? 1 : (hour < 22 ? 2 : 3)));

  /// [now] 에 보일 줄. 같은 날 같은 시간대에는 늘 같고, 하루 네 번은 서로 다르며, 날마다 돌아간다.
  static HomeLine at(DateTime now, Iterable<String> grades, {Map<String, List<SchoolWord>> words = kSchoolWords}) {
    // 자정을 넘긴 밤은 아직 전날 밤이다
    final d = now.hour < 5 ? DateTime.utc(now.year, now.month, now.day - 1) : DateTime.utc(now.year, now.month, now.day);
    final day = d.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final part = partOf(now.hour);
    final hello = _greetings[part];
    final school = grades.firstWhere((g) => isUniversity(g) && g != kUnivGeneric, orElse: () => '');
    return HomeLine(hello[day % hello.length], pick(words[school] ?? const [], day, part));
  }

  /// 본인 학과와 상관없이 그 학교의 문구가 모두 차례로 돈다. 네 개가 안 되면 인사만 나오는 때를 둔다.
  static SchoolWord? pick(List<SchoolWord> all, int day, int part) {
    if (all.isEmpty) return null;
    final slots = <SchoolWord?>[...all, for (var i = all.length; i < 4; i++) null];
    final n = slots.length;
    // 하루에 네 칸씩 나아간다. 개수가 4의 배수면 한 바퀴마다 한 칸 더 밀어, 같은 구호가 늘 같은 시간대에 나오지 않게 한다.
    final shift = n % 4 == 0 ? day ~/ (n ~/ 4) : 0;
    return slots[(day * 4 + part + shift) % n];
  }
}
