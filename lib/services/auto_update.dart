import 'dart:io';

import 'updater.dart';

/// 자동 업데이트: 와이파이에서 새 버전을 조용히 받아 두고, 앱을 쓰지 않을 때 설치한다.
/// 그럴 수 없는 기기(안드로이드 11 이하, 설치 허용 전)나 두 번 해도 안 깔린 버전은 예전처럼 창으로 묻는다.
class AutoUpdate {
  AutoUpdate({
    this.check = Updater.check,
    this.canSilent = Updater.canSilent,
    this.metered = Updater.metered,
    this.tries = Updater.quietTries,
    this.schedule = Updater.scheduleQuiet,
    Future<File> Function(AppUpdate u)? download,
  }) : download = download ?? ((u) => Updater.download(u, reuse: true));

  final Future<AppUpdate?> Function() check;
  final Future<bool> Function() canSilent;
  final Future<bool> Function() metered;
  final Future<int> Function(int build) tries;
  final Future<void> Function(File apk, int build) schedule;
  final Future<File> Function(AppUpdate u) download;

  /// 열려 있는 시험 화면 수. 시험을 보는 중에는 자리를 비워도 설치하지 않는다.
  static int exams = 0;

  (File, int)? _ready;
  bool _away = false, _downloading = false;

  /// 새 버전을 찾아 조용히 처리한다. 사용자에게 창으로 물어야 하면 그 버전을 돌려준다.
  Future<AppUpdate?> run({required bool auto}) async {
    final u = await check();
    if (u == null) return null;
    if (!auto || !await canSilent() || await tries(u.build) >= 2 || await metered()) {
      _ready = null;
      return u;
    }
    if (_downloading || _ready?.$2 == u.build) return null;
    _downloading = true;
    try {
      _ready = (await download(u), u.build);
      if (_away) background(); // 받는 사이에 앱을 닫았다
    } catch (_) {
      // 끊기면 다음에 앱을 열 때 다시 받는다
    } finally {
      _downloading = false;
    }
    return null;
  }

  void background() {
    _away = true;
    final r = _ready;
    if (r != null && exams == 0) schedule(r.$1, r.$2);
  }

  /// 맡겨 둔 설치는 안드로이드 쪽이 화면이 다시 보일 때 취소한다 (MainActivity.onStart).
  void foreground() => _away = false;
}
