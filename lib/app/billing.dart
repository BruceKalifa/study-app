import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/problem.dart';
import '../core/problem_bank.dart';
import '../services/account_api.dart';
import '../services/billing_api.dart';
import '../services/content_import.dart';
import '../services/store_purchase.dart';
import '../services/text_share.dart';
import 'purchases.dart';
import 'storage.dart';

/// 교재가 잠긴 까닭 (안내 글을 고를 때 쓴다).
enum LockReason {
  /// 이용권이 없거나 끝났다.
  noPlan,

  /// 오래 인터넷에 연결하지 않았거나 기기 시계가 뒤로 갔다 — 한 번 연결하면 풀린다.
  needsOnline,
}

/// 잠긴 교재 한 권 — 목록에 자물쇠로만 보인다. 문제나 개념은 들어 있지 않다.
class LockedBook {
  /// 아직 받지 않은 교재면 null.
  final Workbook? workbook;
  final String title, subjectId, subjectName;

  /// 이 교재에 든 모든 과목 id (모르면 빈 목록).
  final List<String> subjects;
  const LockedBook(
      {this.workbook, required this.title, required this.subjectId, required this.subjectName, this.subjects = const []});
}

/// 구독 권한과 교재 잠금.
///
/// 잠금은 한 곳에서만 한다: 권한이 없는 교재는 [openBank] 가 문제 은행에 아예 넣지 않는다.
/// 앱의 모든 화면은 문제 은행에서 교재를 꺼내므로, 어느 길로 들어가도 열 것이 없다.
/// 학생의 기록·필기·담아 둔 목록은 건드리지 않아서 권한이 생기면 그대로 돌아온다.
class Billing extends ChangeNotifier {
  Billing({
    required this.storage,
    StoreFront? store,
    this.share = const TextShare(),
    BillingApi Function(Account a)? api,
    int Function()? clock,
  })  : _apiOf = api ?? BillingApi.of,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    purchases = Purchases(this, store ?? StoreFront.platform());
  }

  final Storage storage;
  final TextShare share;
  final BillingApi Function(Account a) _apiOf;
  final int Function() _clock;
  late final Purchases purchases;

  /// 권한이 바뀌면 부른다. `lock` 이 true 면 열리거나 잠긴 교재가 달라졌다는 뜻.
  void Function(bool lock)? onChanged;

  /// 열려 있던 교재가 잠기면 1씩 는다 — 열어 둔 교재 화면을 닫는 신호 (main.dart).
  final ValueNotifier<int> closeSignal = ValueNotifier(0);
  bool _closeLater = false;

  Account? _account;
  String _dir = '';
  int _gen = 0;

  Entitlement? _ent;

  /// 서버가 아직 구독을 모른다 → 지금까지처럼 모두 연다.
  bool _legacy = false;
  int _serverNow = 0, _deviceAt = 0;
  int _seen = 0, _deviceSeen = 0, _savedSeen = 0;
  int _triedAt = 0;
  Stopwatch? _since;
  bool _offline = false;

  bool _allOpen = true;
  Set<String> _open = const {};
  LockReason _reason = LockReason.noPlan;

  /// 요금제와 상관없이 보는 교재 (선생님이 콕 집어 준 것) 의 교재 파일 id.
  Set<String> _granted = {};
  List<LockedBook> _notDownloaded = const [];
  List<LockedBook> _lockedHere = const [];
  int _freeNoticed = 0;
  String _couponNoticed = '';

  Entitlement? get entitlement => _ent;
  Account? get account => _account;
  int get generation => _gen;
  String get dir => _dir;
  int now() => _clock();
  BillingApi? get api => _account == null ? null : _apiOf(_account!);

  /// 구독·초대 화면을 보여 줄지 (서버가 구독을 알고, 학생 계정일 때).
  bool get visible => _account != null && !_account!.isTeacher && _ent != null;
  bool get enforced => visible && !_legacy;
  LockReason get lockReason => _reason;
  bool get offline => _offline;

  List<LockedBook> get lockedBooks => [
        ..._lockedHere,
        for (final b in _notDownloaded)
          if (!allowsAll(b.subjects)) b,
      ];
  bool get hasLocks => enforced && !_allOpen;

  bool allows(String subjectId) => !enforced || _allOpen || _open.contains(subjectId);

  /// 교재 한 권: 과목이 섞여 있으면 모두 열려 있어야 하고, 과목을 모르면 전 과목 이용자만 (서버와 같은 규칙).
  bool allowsAll(Iterable<String> ids) => !enforced || _allOpen || (ids.isNotEmpty && ids.every(_open.contains));
  bool isLockedWorkbook(String id) => lockedTitle(id) != null;
  String? lockedTitle(String id) => _lockedHere.where((b) => b.workbook?.id == id).firstOrNull?.title;

  // ------------------------------------------------------------ 저장·불러오기

  /// 프로필이 정해지거나 바뀔 때. 문제 은행을 만들기 전에 불러야 한다.
  Future<void> load(Account? account, String dir) async {
    _gen++;
    _account = account;
    _dir = dir;
    _ent = null;
    _legacy = false;
    _serverNow = _deviceAt = _seen = _deviceSeen = _savedSeen = _triedAt = 0;
    _since = null;
    _offline = false;
    _granted = {};
    _notDownloaded = const [];
    _lockedHere = const [];
    _freeNoticed = 0;
    _couponNoticed = '';
    _closeLater = false;
    if (account != null && !account.isTeacher) {
      final raw = await storage.read('$dir/entitlement.json');
      if (raw != null) {
        try {
          final j = jsonDecode(raw) as Map<String, dynamic>;
          int n(String k) => (j[k] as num?)?.toInt() ?? 0;
          if (j['ent'] is Map) _ent = Entitlement.fromJson((j['ent'] as Map).cast<String, dynamic>());
          _serverNow = n('serverNow');
          _deviceAt = n('deviceAt');
          _seen = _savedSeen = n('seen');
          _deviceSeen = n('deviceSeen');
          _freeNoticed = n('freeNoticed');
          _couponNoticed = '${j['couponNoticed'] ?? ''}';
          _granted = {for (final x in (j['granted'] as List? ?? const [])) '$x'};
          _notDownloaded = [
            for (final x in (j['locked'] as List? ?? const []))
              LockedBook(title: '${x['title']}', subjectId: '${x['subjectId']}', subjectName: '${x['subject']}', subjects: [for (final s in (x['subjects'] as List? ?? const [])) '$s']),
          ];
        } catch (e) {
          debugPrint('entitlement.json: $e');
        }
      }
    }
    _compute();
    // 본 시각을 바로 적어 둔다 — 그래야 다음에 시계를 뒤로 돌려도 안다
    if (_seen > _savedSeen) await _save();
    await purchases.load();
  }

  Future<void> _save() async {
    if (_account == null || _dir.isEmpty) return;
    _savedSeen = _seen;
    await storage.write(
        '$_dir/entitlement.json',
        jsonEncode({
          if (_ent != null) 'ent': _ent!.raw,
          'serverNow': _serverNow,
          'deviceAt': _deviceAt,
          'seen': _seen,
          'deviceSeen': _deviceSeen,
          'freeNoticed': _freeNoticed,
          'couponNoticed': _couponNoticed,
          'granted': _granted.toList(),
          'locked': [
            for (final b in _notDownloaded) {'title': b.title, 'subjectId': b.subjectId, 'subject': b.subjectName, 'subjects': b.subjects}
          ],
        }));
  }

  // ------------------------------------------------------------ 시각

  /// 지난번에 본 것보다 기기 시계가 뒤로 가 있다 (10분까지는 봐준다).
  bool get _clockBack => _clock() < _deviceSeen - 10 * 60 * 1000;

  /// 지금 서버 시각 어림. 한 번 본 시각보다 앞으로는 절대 돌아가지 않는다.
  int get serverTime {
    var t = _seen;
    if (!_clockBack) t = math.max(t, _clock() + _serverNow - _deviceAt);
    final s = _since;
    if (s != null) t = math.max(t, _serverNow + s.elapsedMilliseconds);
    return t;
  }

  // ------------------------------------------------------------ 권한 셈

  void _compute() {
    final e = _ent;
    _reason = LockReason.noPlan;
    if (!enforced || e == null) {
      _allOpen = true;
      _open = const {};
      return;
    }
    _allOpen = false;
    _open = const {};
    final back = _clockBack;
    final t = serverTime;
    _seen = t;
    if (!back) _deviceSeen = math.max(_deviceSeen, _clock());
    // 방금 서버에 물어본 동안에는 offlineUntil 이 짧게 와도 바로 잠그지 않는다
    final offlineUntil = math.max(e.offlineUntil, _serverNow + 15 * 60 * 1000);
    final has = e.all || e.subjectIds.isNotEmpty;
    if (has && (back || t > offlineUntil)) {
      _reason = LockReason.needsOnline;
      return;
    }
    if (e.until != null && t >= e.until!) {
      _reason = _offline ? LockReason.needsOnline : LockReason.noPlan;
      return;
    }
    _allOpen = e.all;
    _open = e.subjectIds;
  }

  /// 권한을 다시 셈하고, 달라졌으면 알린다.
  /// [quiet]: 달라진 게 없으면 화면을 다시 그리지 않는다. [close]: 잠긴 교재 화면을 지금 닫는다.
  void _evaluate({bool quiet = false, bool close = false}) {
    final wasAll = _allOpen, was = _open, reason = _reason;
    _compute();
    final same = wasAll == _allOpen && setEquals(was, _open);
    final shrunk = !_allOpen && (wasAll || was.any((s) => !_open.contains(s)));
    if (_seen - _savedSeen > 5 * 60 * 1000) unawaited(_save());
    if (same && reason == _reason && quiet) return;
    if (shrunk) {
      if (close) {
        closeSignal.value++;
      } else {
        _closeLater = true; // 풀고 있는 문제는 끝낼 수 있게, 다음에 앱으로 돌아올 때 닫는다
      }
    }
    onChanged?.call(!same);
    notifyListeners();
  }

  /// 서버가 새로 알려 준 권한 (결제·과목 고르기·초대권 사용의 답도 같은 모양이다).
  Future<void> apply(Entitlement e, {bool close = false}) async {
    _ent = e;
    _legacy = false;
    _offline = false;
    _deviceAt = _deviceSeen = _clock();
    _serverNow = e.now > 0 ? e.now : _deviceAt;
    _seen = _serverNow;
    _since = Stopwatch()..start();
    _evaluate(close: close);
    await _save();
  }

  Future<void>? _refreshing;
  int _refreshGen = -1;

  /// 서버에 권한을 물어본다. 못 받으면 저장된 권한으로 둔다.
  /// [close]: 앱을 켜거나 돌아왔을 때 — 그사이 잠긴 교재가 열려 있으면 닫는다.
  Future<void> refresh({bool close = false}) {
    if (_account == null || _account!.isTeacher) return Future.value();
    if (_refreshing != null && _refreshGen == _gen) return _refreshing!;
    _refreshGen = _gen;
    late final Future<void> f;
    f = _refresh(close).whenComplete(() {
      if (identical(_refreshing, f)) _refreshing = null;
    });
    return _refreshing = f;
  }

  Future<void> _refresh(bool close) async {
    final g = _gen;
    final api = this.api!;
    _triedAt = _clock();
    try {
      final e = await api.entitlement();
      if (g != _gen) return;
      await apply(e, close: close);
    } catch (e) {
      if (g != _gen) return;
      if (e is BillingError && e.status == 404 && await _serverIsOld(api)) {
        if (g != _gen) return;
        _legacy = true;
        _ent = null;
        _granted = {};
        _notDownloaded = const [];
        _evaluate();
        await _save();
        return;
      }
      if (g != _gen) return;
      _offline = true;
      _evaluate(close: close);
    }
    if (g == _gen) unawaited(purchases.settle());
  }

  /// 404 가 "아직 구독을 모르는 솔빗 서버" 인지, 엉뚱한 곳(꺼진 터널 등)의 답인지 가린다.
  Future<bool> _serverIsOld(BillingApi api) async {
    try {
      return await api.alive();
    } catch (_) {
      return false;
    }
  }

  /// 앱을 켜 둔 동안 가끔 (app_state 의 90초 타이머).
  Future<void> tick() async {
    if (!enforced) return;
    if (_clockBack || (_clock() - _triedAt).abs() > 10 * 60 * 1000) {
      await refresh();
    } else {
      _evaluate(quiet: true);
    }
  }

  /// 앱으로 돌아왔을 때.
  void onResumed() {
    purchases.onResumed();
    if (_closeLater) {
      _closeLater = false;
      closeSignal.value++;
    }
  }

  // ------------------------------------------------------------ 문제 은행 거르기

  /// 열 수 있는 교재만 든 문제 은행. 잠긴 교재는 이름만 [lockedBooks] 에 남긴다.
  ProblemBank openBank(ProblemBank base, List<BookBundle> books) {
    _lockedHere = const [];
    if (!hasLocks) return ContentImport.merge(base, books);
    final locked = <LockedBook>[];
    final names = <String, Subject>{for (final s in base.subjects) s.id: s};
    for (final b in books) {
      for (final c in b.courses) {
        names.putIfAbsent(c.id, () => c);
      }
    }
    LockedBook lock(Workbook w) =>
        LockedBook(workbook: w, title: w.title, subjectId: w.course, subjectName: names[w.course]?.name ?? w.course);
    Subject bare(Subject s) => s.copyWith(problems: const [], twins: const [], passages: const [], concepts: const []);

    final open = <BookBundle>[];
    for (final b in books) {
      if (_granted.contains(b.id) || allowsAll([for (final c in b.courses) c.id])) {
        open.add(b);
      } else {
        locked.addAll(b.workbooks.map(lock));
      }
    }
    final baseBooks = <Workbook>[];
    for (final w in base.workbooks) {
      if (allowsAll(base.coursesOf(w))) {
        baseBooks.add(w);
      } else {
        locked.add(lock(w));
      }
    }
    // 과목 이름·색은 기록 화면에서 쓰니 남기고 속만 비운다
    final filtered = ProblemBank([
      for (final s in names.values) allows(s.id) && base.subject(s.id) != null ? s : bare(s),
      for (final b in _notDownloaded)
        if (!names.containsKey(b.subjectId))
          names[b.subjectId] = Subject(
              id: b.subjectId, name: b.subjectName, color: 0xFF5B6475, problems: const [], level: 'univ', group: 'univ'),
    ], workbooks: baseBooks);
    final bank = ContentImport.merge(filtered, open);
    final seen = <String>{};
    _lockedHere = [
      for (final b in locked)
        if (bank.workbook(b.workbook!.id) == null && seen.add(b.workbook!.id)) b,
    ];
    return bank;
  }

  /// 서버 교재 목록을 받은 뒤: 요금제와 상관없이 볼 수 있는 교재와, 아직 받지 않은 잠긴 교재를 기억한다.
  Future<void> noteServerBooks(List<ServerBook> books, Set<String> downloaded) async {
    // 권한을 방금 확인하지 못했으면 "요금제와 상관없는 교재" 를 가릴 수 없다
    if (!enforced || _offline) return;
    final granted = <String>{};
    final locked = <LockedBook>[];
    for (final r in books) {
      if (!r.locked) {
        final byPlan = allowsAll([for (final s in r.subjects) s.id]);
        for (final id in r.bookIds) {
          if (!byPlan || (_allOpen && _granted.contains(id))) granted.add(id);
        }
        continue;
      }
      if (r.bookIds.isNotEmpty && r.bookIds.every(downloaded.contains)) continue;
      final s = r.subjects.isEmpty ? const SubjectRef('', '') : r.subjects.first;
      for (final t in r.titles.isEmpty ? [r.title] : r.titles) {
        locked.add(LockedBook(title: t, subjectId: s.id, subjectName: s.name, subjects: [for (final x in r.subjects) x.id]));
      }
    }
    String key(List<LockedBook> l) => l.map((b) => '${b.subjectId}/${b.title}').join('|');
    if (setEquals(granted, _granted) && key(locked) == key(_notDownloaded)) return;
    _granted = granted;
    _notDownloaded = locked;
    onChanged?.call(true);
    notifyListeners();
    await _save();
  }

  // ------------------------------------------------------------ 가입 쿠폰

  /// 지금 쓸 수 있는 쿠폰 (전체 무료 기간에는 아껴 두게 숨긴다).
  CouponInfo? get coupon {
    final c = _ent?.coupon;
    if (!enforced || c == null || !c.available || _ent!.freeForAll) return null;
    if (c.useBy != null && serverTime >= c.useBy!) return null;
    return c;
  }

  /// 구독이나 다른 무료 이용을 쓰는 중.
  bool get using {
    final e = _ent;
    if (e == null) return false;
    return (e.subscription?.live ?? false) || (e.coupon?.active ?? false) || (e.pass?.active ?? false) || e.source == 'credit';
  }

  /// 권할 만한 쿠폰. 다른 이용권을 쓰는 중이면 기간이 겹치므로 권하지 않는다.
  CouponInfo? get usableCoupon => using ? null : coupon;

  /// 지금 쿠폰을 쓰면 언제까지인지.
  int couponEndsAt(CouponInfo c) => addMonthsKorea(serverTime, c.months);

  /// 쿠폰이 들어온 것을 아직 알리지 않았다.
  bool get couponIsNews => usableCoupon != null && _couponNoticed != _couponKey;
  String get _couponKey => _ent?.coupon == null ? '' : 'c${_ent!.coupon!.id}';

  Future<void> markCouponNoticed() async {
    _couponNoticed = _couponKey;
    await _save();
  }

  // ------------------------------------------------------------ 무료 이용이 끝났을 때

  /// 마지막으로 끝난 무료 이용(쿠폰·초대)의 끝난 시각. 없으면 0.
  int get _freeEnded {
    final c = _ent?.coupon, p = _ent?.pass;
    return math.max(c != null && c.startedAt > 0 ? c.endsAt : 0, p != null ? p.endsAt : 0);
  }

  /// 무료 이용이 끝났고 아직 알리지 않았다.
  bool get freeJustEnded =>
      enforced &&
      _freeEnded > 0 &&
      _freeEnded != _freeNoticed &&
      serverTime >= _freeEnded &&
      hasLocks &&
      _open.isEmpty &&
      _reason == LockReason.noPlan;

  Future<void> markFreeEndNoticed() async {
    _freeNoticed = _freeEnded;
    await _save();
  }

  // ------------------------------------------------------------ 받은 초대 코드

  static const _invitePath = 'invite.json';
  String? _invite;

  /// 링크로 들어왔거나 직접 넣은 초대 코드 (로그인 전에도 기억한다).
  String? get pendingInvite => _invite;

  Future<void> loadInvite() async {
    try {
      final raw = await storage.read(_invitePath);
      if (raw != null) _invite = inviteCodeOf('${(jsonDecode(raw) as Map)['code']}');
    } catch (_) {}
  }

  Future<void> setInvite(String? code) async {
    if (code == _invite) return;
    _invite = code;
    notifyListeners();
    onChanged?.call(false);
    if (code == null) {
      await storage.delete(_invitePath);
    } else {
      await storage.write(_invitePath, jsonEncode({'code': code}));
    }
  }

  /// 가입할 때 추천코드 칸에 넣은 것이 초대 코드였으면 이어서 쓰게 기억한다.
  Future<void> rememberIfInvite(String text) async {
    final code = inviteCodeOf(text);
    final api = this.api;
    if (code == null || api == null) return;
    try {
      if ((await api.inviteCode(code)).valid) await setInvite(code);
    } catch (_) {}
  }

  @override
  void dispose() {
    purchases.dispose();
    closeSignal.dispose();
    super.dispose();
  }
}
