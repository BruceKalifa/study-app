import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/widgets/track_picker.dart';

List<String> _names(String path, String start, String end) {
  final s = File(path).readAsStringSync();
  final a = s.indexOf(start) + start.length;
  return [for (final m in RegExp("'([^']+)'").allMatches(s.substring(a, s.indexOf(end, a)))) m[1]!];
}

void main() {
  test('학교 목록은 네 곳이 똑같고 겹치는 이름이 없다', () {
    expect(_names('server/http-util.js', 'const UNIVERSITIES = [', '];'), kUniversities);
    expect(_names('server/public/admin/schema.js', 'const UNIVERSITIES = [', '];'), kUniversities);
    expect(_names('tools/text_book.py', 'UNIVERSITIES = (', '\n)'), kUniversities);
    expect(kUniversities.toSet().length, kUniversities.length);
    expect(kUniversityAliases.keys.toSet().difference(kUniversities.toSet()), isEmpty);
  });

  test('예전부터 있던 이름은 그대로다 (가입한 학생의 학년 값)', () {
    expect(kUniversities.take(46).toList(), [
      '한양대', '서울대', '연세대', '고려대', '서강대', '성균관대', '중앙대', '경희대', '한국외대', '서울시립대',
      '건국대', '동국대', '홍익대', '국민대', '숭실대', '세종대', '단국대', '광운대', '명지대', '상명대',
      '가톨릭대', '이화여대', '숙명여대', '서울과기대', '한국항공대', '인하대', '인천대', '아주대', '가천대', '한국공학대',
      '한국기술교육대', 'KAIST', 'POSTECH', 'UNIST', 'GIST', 'DGIST', '부산대', '경북대', '전남대', '충남대',
      '충북대', '전북대', '강원대', '경상국립대', '부경대', '울산대',
    ]);
  });

  test('학교 찾기: 온전한 이름, 줄인 이름, 분교 이름으로도 맨 앞에 나온다', () {
    String? first(String q) => searchUniversities(kUniversities, q).firstOrNull;
    for (final (q, want) in [
      ('한양대학교', '한양대'), ('이화여자대학교', '이화여대'), ('서울과학기술대학교', '서울과기대'), ('국립공주대학교', '공주대'),
      ('한예종', '한국예술종합학교'), ('카이스트', 'KAIST'), ('kaist', 'KAIST'), ('에리카', '한양대'), ('한국폴리텍', '한국폴리텍대'),
      ('서울대', '서울대'), ('서울', '서울대'), ('가톨릭', '가톨릭대'), ('서울교육대학교', '서울교대'), ('명지전문대학', '명지전문대'), ('한국외국어대학교', '한국외대'),
      ('방송통신대학교', '한국방송통신대'), ('한국기술교육대학교', '한국기술교육대'), ('경상국립대학교', '경상국립대'), ('한경국립대학교', '한경국립대'),
      ('서울예술대학교', '서울예대'), ('금오공과대학교', '금오공대'), ('인하공업전문대학', '인하공전'), ('제주 한라', '제주한라대'),
    ]) {
      expect(first(q), want, reason: q);
    }
    expect(first('없는학교이름'), isNull);
    final all = searchUniversities(kUniversities, '');
    expect(all.length, kUniversities.length);
    expect(all.first, '가야대', reason: '아무것도 적지 않으면 가나다순');
    expect(all.last, 'UNIST');
  });

  test('책 이름에서 학교를 읽을 때 비슷한 이름에 속지 않는다', () {
    expect(schoolInTitle('미분적분학I 한양대판'), '한양대');
    expect(schoolInTitle('미분적분학I 남서울대판'), '남서울대');
    expect(schoolInTitle('일반물리학 대구가톨릭대 판'), '대구가톨릭대');
    expect(schoolInTitle('출판 실무'), isNull);
    expect(schoolInTitle('일반물리학I'), isNull);
  });

  testWidgets('가입 화면에서 학교를 찾아 고른다', (t) async {
    final picked = <String>[kUnivGeneric];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, set) => SingleChildScrollView(
            child: TrackPicker(grades: picked, onChanged: () => set(() {}), keyPrefix: 'grade'),
          ),
        ),
      ),
    ));
    final field = find.descendant(of: find.byKey(const Key('grade-school')), matching: find.byType(TextField));
    await t.tap(field);
    await t.enterText(field, '없는학교이름');
    await t.pumpAndSettle();
    expect(find.text('목록에 없는 학교'), findsOneWidget);
    await t.enterText(field, '제주대학교');
    await t.pumpAndSettle();
    await t.tap(find.text('제주대').last);
    await t.pumpAndSettle();
    expect(picked, ['제주대']);
    expect(find.textContaining('제주대 맞춤 교재가 있으면'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
