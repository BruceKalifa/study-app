import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/grader.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/services/answer_reader.dart';
import 'package:study_app/services/handwriting.dart';

/// 답칸 필기를 읽는 모델 (assets/answer_model). 고정 자료의 획은 손으로 정한 것이다 (tools/answer_model/shapes.py).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reader = AnswerReader.fromBytes(ByteData.sublistView(File('assets/answer_model/model.bin').readAsBytesSync()));
  final fixture = json.decode(File('test/fixtures/answer_model_parity.json').readAsStringSync()) as Map<String, dynamic>;
  final answers = {
    for (final a in fixture['answers'] as List)
      (a as Map)['text'] as String: [
        for (final s in a['strokes'] as List) [for (final v in s as List) (v as num).toDouble()]
      ]
  };
  AnswerSymbols symbolsOf(String t) => switch (Handwriting.shapeOf(t)) {
        AnswerShape.complex => AnswerSymbols.complex,
        AnswerShape.formula => AnswerSymbols.formula,
        _ => AnswerSymbols.numeric,
      };
  List<InkStroke> ink(List<List<double>> strokes) => [
        for (var k = 0; k < strokes.length; k++)
          InkStroke(id: '$k', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: k, points: [
            for (var i = 0; i < strokes[k].length; i += 2) InkPoint(strokes[k][i], strokes[k][i + 1], 0.5, i)
          ])
      ];
  Problem short(String answer) => Problem(id: 'a', subjectId: 'math', subjectName: '수학', stem: 'q', answer: answer);

  test('Python 학습 코드와 같은 그림 · 같은 확률이 나온다', () {
    for (final raw in fixture['groups'] as List) {
      final c = raw as Map<String, dynamic>;
      final (x, p) = reader.debugGroup(answers[c['answer']]!, (c['group'] as List).cast<int>());
      final why = '${c['answer']} ${c['group']}';
      for (var ch = 0; ch < 8; ch++) {
        var sum = 0.0;
        for (var i = ch; i < 24 * 24 * 8; i += 8) {
          sum += x[i];
        }
        expect(sum, closeTo((c['inkSum'] as List)[ch] as num, 0.01), reason: '$why 그림 $ch');
      }
      for (var i = 0; i < 4; i++) {
        expect(x[24 * 24 * 8 + i], closeTo((c['numbers'] as List)[i] as num, 1e-4), reason: '$why 숫자 $i');
      }
      final want = (c['probs'] as List).cast<num>();
      expect(p.length, want.length);
      for (var i = 0; i < p.length; i++) {
        expect(p[i], closeTo(want[i], 1e-3), reason: '$why ${reader.labels[i]}');
      }
    }
  });

  test('손으로 정한 획들을 읽고 채점기가 맞다고 한다', () {
    for (final e in answers.entries) {
      final got = reader.readSync(e.value, symbols: symbolsOf(e.key), list: Handwriting.isListAnswer(e.key));
      expect(got.first.text, e.key, reason: '$got');
      expect(Grader.grade(short(e.key), got.first.text).correct, isTrue, reason: e.key);
    }
  });

  test('쓴 순서와 크기가 달라도 같은 답', () {
    for (final t in ['-3i+45', '-3/4', '2√3']) {
      final s = [for (final k in answers[t]!.reversed) [for (final v in k) v * 1.7 + 11]];
      expect(reader.readSync(s, symbols: symbolsOf(t)).first.text, t);
    }
  });

  test('식의 괄호를 다르게 적은 정답도 같은 답으로 본다', () {
    bool same(String answer, String given) => Grader.grade(short(answer), given).correct;
    for (final (a, b) in [
      ('e^-t', 'e^(-t)'), ('e^{-t}', 'e^(-t)'), ('2e^{-2t}', '2e^(-2t)'), ('3e^{-x}+1', '3e^(-x)+1'), //
      ('x^2', 'x^(2)'), ('x^{2}+1', 'x^2+1'), ('e^{-x}/2', '(e^(-x))/2'), ('x/2', '(x)/(2)'), ('√{x}', '√(x)'),
    ]) {
      expect(same(a, b), isTrue, reason: '$a = $b');
      expect(same(b, a), isTrue, reason: '$b = $a');
    }
    // 뜻이 다른 것은 그대로 틀리다
    for (final (a, b) in [
      ('e^{-t}', 'e^t'), ('e^{-2t}', 'e^(-2)t'), ('e^{-t}', 'e-t'), ('x^{-2}', '-x^2'), ('(x+1)/2', 'x+1/2'), //
      ('(x+1)^2', 'x+1^2'), ('x/(2t)', 'x/2t'), ('(x/2)^2', 'x/2^2'), ('(-x)^2', '-x^2'), ('(x^2)^n', 'x^2^n'),
      ('{1,2}', '(1,2)'), ('[0,1)', '(0,1)'), ('(x+1)(x-1)', 'x^2-1'),
    ]) {
      expect(same(a, b), isFalse, reason: '$a ≠ $b');
      expect(same(b, a), isFalse, reason: '$b ≠ $a');
    }
    expect(Handwriting.shapeOf('e^{-t}'), AnswerShape.formula);
    expect(Handwriting.shapeOf('{1,2}'), AnswerShape.other);
  });

  test('빈 획 · 획이 너무 많은 것은 읽지 않는다', () {
    expect(reader.readSync(const []), isEmpty);
    expect(reader.readSync(const [[]]), isEmpty);
    expect(reader.readSync([for (var k = 0; k < 31; k++) [k * 5.0, 0, k * 5.0, 20]]), isEmpty);
    expect(() => reader.readSync(const [[10, 10]]), returnsNormally);
  });

  group('자리로 식 읽기', () {
    LayoutItem at(String l, double x0, double y0, double x1, double y1) => LayoutItem(l, x0, y0, x1, y1);
    String read(List<LayoutItem> items) => AnswerLayout.read(items, 40).$1;

    test('분수: 앞의 − 부호, 분자의 식, 앞 숫자', () {
      final f = [at('bar', 30, 49, 80, 51), at('1', 50, 5, 54, 42), at('2', 45, 58, 65, 95)];
      expect(read(f), '1/2');
      expect(read([at('-', 5, 49, 20, 51), ...f]), '-1/2');
      expect(read([at('3', 5, 30, 24, 70), ...f]), '3(1/2)');
      expect(read([at('bar', 0, 49, 120, 51), at('1', 5, 5, 9, 42), at('+', 25, 15, 45, 35), at('i', 60, 8, 66, 42), at('2', 45, 58, 65, 95)]),
          '(1+i)/2');
      expect(read([at('bar', 0, 49, 60, 51), at('1', 25, 5, 29, 42), at('2', 5, 58, 25, 95), at('π', 30, 68, 55, 95)]), '1/(2π)');
    });

    test('루트: 안에 든 것만', () {
      final r = at('√', 0, 0, 60, 50);
      expect(read([r, at('3', 25, 8, 50, 48)]), '√3');
      expect(read([r, at('3', 25, 8, 50, 48), at('i', 70, 10, 76, 48)]), '√3i');
      expect(read([at('√', 0, 0, 110, 50), at('3', 25, 8, 45, 48), at('+', 50, 18, 70, 38), at('1', 85, 8, 90, 48)]), '√(3+1)');
      // 지붕이 짧아 숫자 하나만 덮은 √18
      expect(read([at('√', 0, 0, 40, 50), at('1', 28, 8, 32, 48), at('8', 45, 8, 65, 48)]), '√18');
    });

    test('지수: 위로 올라간 작은 것만, n−1 은 지수가 아니다', () {
      expect(read([at('x', 0, 20, 26, 46), at('2', 28, 0, 40, 22), at('-', 50, 32, 66, 34), at('5', 74, 6, 92, 46)]), 'x^2-5');
      expect(read([at('e', 0, 20, 24, 46), at('-', 28, 9, 38, 11), at('2', 42, 0, 54, 20)]), 'e^(-2)');
      expect(read([at('n', 0, 22, 24, 46), at('-', 34, 24, 50, 26), at('1', 60, 6, 63, 46)]), 'n-1');
      expect(read([at('2', 0, 6, 20, 46), at('5', 28, 4, 48, 44)]), '25');
    });

    test('어색한 식은 벌점', () {
      double odd(String t, {AnswerSymbols s = AnswerSymbols.numeric, bool list = false}) => AnswerLayout.oddness(t, symbols: s, list: list);
      for (final t in ['12', '-3/4', '2√3', '(1+√2)/3', '0.25', '±√2', '5π/6', '√(3+1)', '3(1/2)']) {
        expect(odd(t), 0, reason: t);
      }
      for (final t in ['12-', '1..2', '05', '(3', '+/2', '3.']) {
        expect(odd(t), greaterThan(1), reason: t);
      }
      expect(odd('3+21', s: AnswerSymbols.complex), greaterThan(odd('3+2i', s: AnswerSymbols.complex)));
      expect(odd('12', list: true), greaterThan(odd('1,2', list: true)));
    });
  });

  group('ML Kit 과 합치기', () {
    test('확신이 높으면 모델 것만', () {
      expect(Handwriting.merge(const [AnswerGuess('√3', 0.95), AnswerGuess('√8', 0.03)], ['53', '√5']), ['√3', '√8']);
    });

    test('확신이 낮으면 둘이 같게 읽은 것이 앞, 나머지는 번갈아', () {
      expect(Handwriting.merge(const [AnswerGuess('1/2', 0.5), AnswerGuess('7/2', 0.4)], ['7/2', '12']), ['7/2', '1/2', '12']);
      expect(Handwriting.merge(const [AnswerGuess('31', 0.5), AnswerGuess('37', 0.4)], ['81', '51']), ['31', '81', '37', '51']);
      // (1)/(2) 와 1/2 는 같은 답
      expect(Handwriting.merge(const [AnswerGuess('7/2', 0.5), AnswerGuess('1/2', 0.4)], ['(1)/(2)']), ['1/2', '7/2']);
    });

    test('한쪽이 비면 다른 쪽', () {
      expect(Handwriting.merge(const [], ['12', '72']), ['12', '72']);
      expect(Handwriting.merge(const [AnswerGuess('12', 0.3)], const []), ['12']);
    });

    test('ML Kit 을 못 쓰는 기기에서도 숫자 · 복소수 · 식을 읽는다', () async {
      final h = Handwriting.instance;
      await h.prepare();
      expect(h.status.value, HandwritingStatus.ready);
      for (final t in answers.keys) {
        final got = await h.recognize(ink(answers[t]!), width: 400, height: 120, shape: Handwriting.shapeOf(t), list: Handwriting.isListAnswer(t));
        expect(got.first, t);
      }
      // 그 밖의 답은 ML Kit 몫이라 비어 있다
      expect(await h.recognize(ink(answers['12']!), shape: AnswerShape.other), isEmpty);
      expect(await h.recognize(const [], shape: AnswerShape.numeric), isEmpty);
    });
  });
}
