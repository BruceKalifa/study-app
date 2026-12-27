import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app/app_state.dart';
import 'account_api.dart';
import 'error_log.dart';

enum FeedbackKind {
  broken('안 돼요'),
  annoying('불편해요'),
  wish('이랬으면 좋겠어요'),
  book('교재 내용이 틀려요');

  const FeedbackKind(this.label);
  final String label;
  static FeedbackKind of(Object? id) => values.firstWhere((k) => k.name == id, orElse: () => broken);
}

/// 신고에 저절로 붙는 정보. 화면에 보여 주는 [lines] 와 서버로 가는 [toJson] 이 여기 한 곳에 있다 — 하나를 늘리면 둘 다 고친다.
class FeedbackInfo {
  const FeedbackInfo({required this.build, required this.device, required this.size, this.where = '', this.problemId = ''});
  final int build;
  final String device, size, where, problemId;

  static String get thisDevice => '${Platform.isAndroid ? '안드로이드' : Platform.operatingSystem} ${Platform.operatingSystemVersion}';

  List<(String, String)> get lines => [
        ('앱 버전', versionLabel(build)),
        ('기기', device),
        if (size.isNotEmpty) ('화면 크기', size),
        if (where.isNotEmpty) ('보던 화면', where),
        if (problemId.isNotEmpty) ('문제 번호', problemId),
      ];

  Map<String, Object?> toJson() => {
        'version': versionLabel(build),
        'build': build,
        'device': device,
        if (size.isNotEmpty) 'size': size,
        if (where.isNotEmpty) 'where': where,
        if (problemId.isNotEmpty) 'problemId': problemId,
      };
}

class FeedbackReply {
  const FeedbackReply(this.text, this.at);
  final String text;
  final int at;
}

/// 내가 보낸 신고 하나. 아직 못 보낸 것도 같은 모양으로 보여 준다.
class FeedbackReport {
  const FeedbackReport(
      {required this.id, required this.kind, required this.text, required this.at, this.status = 'waiting', this.photo = false, this.replies = const [], this.refused = ''});
  final String id, text;
  final FeedbackKind kind;
  final int at;

  /// waiting(아직 못 보냄) · open · fixing · done
  final String status;
  final bool photo;
  final List<FeedbackReply> replies;

  /// 서버가 받지 않은 까닭 (다시 보내도 안 되는 것).
  final String refused;

  bool get waiting => status == 'waiting';
  String get statusLabel => switch (status) {
        'waiting' => refused.isEmpty ? '보내기 전' : '못 보냄',
        'fixing' => '고치는 중',
        'done' => '고쳤어요',
        _ => '접수',
      };

  static FeedbackReport? fromServer(Object? o) {
    if (o is! Map || o['id'] is! String) return null;
    int i(Object? v) => v is num ? v.toInt() : 0;
    return FeedbackReport(
      id: o['id'] as String,
      kind: FeedbackKind.of(o['kind']),
      text: '${o['text'] ?? ''}',
      at: i(o['at']),
      status: const {'open', 'fixing', 'done'}.contains(o['status']) ? o['status'] as String : 'open',
      photo: o['photo'] == true,
      replies: [
        for (final r in (o['replies'] is List ? o['replies'] as List : const []))
          if (r is Map) FeedbackReply('${r['text'] ?? ''}', i(r['at']))
      ],
    );
  }

  Map<String, Object?> toJson() => {
        'id': id, 'kind': kind.name, 'text': text, 'at': at, 'status': status, 'photo': photo,
        'replies': [for (final r in replies) {'text': r.text, 'at': r.at}],
      };
}

enum SendState { sent, waiting, refused }

class SendResult {
  const SendResult(this.state, {this.message = '', this.photoDropped = false});
  final SendState state;
  final String message;
  final bool photoDropped;
}

/// 한 프로필의 신고함 (profiles/아이디/feedback.json). 프로필을 지우면 함께 지워진다.
class _Box {
  _Box(this.profile);
  final String profile;
  final List<Map<String, dynamic>> waiting = []; // 보낼 신고 (사진은 따로)
  List<FeedbackReport> sent = [];
  String owner = ''; // sent 를 받은 계정
  int seenAt = 0;
  bool auto = false; // 오류 기록 자동으로 보내기 — 기본은 꺼짐
  int autoSince = 0;
  final Map<String, int> errorsSent = {}; // 오류 id → 보낸 횟수
  DateTime? errorsAt;

  String get file => 'profiles/$profile/feedback.json';
  String photoFile(String id) => 'profiles/$profile/feedback_photos/$id.txt';

  void load(String? raw) {
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map;
      waiting.addAll([for (final w in (j['waiting'] as List? ?? const [])) (w as Map).cast<String, dynamic>()]);
      sent = [for (final r in (j['sent'] as List? ?? const [])) FeedbackReport.fromServer(r)].nonNulls.toList();
      owner = '${j['owner'] ?? ''}';
      seenAt = (j['seen'] as num?)?.toInt() ?? 0;
      auto = j['auto'] == true;
      autoSince = (j['autoSince'] as num?)?.toInt() ?? 0;
      for (final e in (j['errors'] as Map? ?? const {}).entries) {
        errorsSent['${e.key}'] = (e.value as num).toInt();
      }
    } catch (e) {
      debugPrint('feedback.json broken');
    }
  }

  String dump() => jsonEncode({
        'waiting': waiting, 'sent': [for (final r in sent) r.toJson()], 'owner': owner, 'seen': seenAt, 'auto': auto, 'autoSince': autoSince, 'errors': errorsSent,
      });
}

/// 불편한 점 보내기 (docs/feedback-api.md).
///
/// 먼저 기기에 적고 보낸다. 인터넷이 없으면 남겨 두었다가 [start] 뒤로 저절로 다시 보낸다.
/// 신고 id 는 기기에서 정하고 다시 보낼 때도 같은 것을 써서, 서버가 두 번 받지 않는다.
class FeedbackService extends ChangeNotifier {
  FeedbackService(this.app, {ErrorLog? log}) : log = log ?? ErrorLog.instance;

  static final Expando<FeedbackService> _all = Expando();
  static FeedbackService of(AppState app) => _all[app] ??= FeedbackService(app);

  final AppState app;
  final ErrorLog log;
  static const maxWaiting = 20;
  static const maxText = 2000;

  final Map<String, Future<_Box>> _boxes = {};
  _Box? _shown;
  Timer? _timer;
  Future<void> _chain = Future.value();
  final math.Random _rand = math.Random();

  bool get canSend => app.account != null;
  _Box? get _now => _shown?.profile == app.profile.id ? _shown : null;

  /// 못 보낸 것 먼저, 그다음 새것부터.
  List<FeedbackReport> get reports {
    final b = _now;
    final me = app.account?.userId;
    if (b == null || me == null) return const [];
    return [
      for (final w in b.waiting.reversed)
        if (w['by'] == me)
        FeedbackReport(
            id: '${w['id']}', kind: FeedbackKind.of(w['kind']), text: '${w['text']}', at: (w['at'] as num).toInt(),
            photo: w['hasPhoto'] == true, refused: '${w['refused'] ?? ''}'),
      if (b.owner == me) ...b.sent,
    ];
  }

  bool get autoErrors => _now?.auto ?? false;
  bool get hasNewReply => _now?.owner == app.account?.userId && _now!.sent.any((r) => r.replies.any((x) => x.at > _now!.seenAt));

  Future<_Box> _box() {
    final id = app.profile.id;
    return _boxes.putIfAbsent(id, () async => _Box(id)..load(await app.storage.read('profiles/$id/feedback.json')));
  }

  Future<void> _save(_Box b) async {
    // 그사이 지운 프로필의 폴더를 되살리지 않는다
    if (app.profiles.any((p) => p.id == b.profile)) await app.storage.write(b.file, b.dump());
    if (b.profile == app.profile.id) _shown = b;
    notifyListeners();
  }

  /// 신고함을 읽어 둔다 (설정·신고 화면을 열 때).
  Future<void> load() async {
    final b = await _box();
    if (b.profile != app.profile.id || identical(_shown, b)) return;
    _shown = b;
    notifyListeners();
  }

  /// 앱이 켜져 있는 동안: 못 보낸 신고를 다시 보내고, 답장이 왔는지 본다.
  void start() {
    _timer ??= Timer.periodic(const Duration(minutes: 2), (_) => unawaited(flush()));
    unawaited(resume());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> resume() async {
    await flush();
    if ((await _box()).sent.any((r) => r.status != 'done')) await refresh();
  }

  // ------------------------------------------------------------ 보내기
  Future<SendResult> submit({
    required FeedbackKind kind,
    required String text,
    required FeedbackInfo info,
    List<ErrorEntry> errors = const [],
    Uint8List? photo,
  }) async {
    final a = app.account;
    if (a == null) return const SendResult(SendState.refused, message: '로그인하면 보낼 수 있어요');
    final b = await _box();
    if (b.waiting.length >= maxWaiting) {
      return const SendResult(SendState.refused, message: '아직 못 보낸 신고가 많아요. 인터넷에 연결한 뒤 다시 보내 주세요');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = 'r_${now.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36).padLeft(6, '0')}${_rand.nextInt(1 << 30).toRadixString(36).padLeft(6, '0')}';
    if (photo != null) await app.storage.write(b.photoFile(id), base64Encode(photo));
    b.waiting.add({
      'id': id, 'by': a.userId, 'kind': kind.name, 'text': text.trim(), 'at': now, 'info': info.toJson(),
      if (errors.isNotEmpty) 'errors': [for (final e in errors) e.toSend()],
      if (photo != null) 'hasPhoto': true,
    });
    await _save(b);
    final results = await _flush();
    return results[id] ?? const SendResult(SendState.waiting);
  }

  /// 못 보낸 신고와 (켜 두었으면) 오류 기록을 보낸다.
  Future<void> flush() => _flush();

  Future<Map<String, SendResult>> _flush() {
    final job = _chain.then((_) => _run());
    _chain = job.then((_) {}, onError: (Object _) {});
    return job;
  }

  Future<Map<String, SendResult>> _run() async {
    final out = <String, SendResult>{};
    final a = app.account;
    if (a == null) return out;
    final b = await _box();
    bool same() => app.profile.id == b.profile && app.account?.userId == a.userId;
    if (!same()) return out;
    final api = app.accountApi(a);
    for (final w in [...b.waiting]) {
      if ('${w['refused'] ?? ''}'.isNotEmpty || w['by'] != a.userId || !same()) continue;
      final id = '${w['id']}';
      try {
        final photo = w['hasPhoto'] == true ? await app.storage.read(b.photoFile(id)) : null;
        final r = await api.sendFeedback({
          for (final k in const ['id', 'kind', 'text', 'at', 'info', 'errors'])
            if (w[k] != null) k: w[k],
          if (photo != null) 'photo': photo,
        });
        b.waiting.remove(w);
        final got = FeedbackReport.fromServer(r['report']);
        if (got != null) {
          b.sent = [got, if (b.owner == a.userId) ...b.sent.where((x) => x.id != got.id)];
          b.owner = a.userId;
        }
        for (final e in (w['errors'] as List? ?? const [])) {
          _markSent(b, '${(e as Map)['id']}', (e['n'] as num).toInt());
        }
        await app.storage.delete(b.photoFile(id));
        await _save(b);
        out[id] = SendResult(SendState.sent, photoDropped: r['photoDropped'] == true);
      } on ApiError catch (e) {
        // 내용이 잘못됐거나 너무 큰 것만 다시 보내지 않는다. 나머지(인터넷·서버·횟수 제한·로그인)는 남겨 두고 나중에.
        if (e.status == 400 || e.status == 413) {
          w['refused'] = e.message;
          await _save(b);
          out[id] = SendResult(SendState.refused, message: e.message);
          continue;
        }
        break;
      } catch (_) {
        break;
      }
    }
    if (b.auto && same()) await _sendErrors(b, api);
    return out;
  }

  void _markSent(_Box b, String id, int n) {
    b.errorsSent[id] = math.max(b.errorsSent[id] ?? 0, n);
    final known = {for (final e in log.entries) e.id};
    b.errorsSent.removeWhere((k, _) => !known.contains(k));
  }

  Future<void> _sendErrors(_Box b, AccountApi api) async {
    final last = b.errorsAt;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
    // 이 프로필에서, 스위치를 켠 뒤에 난 것만
    final fresh = [
      for (final e in log.entries)
        if (e.profile == b.profile && e.at >= b.autoSince && e.n > (b.errorsSent[e.id] ?? 0)) e
    ];
    if (fresh.isEmpty) return;
    b.errorsAt = DateTime.now();
    final sent = [for (final e in fresh) (e.id, e.n)];
    try {
      final info = FeedbackInfo(build: log.build, device: FeedbackInfo.thisDevice, size: '');
      await api.sendErrors({'info': info.toJson(), 'errors': [for (final e in fresh) e.toSend()]});
      for (final (id, n) in sent) {
        _markSent(b, id, n);
      }
      await _save(b);
    } catch (_) {} // 다음에 다시
  }

  Future<void> setAutoErrors(bool on) async {
    final b = await _box();
    b.auto = on;
    if (on) b.autoSince = DateTime.now().millisecondsSinceEpoch;
    await _save(b);
  }

  /// 못 보낸 신고를 보내지 않고 지운다.
  Future<void> discard(String id) async {
    final b = await _box();
    b.waiting.removeWhere((w) => w['id'] == id);
    await app.storage.delete(b.photoFile(id));
    await _save(b);
  }

  // ------------------------------------------------------------ 답장
  /// 서버에서 상태와 답장을 받는다. 못 받으면 까닭을 돌려준다 (null = 잘 받음).
  Future<String?> refresh() async {
    final a = app.account;
    if (a == null) return '로그인하면 볼 수 있어요';
    final b = await _box();
    try {
      final list = await app.accountApi(a).myFeedback();
      if (app.account?.userId != a.userId || app.profile.id != b.profile) return null;
      b.sent = [for (final r in list) FeedbackReport.fromServer(r)].nonNulls.toList();
      b.owner = a.userId;
      await _save(b);
      return null;
    } on ApiError catch (e) {
      return e.message;
    } catch (_) {
      return '지금은 불러올 수 없어요';
    }
  }

  Future<void> markSeen() async {
    final b = await _box();
    final last = [for (final r in b.sent) for (final x in r.replies) x.at].fold(0, math.max);
    if (last <= b.seenAt) return;
    b.seenAt = last;
    await _save(b);
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
