import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/storage.dart';
import 'account_api.dart' show ApiError;
import 'updater.dart';

const String kAppVersion = '0.1';
String versionLabel(int build) => build > 0 ? '$kAppVersion (빌드 $build)' : kAppVersion;

/// 앱에서 난 오류 하나. 같은 오류가 되풀이되면 [n] 만 는다.
class ErrorEntry {
  ErrorEntry({required this.id, required this.message, required this.stack, required this.where, required this.build, required this.at, this.n = 1, this.profile = ''});
  final String id, message, stack, where;
  int build, n, at;

  /// 이 기기의 어느 프로필에서 났나. 다른 사람이 보낼 때 섞이지 않게 기기에만 적어 둔다 (보내지 않는다).
  final String profile;

  bool sameAs(ErrorEntry o) => message == o.message && stack == o.stack && build == o.build && profile == o.profile;

  /// 서버로 가는 것 전부.
  Map<String, Object?> toSend() =>
      {'id': id, 'message': message, 'stack': stack, 'where': where, 'version': versionLabel(build), 'build': build, 'n': n, 'at': at};

  Map<String, Object?> toJson() =>
      {'id': id, 'm': message, 's': stack, 'w': where, 'b': build, 'n': n, 'at': at, 'p': profile};

  static ErrorEntry? fromJson(Object? o) {
    if (o is! Map || o['id'] is! String || o['m'] is! String) return null;
    int i(Object? v, int d) => v is num ? v.toInt() : d;
    return ErrorEntry(
        id: o['id'] as String, message: o['m'] as String, stack: '${o['s'] ?? ''}', where: '${o['w'] ?? ''}',
        build: i(o['b'], 0), n: i(o['n'], 1), at: i(o['at'], 0), profile: '${o['p'] ?? ''}');
  }
}

/// 지금 어느 화면인가 — 오류와 신고에 화면 이름을 붙이려고 화면이 열리고 닫히는 것만 본다.
class ScreenTrace extends NavigatorObserver {
  final List<PageRoute<dynamic>> _pages = [];
  DateTime _popupClosed = DateTime(0);

  /// 막 닫히고 있는 창이 사라질 때까지 남은 시간 (화면 사진에 찍히지 않게).
  Duration get settling {
    final left = const Duration(milliseconds: 350) - DateTime.now().difference(_popupClosed);
    return left.isNegative ? Duration.zero : left;
  }

  static const _names = {
    'AppRoot': '첫 화면', 'WelcomeScreen': '로그인', 'OnboardingScreen': '학교와 목표', 'SolveScreen': '문제 풀기',
    'ResultScreen': '채점 결과', 'SolutionScreen': '해설', 'ConceptScreen': '개념', 'ConceptBookScreen': '교재 쪽',
    'SubjectBookScreen': '과목 책', 'WorkbookScreen': '교재', 'WorkbookStoreScreen': '교재 찾기', 'CourseScreen': '학교 코스',
    'SeriesScreen': '교재 묶음', 'SubjectScreen': '과목', 'ScratchScreen': '연습장', 'Lesson3dScreen': '3D 수업',
    'HistoryScreen': '푼 기록', 'AttemptDetailScreen': '푼 기록', 'WrongNoteScreen': '오답노트', 'StatsScreen': '분석',
    'PlannerScreen': '계획', 'QuestionsScreen': '질문', 'QuestionThreadScreen': '질문', 'AskTeacherScreen': '질문 쓰기',
    'HandwriteScreen': '필기로 답하기', 'CommunityScreen': '커뮤니티', 'PostScreen': '커뮤니티 글', 'WritePostScreen': '커뮤니티 글쓰기',
    'SubscriptionScreen': '구독', 'InviteScreen': '친구 초대', 'RedeemScreen': '초대 코드', 'TeacherStudentScreen': '학생 보기',
    'AnswerKeyScreen': '답안표', 'EditorScreen': '문항 편집', 'SettingsScreen': '설정', 'FeedbackScreen': '불편한 점 알리기',
    'MyFeedbackScreen': '내가 보낸 신고',
  };

  static String nameOf(Route<dynamic> r) {
    var raw = r.settings.name ?? '';
    // 이름 없이 여는 화면이 대부분이다. 화면을 만드는 함수의 모양 "(BuildContext) => SolveScreen" 에서 읽는다.
    if (raw.isEmpty && r is MaterialPageRoute) raw = '${r.builder.runtimeType}'.split('=> ').last;
    if (raw == '/') raw = 'AppRoot';
    return _names[raw] ?? (RegExp(r'^[A-Za-z0-9]{1,40}$').hasMatch(raw) && raw != 'Widget' ? raw : '');
  }

  String get current {
    for (final r in _pages.reversed) {
      final n = nameOf(r);
      if (n.isNotEmpty) return n;
    }
    return '';
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _pages.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) _popupClosed = DateTime.now();
    _pages.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _pages.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = _pages.indexWhere((r) => identical(r, oldRoute));
    if (i >= 0) _pages.removeAt(i);
    if (newRoute is PageRoute) _pages.insert(i < 0 ? _pages.length : i, newRoute);
  }
}

/// 최근 오류를 기기에만 적어 둔다. 보내는 일은 [FeedbackService] 가 하고, 사용자가 신고할 때나 스위치를 켰을 때만 보낸다.
///
/// 오류 글에는 쓰던 답이나 받은 자료가 섞일 수 있어서, 안전하다고 아는 종류만 글을 남기고 나머지는 종류 이름만 적는다.
class ErrorLog {
  static final ErrorLog instance = ErrorLog();

  static const maxEntries = 30;
  static const maxFrames = 12;
  static const _file = 'errors.json';

  final ScreenTrace screens = ScreenTrace();
  final List<ErrorEntry> entries = []; // 오래된 것부터

  /// 지금 프로필의 id, 그리고 글에서 지울 말 (이름·아이디·로그인 표).
  String Function() profileId = () => '';
  Iterable<String> Function() secrets = () => const [];

  Storage? _storage;
  int _build = 0;
  int get build => _build;
  Timer? _timer;
  bool _noting = false;
  final math.Random _rand = math.Random();

  /// 앱 전체의 오류를 받는다. 전에 있던 처리는 이어서 부른다.
  void install() {
    final flutterBefore = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.silent) note(d.exception, d.stack);
      flutterBefore?.call(d);
    };
    final platform = PlatformDispatcher.instance;
    final platformBefore = platform.onError;
    platform.onError = (e, s) {
      note(e, s);
      return platformBefore?.call(e, s) ?? false; // false: 원래 하던 대로 기록에도 찍힌다
    };
  }

  /// 저장해 둔 것을 읽고, 앱을 켜는 동안 난 오류와 합친다.
  Future<void> open(Storage storage) async {
    _build = await Updater.installedBuild();
    final old = <ErrorEntry>[];
    try {
      final raw = await storage.read(_file);
      if (raw != null) old.addAll([for (final j in jsonDecode(raw) as List) ErrorEntry.fromJson(j)].nonNulls);
    } catch (_) {}
    for (final e in entries) {
      if (e.build == 0) e.build = _build;
    }
    final now = [...entries];
    entries
      ..clear()
      ..addAll(old);
    now.forEach(_add);
    _storage = storage;
    if (now.isNotEmpty) _saveSoon();
  }

  void note(Object error, StackTrace? stack) {
    if (_noting) return; // 적다가 난 오류로 되돌이하지 않는다
    _noting = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      var who = '';
      var hide = const <String>[];
      try {
        who = profileId();
        hide = secrets().toList();
      } catch (_) {} // 앱을 켜는 중이라 아직 프로필이 없다
      _add(ErrorEntry(
          id: 'e_${now.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36).padLeft(6, '0')}',
          message: describe(error, hide: hide), stack: frames(stack), where: screens.current, build: _build, at: now, profile: who));
      _saveSoon();
    } catch (_) {
      // 오류를 적는 일이 앱을 멈추게 하지 않는다
    } finally {
      _noting = false;
    }
  }

  void _add(ErrorEntry e) {
    final i = entries.indexWhere(e.sameAs);
    if (i < 0) {
      entries.add(e);
      if (entries.length > maxEntries) entries.removeRange(0, entries.length - maxEntries);
    } else {
      final had = entries.removeAt(i);
      entries.add(had
        ..n = math.min(had.n + e.n, 99999)
        ..at = e.at);
    }
  }

  void _saveSoon() {
    if (_storage == null) return;
    _timer ??= Timer(const Duration(seconds: 2), save); // 화면을 그릴 때마다 나는 오류도 2초에 한 번만 적는다
  }

  Future<void> save() async {
    _timer?.cancel();
    _timer = null;
    await _storage?.write(_file, jsonEncode([for (final e in entries) e.toJson()]));
  }

  /// 신고에 붙일 것: 이 프로필에서 2주 안에 난 것 가운데 새것 10개.
  List<ErrorEntry> recent(String profile, {int max = 10}) {
    final after = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    final mine = [for (final e in entries.reversed) if (e.at > after && (e.profile == profile || e.profile.isEmpty)) e];
    return mine.take(max).toList();
  }

  // ------------------------------------------------------------ 개인 정보 빼기

  /// 오류를 한 줄로. 쓰던 글·답·주소가 들어갈 수 있는 종류는 종류 이름만 남긴다.
  static String describe(Object e, {Iterable<String> hide = const []}) {
    String first(Object x) => '$x'.trimLeft().split('\n').first;
    final text = switch (e) {
      ApiError() => 'ApiError ${e.status}',
      FormatException() => 'FormatException', // 읽던 글이 통째로 붙는다
      PlatformException() => 'PlatformException ${e.code}',
      SocketException() => 'SocketException ${e.osError?.errorCode ?? ''}'.trim(),
      RangeError() => first(e).replaceFirst(RegExp(r':\s*-?[\d.]+$'), ''), // 끝의 값
      ArgumentError() => 'ArgumentError ${e.name ?? ''}'.trim(),
      TypeError() || NoSuchMethodError() => first(e), // 따옴표 안이 종류 이름이라 남긴다
      FlutterError() => _unquote(first(e.message)),
      AssertionError() || StateError() || UnsupportedError() || ConcurrentModificationError() => _unquote(first(e)),
      StackOverflowError() || OutOfMemoryError() => first(e),
      _ => '${e.runtimeType}',
    };
    return scrub(text, hide: hide);
  }

  /// 따옴표 안의 글과 숫자를 뺀다 (숫자는 답일 수 있다).
  static String _unquote(String s) =>
      s.replaceAll(RegExp(r'"[^"]*"'), '"…"').replaceAll(RegExp(r"'[^']*'"), "'…'").replaceAll(RegExp(r'\d+([.,]\d+)*'), '#');

  static String scrub(String s, {Iterable<String> hide = const []}) {
    var t = s;
    for (final h in hide) {
      final w = h.trim();
      if (w.length >= 2) t = t.replaceAll(RegExp(RegExp.escape(w), caseSensitive: false), '…');
    }
    t = t
        .replaceAll(RegExp(r'\b\w+://\S+'), '…') // 주소
        .replaceAll(RegExp(r'\S+@\S+'), '…') // 메일
        .replaceAll(RegExp(r'([A-Za-z]:\\|/data/|/storage/|/home/|/Users/)\S*'), '…') // 파일 자리
        .replaceAll(RegExp(r'\d[\d \-]{7,}\d'), '…') // 전화번호
        .replaceAll(RegExp(r'(?=[A-Za-z_\-]*\d)[A-Za-z0-9_\-]{20,}'), '…') // 로그인 표·긴 번호
        .replaceAll(RegExp(r'[^\x20-\x7E…]+'), '…') // 한글: 이름이나 쓴 글일 수 있다
        .replaceAll(RegExp(r'…(\s*…)+'), '…')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t.length > 300 ? t.substring(0, 300) : t;
  }

  /// 코드의 어느 줄인지만. 이 PC·기기의 파일 자리나 그 밖의 글은 버린다.
  static String frames(StackTrace? stack) {
    if (stack == null) return '';
    final out = <String>[];
    for (final line in '$stack'.split('\n')) {
      final m = RegExp(r'^#\d+\s+(.{1,120}?) \(((?:package|dart):[^)\s]{1,120})\)$').firstMatch(line.trimRight());
      if (m == null) continue;
      out.add('#${out.length} ${m[1]} (${m[2]})');
      if (out.length == maxFrames) break;
    }
    return out.join('\n');
  }
}
