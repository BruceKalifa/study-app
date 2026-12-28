import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/services/auto_update.dart';
import 'package:study_app/services/updater.dart';

void main() {
  const u = AppUpdate(150, '', 'x');
  late List<int> scheduled;
  late int downloads;
  AutoUpdate make({AppUpdate? found = u, bool silent = true, bool metered = false, int tries = 0, Future<File> Function()? get}) =>
      AutoUpdate(
        check: () async => found,
        canSilent: () async => silent,
        metered: () async => metered,
        tries: (_) async => tries,
        schedule: (_, b) async => scheduled.add(b),
        download: (_) {
          downloads++;
          return get?.call() ?? Future.value(File('a.apk'));
        },
      );
  setUp(() {
    scheduled = [];
    downloads = 0;
    AutoUpdate.exams = 0;
  });

  test('조용히 받아 두고, 앱을 닫을 때만 설치를 맡긴다. 같은 버전은 한 번만 받는다', () async {
    final a = make();
    expect(await a.run(auto: true), isNull);
    expect(scheduled, isEmpty);
    a.background();
    expect(scheduled, [150]);
    a.foreground();
    await a.run(auto: true);
    expect(downloads, 1);
  });

  test('조용히 할 수 없으면 창으로 묻는다', () async {
    expect(await make().run(auto: false), u, reason: '설정에서 끔');
    expect(await make(silent: false).run(auto: true), u, reason: '안드로이드 11 이하·허용 전');
    expect(await make(metered: true).run(auto: true), u, reason: '데이터 연결');
    expect(await make(tries: 2).run(auto: true), u, reason: '두 번 해도 안 깔림');
    expect(downloads, 0);
    expect(await make(found: null).run(auto: true), isNull);
  });

  test('시험을 보는 중에는 자리를 비워도 설치하지 않는다', () async {
    final a = make();
    await a.run(auto: true);
    AutoUpdate.exams++;
    a.background();
    expect(scheduled, isEmpty);
    AutoUpdate.exams--;
    a.background();
    expect(scheduled, [150]);
  });

  test('받는 사이에 앱을 닫으면 다 받은 뒤 맡기고, 끊기면 다음에 다시 받는다', () async {
    final c = Completer<File>();
    final a = make(get: () => c.future);
    final r = a.run(auto: true);
    await pumpEventQueue();
    a.background();
    expect(scheduled, isEmpty);
    c.complete(File('a.apk'));
    await r;
    expect(scheduled, [150]);

    final b = make(get: () => Future.error(const HttpException('끊김')));
    expect(await b.run(auto: true), isNull);
    b.background();
    expect(scheduled, [150]);
    await b.run(auto: true);
    expect(downloads, 3);
  });

  test('자동 업데이트 설정은 처음에 켜져 있고, 끈 것은 남는다', () {
    expect(AppSettings.fromJson(const {}).autoUpdate, isTrue);
    expect(AppSettings.fromJson((AppSettings()..autoUpdate = false).toJson()).autoUpdate, isFalse);
  });
}
