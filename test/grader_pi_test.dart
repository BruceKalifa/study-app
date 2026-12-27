// π·i·e 를 곱셈 기호 없이 붙여 쓴 답 (대학 수학: 유수 정리, 푸리에, 오일러 공식).
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/grader.dart';
import 'package:study_app/core/problem.dart';

bool ok(String answer, String given) => Grader.grade(
        Problem(id: 's', subjectId: 'x', subjectName: 'x', stem: 'q', answer: answer, type: ProblemType.short), given)
    .correct;

void main() {
  test('붙여 쓴 π·i·e 를 곱으로 읽는다', () {
    for (final (answer, same) in [
      ('4πi', ['4πi', '4iπ', '4*pi*i', '4π·i', '4 π i', '4pii', '2πi×2', '4πI']),
      ('2*pi*i', ['2πi', '2iπ', '2pii', '2 pi i']),
      ('eπ', ['πe', 'e*pi', 'e·π', 'epi']),
      ('i*e^2', ['ie^2', 'e^2i', 'ie²']),
      ('πi/3', ['πi/3', 'iπ/3', '(πi)/3', 'pi*i/3', 'π/3 i']),
      ('-2πi', ['-2πi', '−2iπ', '2πi×(-1)']),
      ('1+πi', ['1+πi', 'iπ+1']),
      ('±πi', ['πi, -πi', '-iπ, iπ']),
      ('2π^2', ['2π²', '2ππ', '2π^2']),
      ('√π', ['√π', 'sqrt(pi)', '√(π)']),
      ('i*sqrt(pi)', ['√πi', 'i√π']),
      ('-1', ['e^(πi)', 'e^{iπ}', '(πi)^2/π²']),
    ]) {
      for (final g in same) {
        expect(ok(answer, g), isTrue, reason: '$answer = $g');
      }
    }
  });

  test('값이 다르면 틀리다', () {
    for (final (a, g) in [
      ('4πi', '4π'), ('4πi', '-4πi'), ('4πi', '4i'), ('2πi', 'πi'), ('eπ', 'e+π'), ('ie^2', '(ie)^2'), ('πi/3', 'π/3'), ('πi/3', '3πi'),
    ]) {
      expect(ok(a, g), isFalse, reason: '$a ≠ $g');
    }
  });

  test('pi 로 시작하는 다른 말과 함수 이름은 쪼개지 않는다', () {
    expect(Grader.normalize('pie'), 'pie');
    expect(Grader.normalize('pivot'), 'pivot');
    expect(Grader.normalize('pipe'), 'pipe');
    expect(Grader.normalize('piecewise'), 'piecewise');
    expect(Grader.normalize('pir'), 'pir');
    expect(Grader.normalize('sin(1)'), 'sin(1)');
    expect(Grader.normalize('min(1,2)'), 'min(1,2)');
    expect(Grader.normalize('ceil(2)'), 'ceil(2)');
    expect(Grader.normalize('exp(2)'), 'exp(2)');
    expect(Grader.normalize('πcos(0)'), 'pi*cos(0)');
    expect(Grader.normalize('2π'), '2*pi');
    expect(Grader.normalize('4πi'), '4*pi*i');
    expect(Grader.normalize('πr^2'), 'pi*r^2');
  });

  test('예전에 맞던 답은 그대로 맞다', () {
    for (final (a, g) in [
      ('4πi', '4pii'), ('πr^2', 'pir^2'), ('pir^2', 'πr^2'), ('PII', 'pii'), ('πe', 'pie'),
      ('e^(πi)', 'e^πi'), ('x^2π', 'x^2pi'), ('2πx', '2pix'), ('ㄱ,ㄴ', 'ㄱ, ㄴ'), ('2x', '2*x'), ('ie', 'IE'),
      ('Cie^x', 'Cie^x'), ('1e3', '1000'),
    ]) {
      expect(ok(a, g), isTrue, reason: '$a = $g');
    }
  });
}
