import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Result of an install session (Android PackageInstaller).
class InstallStatus {
  final int code;
  final String message;
  const InstallStatus(this.code, this.message);

  bool get success => code == 0;

  /// The user pressed 취소 in the system dialog.
  bool get cancelled => code == 3;

  /// What to tell the user.
  String get text => switch (code) {
        0 => '설치했어요',
        2 => '기기 설정이 설치를 막았어요 (자동 차단기 · 보안 설정을 확인해 주세요)',
        3 => '설치를 취소했어요',
        4 => '내려받은 파일이 깨졌어요 · 다시 받아 볼게요',
        5 => '지금 앱과 서명이 달라 덮어쓸 수 없어요 · 앱을 한 번 지우고 새로 설치해야 해요',
        6 => '저장 공간이 부족해요',
        7 => '이 기기와 맞지 않는 설치 파일이에요',
        _ => '설치하지 못했어요${message.isEmpty ? '' : ' ($message)'}',
      };
}

/// A newer build published by CI (version.json next to the APK in the "latest" release).
class AppUpdate {
  final int build;
  final String notes;
  final String apkUrl;
  const AppUpdate(this.build, this.notes, this.apkUrl);
}

/// In-app updates for the sideloaded Android app: check → download the APK → open the system installer.
/// Android always asks the user to confirm an install, and the first time asks to allow "이 출처의 앱 설치".
class Updater {
  Updater._();

  /// Turned off for the emulator smoke build (`--dart-define=AUTO_UPDATE=false`).
  static const bool enabled = bool.fromEnvironment('AUTO_UPDATE', defaultValue: true);
  static const String manifestUrl =
      'https://github.com/BruceKalifa/study-app/releases/download/latest/version.json';
  static const String _defaultApk = 'https://github.com/BruceKalifa/study-app/releases/download/latest/pulinote.apk';
  static const MethodChannel _ch = MethodChannel('pulinote/update');

  static bool get supported => Platform.isAndroid;

  static final StreamController<InstallStatus> _status = StreamController<InstallStatus>.broadcast();
  static bool _listening = false;

  /// Outcome of [install] (success arrives only if the app survives, i.e. rarely: the update restarts it).
  static Stream<InstallStatus> get statuses {
    if (!_listening) {
      _listening = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'installStatus') {
          final m = (call.arguments as Map?) ?? const {};
          _status.add(InstallStatus((m['status'] as num?)?.toInt() ?? 1, '${m['message'] ?? ''}'));
        }
        return null;
      });
    }
    return _status.stream;
  }

  static int? _installed;

  /// versionCode of the installed app (= CI build number).
  static Future<int> installedBuild() async {
    if (_installed != null) return _installed!;
    if (!supported) return 0;
    try {
      _installed = await _ch.invokeMethod<int>('versionCode') ?? 0;
    } catch (_) {
      _installed = 0;
    }
    return _installed!;
  }

  /// The newer build, or null (no update, offline, or not Android).
  static Future<AppUpdate?> check() async {
    if (!supported) return null;
    final installed = await installedBuild();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$manifestUrl?t=${DateTime.now().millisecondsSinceEpoch}');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(await res.transform(utf8.decoder).join());
      if (j is! Map) return null;
      final build = (j['build'] as num?)?.toInt() ?? 0;
      if (installed <= 0 || build <= installed) return null;
      return AppUpdate(build, '${j['notes'] ?? ''}', '${j['apk'] ?? _defaultApk}');
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads the APK into the cache folder (the installer reads it from there). Reports 0..1.
  /// [reuse]: 끝까지 받아 둔 파일이 있으면 다시 받지 않는다.
  static Future<File> download(AppUpdate u, {void Function(double progress)? onProgress, bool reuse = false}) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    await dir.create(recursive: true);
    final file = File('${dir.path}/pulinote-${u.build}.apk');
    if (reuse && await file.exists()) return file;
    final part = File('${file.path}.part');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(u.apkUrl)).timeout(const Duration(seconds: 15));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw HttpException('다운로드 실패 (${res.statusCode})');
      final total = res.contentLength;
      var got = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call(got / total);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw const HttpException('다운로드가 중간에 끊겼어요');
      if (await file.exists()) await file.delete();
      await part.rename(file.path);
      // older downloads are no longer needed
      for (final f in dir.listSync()) {
        if (f is File && f.path != file.path) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
      return file;
    } finally {
      client.close(force: true);
    }
  }

  /// Android 8+: has the user allowed this app to install apps?
  static Future<bool> canInstall() async {
    try {
      return await _ch.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 묻지 않고 설치할 수 있나 (안드로이드 12+, "이 출처의 앱 설치" 허용됨).
  static Future<bool> canSilent() async {
    try {
      return await _ch.invokeMethod<bool>('canSilent') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 데이터 요금이 드는 연결인가 (모르면 그렇다고 본다).
  static Future<bool> metered() async {
    try {
      return await _ch.invokeMethod<bool>('metered') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// [build] 를 조용히 설치해 본 횟수.
  static Future<int> quietTries(int build) async {
    try {
      return await _ch.invokeMethod<int>('quietTries', {'build': build}) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 앱을 닫은 지 10분이 지나면 [apk] 를 설치하도록 맡긴다. 앱을 다시 열면 저절로 취소된다.
  static Future<void> scheduleQuiet(File apk, int build) async {
    try {
      await _ch.invokeMethod<bool>('scheduleQuiet', {'path': apk.path, 'build': build});
    } catch (_) {}
  }

  static Future<void> openInstallSettings() async {
    try {
      await _ch.invokeMethod<void>('openInstallSettings');
    } catch (_) {}
  }

  /// Installs [apk] through a PackageInstaller session; the system asks the user to confirm and the
  /// outcome arrives on [statuses].
  static Future<bool> install(File apk) async {
    statuses; // start listening before the result can arrive
    try {
      return await _ch.invokeMethod<bool>('install', {'path': apk.path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Fallback: hand the file to the system installer screen (the old way).
  static Future<bool> installWithInstallerScreen(File apk) async {
    try {
      return await _ch.invokeMethod<bool>('installView', {'path': apk.path}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
