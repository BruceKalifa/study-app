import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/services/live_sync.dart';

/// 서버를 옮겼을 때 저장된 옛 주소를 넘기는지, 실시간 연결이 로그인 토큰을 보내고 끊긴 까닭을 지키는지
void main() {
  test('저장된 옛 주소는 새 서버로, 직접 넣은 주소는 그대로', () {
    for (final old in ['https://pulinote-server.onrender.com', 'wss://pulinote-server.onrender.com/ws', ' https://pulinote-server.onrender.com/ ']) {
      expect(currentServer(old), kDefaultServer);
      expect(AppSettings.fromJson({'serverUrl': old}).serverUrl, kDefaultServer);
      expect(Account.fromJson({'server': old, 'token': 't', 'userId': 'u'})!.server, kDefaultServer);
    }
    for (final keep in ['', 'http://127.0.0.1:8080', kDefaultServer]) {
      expect(currentServer(keep), keep);
    }
    expect(LiveSync.normalizeUrl(kDefaultServer), '${kDefaultServer.replaceFirst('https', 'wss')}/ws?role=student');
  });

  test('실시간 연결: 토큰을 보내고, 다른 기기에 밀리거나 로그인이 끊기면 다시 붙지 않는다', () async {
    final hello = <Map<String, dynamic>>[];
    var closeWith = 4000;
    final srv = await HttpServer.bind('127.0.0.1', 0);
    srv.transform(WebSocketTransformer()).listen((ws) => ws.listen((d) {
          final m = jsonDecode(d as String) as Map<String, dynamic>;
          if (m['type'] != 'hello') return;
          hello.add(m);
          ws.close(closeWith);
        }));
    final live = LiveSync();
    final url = 'http://127.0.0.1:${srv.port}';
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 2600)); // 다시 붙는다면 2초 뒤
    live.configure(enabled: true, url: url, token: '');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(live.status.value, LiveStatus.off);
    expect(hello, isEmpty);

    live.configure(enabled: true, url: url, token: 'tok-1');
    await settle();
    expect(hello.map((m) => m['token']), ['tok-1']);
    expect(hello.single.containsKey('studentId'), isFalse);
    expect(live.status.value, LiveStatus.error);

    closeWith = 4401;
    live.configure(enabled: true, url: url, token: 'tok-2'); // 다시 로그인
    await settle();
    expect(hello.map((m) => m['token']), ['tok-1', 'tok-2']);

    closeWith = 1001; // 서버가 다시 켜지는 중 → 다시 붙는다
    live.reconnect();
    await settle();
    expect(hello.length, greaterThanOrEqualTo(4));
    live.dispose();
    await srv.close(force: true);
  });
}
