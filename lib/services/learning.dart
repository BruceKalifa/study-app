import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app/app_state.dart';
import '../app/records.dart';
import '../core/problem.dart';
import '../core/problem_bank.dart';
import '../ink/ink_model.dart';
import 'account_api.dart';
import 'error_log.dart';

/// 답칸 필기를 처음 읽은 것. [strokes] 는 답칸 왼쪽 위가 (0, 0) 인 좌표.
class AnswerRead {
  const AnswerRead({required this.sig, required this.strokes, required this.width, required this.height, required this.cands});

  /// 어느 획들을 읽었나 (획 id 를 이은 것).
  final String sig;
  final List<InkStroke> strokes;
  final double width, height;
  final List<String> cands;

  /// 낸 답이 어떻게 정해졌나: 읽은 그대로 · 후보에서 고름 · 직접 고침.
  String howOf(String answer) {
    final at = cands.indexOf(answer);
    return at == 0 ? 'kept' : (at > 0 ? 'picked' : 'typed');
  }
}

/// "AI 학습에 활용" 을 켠 학생이 단답형을 채점할 때, 앱이 처음 읽은 답과 낸 답을 짝지어 남긴다 (docs/learning-api.md).
///
/// 기기에 한 건에 파일 하나로 줄 세워 두었다가 작은 묶음으로 보낸다. 켜지 않았거나, 선생님이거나, 로그인하지 않았으면 아무것도 남기지 않는다.
/// 채점과 화면은 이것을 기다리지 않고, 여기서 난 오류는 밖으로 나가지 않는다.
class LearningService {
  LearningService(this.app);

  static final Expando<LearningService> _all = Expando();
  static LearningService of(AppState app) => _all[app] ??= LearningService(app);

  final AppState app;
  static const maxWaiting = 300;
  static const batch = 10;

  /// 서버가 받는 크기 (server/learning.js). 넘는 것은 남기지 않는다.
  static const maxStrokes = 60, maxPoints = 6000;

  Timer? _timer;
  Future<void> _chain = Future.value();
  final Map<String, List<String>> _files = {}; // 프로필 → 보낼 파일 이름 (오래된 것부터)

  String _dir(String profile) => 'profiles/$profile/learning';

  Future<List<String>> _list(String profile) async =>
      _files[profile] ??= (await app.storage.list(_dir(profile))).where((f) => f.endsWith('.json')).toList()..sort();

  /// 차례대로 하나씩: 남기기 · 보내기 · 지우기가 엇갈리지 않는다.
  Future<void> _run(Future<void> Function() job) => _chain = _chain.then((_) => job()).catchError((Object e) {
        debugPrint('learning: ${e.runtimeType}');
      });

  /// 채점한 단답형 하나. [read] 는 이 답이 나온 필기를 처음 읽은 것.
  Future<void> add(Problem p, Attempt a, AnswerRead read) {
    final me = app.account;
    if (app.learningOn != true || me == null || p.subjectId == ProblemBank.customSubjectId) return Future.value();
    if (read.strokes.isEmpty || read.strokes.length > maxStrokes) return Future.value();
    if (read.strokes.fold(0, (n, s) => n + s.points.length) > maxPoints) return Future.value();
    final profile = app.profile.id;
    return _run(() async {
      if (app.learningOn != true || app.account?.userId != me.userId || app.profile.id != profile) return;
      final first = read.strokes.map((s) => s.startedAt).reduce((x, y) => x < y ? x : y);
      final item = {
        'id': a.id, 'at': a.at, 'pid': p.id, 'sub': p.subjectId, 'unit': p.unit, 'topic': p.topic, 'mode': a.mode,
        'box': [_r(read.width), _r(read.height)],
        'strokes': [
          for (final s in read.strokes) {'at': s.startedAt - first, 'points': [for (final q in s.points) q.toJson()]}
        ],
        'cands': read.cands,
        'answer': a.answer,
        'how': read.howOf(a.answer),
        'ok': a.correct,
        'build': ErrorLog.instance.build,
      };
      final files = await _list(profile);
      final name = '${a.at}_${a.id}.json';
      await app.storage.write('${_dir(profile)}/$name', jsonEncode({'by': me.userId, 'item': item}));
      files.add(name);
      while (files.length > maxWaiting) {
        await app.storage.delete('${_dir(profile)}/${files.removeAt(0)}');
      }
    });
  }

  static double _r(double v) => (v * 10).roundToDouble() / 10;

  /// 앱이 켜져 있는 동안 줄 세워 둔 것을 보낸다.
  void start() {
    _timer ??= Timer.periodic(const Duration(minutes: 2), (_) => unawaited(flush()));
    unawaited(flush());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> flush() => _run(_flush);

  Future<void> _flush() async {
    final me = app.account;
    if (me == null || app.learningOn == null) return;
    final profile = app.profile.id;
    final files = await _list(profile);
    if (files.isEmpty) return;
    // 다른 기기에서 껐을 수 있다: 보내기 직전에 서버의 동의 상태를 다시 본다. 확인하지 못하면 보내지 않는다
    if (!await app.refreshMe()) return;
    bool same() => app.profile.id == profile && app.account?.userId == me.userId;
    while (files.isNotEmpty && same()) {
      if (app.learningOn == false) return _wipe(profile);
      if (app.learningOn == null) return;
      final part = files.take(batch).toList();
      final items = <Object?>[];
      for (final f in part) {
        final raw = await app.storage.read('${_dir(profile)}/$f');
        try {
          final j = raw == null ? null : jsonDecode(raw) as Map;
          if (j?['by'] == me.userId) items.add(j!['item']);
        } catch (_) {} // 깨진 파일은 보내지 않고 지운다
      }
      if (!same()) return;
      try {
        if (items.isNotEmpty) await app.accountApi(me).sendLearning(items);
      } on ApiError catch (e) {
        if (e.status == 403) {
          if (await app.refreshMe() && same() && app.learningOn == false) await _wipe(profile);
          return;
        }
        if (e.status != 400 && e.status != 413) return; // 나머지(인터넷·서버·횟수 제한)는 두었다가 다음에
      }
      for (final f in part) {
        files.remove(f);
        await app.storage.delete('${_dir(profile)}/$f');
      }
    }
  }

  Future<void> _wipe(String profile) async {
    _files[profile] = [];
    await app.storage.deleteDir(_dir(profile));
  }

  /// 아직 안 보낸 것을 지운다 (동의를 거두거나 기록을 초기화할 때).
  Future<void> clear() {
    final profile = app.profile.id;
    return _run(() => _wipe(profile));
  }

  /// 동의를 켜거나 거둔다. 거두면 서버가 모아 둔 것을 지우고, 이 기기에 안 보낸 것도 지운다. 못 하면 [ApiError].
  Future<void> set(bool on) async {
    await app.setLearning(on);
    if (!on) await clear();
  }
}
