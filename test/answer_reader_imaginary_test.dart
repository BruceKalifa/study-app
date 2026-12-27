import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/grader.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/services/answer_reader.dart';
import 'package:study_app/services/handwriting.dart';

/// 허수 · 함수(ln cos) · e · 그리스 문자 · ×10ⁿ 답. 획은 손으로 정한 것이다 (tools/answer_model/shapes.py 의 MORE).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reader = AnswerReader.fromBytes(ByteData.sublistView(File('assets/answer_model/model.bin').readAsBytesSync()));
  final fixture = json.decode(File('test/fixtures/answer_model_parity.json').readAsStringSync()) as Map<String, dynamic>;
  final more = [
    for (final a in (fixture['more'] as List).cast<Map<String, dynamic>>())
      (
        a['text'] as String,
        AnswerSymbols.values.byName(a['symbols'] as String),
        [for (final s in a['strokes'] as List) [for (final v in s as List) (v as num).toDouble()]]
      )
  ];
  bool ok(String answer, String given) =>
      Grader.grade(Problem(id: 'a', subjectId: 'math', subjectName: '수학', stem: 'q', answer: answer), given).correct;

  test('허수 · 함수 · e · 그리스 문자 · ×10ⁿ 을 읽는다', () {
    for (final (t, k, strokes) in more) {
      final got = reader.readSync(strokes, symbols: k);
      expect(got.first.text, t, reason: '$got');
      expect(ok(t, got.first.text), isTrue, reason: t);
    }
  });

  test('i 의 점이 멀거나 짧은 줄 · 동그라미여도 i 이고, 크기와 쓴 순서가 달라도 같다', () {
    for (final (t, k, strokes) in more.where((m) => m.$2 == AnswerSymbols.complex)) {
      final other = [for (final s in strokes.reversed) [for (final v in s) v * 1.6 + 9]];
      expect(reader.readSync(other, symbols: k).first.text, t);
    }
  });

  test('점이 기둥에서 옆으로 멀어도 i 다. 소수점은 그대로다', () {
    final (_, k, strokes) = more.firstWhere((m) => m.$1 == '2+i');
    for (final dx in [-24.0, -12.0, 0.0, 3.0]) {
      final far = [for (final s in strokes) [...s]];
      for (var i = 0; i < far.last.length; i += 2) {
        far.last[i] += dx;
      }
      expect(reader.readSync(far, symbols: k).first.text, '2+i', reason: '$dx');
    }
    for (final a in (fixture['answers'] as List).cast<Map<String, dynamic>>().where((a) => (a['text'] as String).contains('.'))) {
      final s = [for (final s in a['strokes'] as List) [for (final v in s as List) (v as num).toDouble()]];
      expect(reader.readSync(s, symbols: AnswerSymbols.complex).map((g) => g.text), contains(a['text']));
    }
  });

  test('답의 꼴만 정답에서 가져온다: 2+i 라고 쓴 것은 정답이 2-i · 3+i 여도 2+i 로 읽는다', () async {
    final h = Handwriting.instance;
    await h.prepare();
    final ink = [
      for (final (k, s) in more.firstWhere((m) => m.$1 == '2+i').$3.indexed)
        InkStroke(id: '$k', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: k, points: [
          for (var i = 0; i < s.length; i += 2) InkPoint(s[i], s[i + 1], 0.5, i)
        ])
    ];
    for (final answer in ['2+i', '2-i', '3+i', '5*i', '-1+2i', 'ln(2)+pi*i']) {
      final got = await h.recognize(ink, shape: Handwriting.shapeOf(answer));
      expect(got.first, '2+i', reason: answer);
      expect(ok(answer, got.first), answer == '2+i', reason: answer);
    }
  });

  test('교재가 pi · sqrt( ) · ² · ln 으로 적은 정답도 앱의 모델이 읽는다', () {
    for (final (t, k) in [
      ('2*pi*i', AnswerShape.complex), ('-pi*i/2', AnswerShape.complex), ('13πi/10', AnswerShape.complex), ('-2π²i', AnswerShape.complex),
      ('-1+sqrt(3)*i', AnswerShape.complex), ('3+2j', AnswerShape.complex), ('i', AnswerShape.complex),
      ('sqrt(2)/6', AnswerShape.numeric), ('pi/2+3/2', AnswerShape.numeric), ('4π²', AnswerShape.numeric), ('4.79×10^7', AnswerShape.numeric),
      ('ln(2)', AnswerShape.constant), ('e^2', AnswerShape.constant), ('(e²-1)/4', AnswerShape.constant), ('1-cos(1)', AnswerShape.constant),
      ('2*ln(2)-pi/4', AnswerShape.constant), ('e^(pi)', AnswerShape.constant),
      ('ln(2)+2*pi*i', AnswerShape.complexConstant), ('exp(i*pi/4)', AnswerShape.complexConstant), ('pi/2+i*ln(3)/2', AnswerShape.complexConstant),
      ('2ωt', AnswerShape.formula), ('c₁e^x+c₂e^{-x}', AnswerShape.formula), ('8πr^2', AnswerShape.formula), ('x^2/2+C', AnswerShape.formula),
      ('pivot', AnswerShape.other), ('spin', AnswerShape.other), ('인덱스 i', AnswerShape.other),
    ]) {
      expect(Handwriting.shapeOf(t), k, reason: t);
    }
  });

  test('ML Kit 이 읽은 ln · In · 1n 을 숫자로 바꾸지 않는다', () {
    expect(Handwriting.rank(['In 2'], shape: AnswerShape.constant).first, 'ln2');
    expect(Handwriting.rank(['1n2+S'], shape: AnswerShape.constant).first, 'ln2+5');
    expect(Handwriting.rank(['cos(l)'], shape: AnswerShape.constant).first, 'cos(1)');
    expect(Handwriting.rank(['ln2+3i'], shape: AnswerShape.complexConstant).first, 'ln2+3i');
    // 모델이 읽은 글자도 그대로 (숫자가 더 많아도 l 을 1 로 바꾸지 않는다), 5e-8 은 5×10⁻⁸ 이 아니다
    expect(Handwriting.merge(const [AnswerGuess('12ln(23)', 0.9)], const [], shape: AnswerShape.constant), ['12ln(23)']);
    expect(ok('5*e-8', Handwriting.merge(const [AnswerGuess('5e-8', 0.9)], const [], shape: AnswerShape.constant).first), isTrue);
  });

  group('자리로 식 읽기', () {
    LayoutItem at(String l, double x0, double y0, double x1, double y1) => LayoutItem(l, x0, y0, x1, y1);
    String read(List<LayoutItem> items, {bool words = false}) => AnswerLayout.read(items, 40, words: words).$1;

    test('지수에 쓴 분수, ∛, c₁, ×10⁻³', () {
      final e = [at('e', 0, 40, 24, 64), at('π', 32, 2, 44, 16), at('bar', 28, 19, 50, 20), at('4', 32, 23, 44, 41)];
      expect(read(e), 'e^(π/4)');
      expect(read([at('i', 28, 8, 31, 30), at('e', 0, 40, 24, 64), at('π', 40, 2, 52, 16), at('bar', 36, 19, 58, 20), at('4', 40, 23, 52, 41)]), 'e^(i(π/4))');
      expect(ok('e^(i*pi/4)', 'e^(i(π/4))'), isTrue);
      expect(read([at('√', 10, 0, 60, 50), at('3', 6, 4, 16, 20), at('8', 32, 8, 52, 48)]), '(8)^(1/3)');
      expect(read([at('c', 0, 22, 22, 46), at('1', 26, 38, 29, 56), at('x', 40, 20, 62, 46)]), 'c_1x');
      expect(read([at('2', 0, 6, 20, 46), at('x', 30, 20, 50, 42), at('1', 60, 6, 63, 46), at('0', 70, 6, 92, 46), at('-', 96, 8, 104, 10), at('3', 108, 0, 120, 20)]),
          '2×10^(-3)');
    });

    test('ln2+1 은 ln(2)+1, ln2 i 는 ln(2)i, sin²(1)', () {
      final ln = [at('l', 0, 4, 8, 46), at('n', 12, 22, 34, 46)];
      expect(read([...ln, at('2', 42, 6, 62, 46), at('+', 72, 18, 90, 36), at('1', 100, 6, 103, 46)], words: true), 'ln(2)+1');
      expect(read([...ln, at('2', 42, 6, 62, 46), at('i', 72, 8, 76, 46)], words: true), 'ln(2)i');
      expect(read([...ln, at('(', 38, 2, 44, 50), at('2', 48, 6, 62, 46), at(')', 66, 2, 72, 50)], words: true), 'ln(2)');
      // 함수가 나올 수 없는 답이면 글자 그대로
      expect(read([...ln, at('2', 42, 6, 62, 46)]), isNot('ln(2)'));
    });

    test('답의 꼴에 없는 글자는 벌점', () {
      double odd(String t, AnswerSymbols s, {bool list = false}) => AnswerLayout.oddness(t, symbols: s, list: list);
      for (final (t, s) in [
        ('-i', AnswerSymbols.complex), ('(1+i)/√2', AnswerSymbols.complex), ('ln(2)+πi', AnswerSymbols.complexConstant), ('e^(-2)-1', AnswerSymbols.constant),
        ('π(1-cos(2))/8', AnswerSymbols.constant), ('c_1e^x+C', AnswerSymbols.formula), ('1.2×10^(-3)', AnswerSymbols.numeric),
      ]) {
        expect(odd(t, s), 0, reason: t);
      }
      expect(odd('(1,-2,3)', AnswerSymbols.numeric, list: true), 0);
      expect(odd('2+1', AnswerSymbols.complex), greaterThan(1));
      expect(odd('2x3', AnswerSymbols.numeric), greaterThan(4));
      expect(odd('3+2i', AnswerSymbols.constant), greaterThan(4));
      expect(odd('l2', AnswerSymbols.constant), greaterThan(4));
    });
  });

  group('채점', () {
    test('i 와 ln · sin · cosh 가 함께 든 답은 값으로 견준다', () {
      for (final (a, b) in [
        ('ln(2)+2*pi*i', '2πi+ln2'), ('pi/2+i*ln(2+sqrt(3))', 'iln(2+√3)+π/2'), ('2*pi*i*(cosh(pi)-1)', '2πi(cosh(π)-1)'),
        ('e*(-1+i)/sqrt(2)', '(e(-1+i))/√2'), ('(1+i)/√2', 'e^(iπ/4)'), ('ln(3)/2', 'ln√3'), ('i*sin(2)', 'isin2'),
        ('3+2i', '3+2j'), ('c₁', 'c_1'), ('0.0000126', '1.26×10^(-5)'), ('2', '(8)^(1/3)'),
      ]) {
        expect(ok(a, b), isTrue, reason: '$a = $b');
      }
      for (final (a, b) in [
        ('ln(2)+2*pi*i', 'ln(2)-2πi'), ('3+2i', '3-2j'), ('3+2i', '3+21'), ('(1+i)/√2', 'e^(-iπ/4)'), ('ln(2)', 'ln(3)'), ('c₁', 'c_2'), ('i', '1'),
      ]) {
        expect(ok(a, b), isFalse, reason: '$a ≠ $b');
      }
    });

    test('sin · cos 의 각은 라디안이다', () {
      expect(ok('cos(pi)', '-1'), isTrue);
      expect(ok('sin(pi/6)', '1/2'), isTrue);
      expect(ok('sin(30)', '1/2'), isFalse);
    });
  });
}
