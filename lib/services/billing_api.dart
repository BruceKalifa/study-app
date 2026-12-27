import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'account_api.dart';

/// 요금제·초대권 서버와 주고받는 모양 (docs/billing-api.md).

int _i(Object? v) => v is num ? v.toInt() : 0;
int? _oi(Object? v) => v is num ? v.toInt() : null;
String _s(Object? v) => v == null ? '' : '$v';
String? _os(Object? v) => v == null || '$v'.isEmpty ? null : '$v';
Map<String, dynamic> _m(Object? v) => v is Map ? v.map((k, x) => MapEntry('$k', x)) : <String, dynamic>{};
List<Map<String, dynamic>> _lm(Object? v) => v is List ? [for (final e in v) if (e is Map) _m(e)] : const [];

/// 서버가 거절한 까닭 — [message] 는 그대로 보여 줘도 되는 한국어, [code] 는 갈래를 나눌 때 쓴다.
class BillingError extends ApiError {
  final String code;
  const BillingError(super.message, [super.status = 0, this.code = '']);

  /// 서버가 요청을 제대로 보고 "안 된다" 고 한 것이 아니면 다시 보낼 만하다. `pending` 은 아직 돈이 안 들어온 결제다.
  bool get retryable =>
      code == 'pending' ||
      status == 0 || status == 401 || status == 404 || status == 408 || status == 425 || status == 429 || status >= 500;
}

class SubjectRef {
  final String id, name;
  const SubjectRef(this.id, this.name);
  factory SubjectRef.fromJson(Map<String, dynamic> j) =>
      SubjectRef(_s(j['id']), _s(j['name']).isEmpty ? _s(j['id']) : _s(j['name']));
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class SubscriptionInfo {
  final String plan, status, store;
  final bool autoRenew, needsSubject;
  final int endsAt;
  final String? subjectId, nextSubjectId;
  const SubscriptionInfo({
    required this.plan,
    this.status = 'active',
    this.store = '',
    this.autoRenew = false,
    this.needsSubject = false,
    this.endsAt = 0,
    this.subjectId,
    this.nextSubjectId,
  });

  /// 지금 쓰고 있는 구독 (해지했어도 기간이 남아 있으면 쓰는 중).
  bool get live => status != 'expired';
  bool get canceled => status == 'canceled';
  bool get grace => status == 'grace';

  factory SubscriptionInfo.fromJson(Map<String, dynamic> j) => SubscriptionInfo(
        plan: _s(j['plan']),
        status: _s(j['status']),
        store: _s(j['store']),
        autoRenew: j['autoRenew'] == true,
        needsSubject: j['needsSubject'] == true,
        endsAt: _i(j['endsAt']),
        subjectId: _os(j['subjectId']),
        nextSubjectId: _os(j['nextSubjectId']),
      );
}

class PassInfo {
  final String status, subjectId;
  final int startedAt, endsAt;
  const PassInfo({required this.status, this.subjectId = '', this.startedAt = 0, this.endsAt = 0});
  bool get active => status == 'active';
  factory PassInfo.fromJson(Map<String, dynamic> j) => PassInfo(
      status: _s(j['status']), subjectId: _s(j['subjectId']), startedAt: _i(j['startedAt']), endsAt: _i(j['endsAt']));
}

/// 가입 쿠폰 (첫 무료 이용). 개월 수와 날짜는 모두 서버 값이다.
class CouponInfo {
  final String id, status;
  final int months, startedAt, endsAt;

  /// 이 시각까지 쓸 수 있다 (없으면 제한 없음).
  final int? useBy;
  final bool needsPhone;
  const CouponInfo(
      {this.id = '', required this.status, this.months = 1, this.useBy, this.startedAt = 0, this.endsAt = 0, this.needsPhone = false});
  bool get available => status == 'available';
  bool get active => status == 'active';
  bool get ended => status == 'ended';
  factory CouponInfo.fromJson(Map<String, dynamic> j) => CouponInfo(
        id: _s(j['id']),
        status: _s(j['status']),
        months: _i(j['months']) < 1 ? 1 : _i(j['months']),
        useBy: _endOfDay(j['useBy']),
        startedAt: _i(j['startedAt']),
        endsAt: _i(j['endsAt']),
        needsPhone: j['needsPhone'] == true,
      );

  /// 서버는 시각(epoch ms)을 주지만 날짜('2027-03-31')로 와도 그날 끝으로 읽는다.
  static int? _endOfDay(Object? v) {
    if (v is num) return v.toInt() > 0 ? v.toInt() : null;
    final d = v is String ? DateTime.tryParse('${v}T00:00:00Z') : null;
    return d?.add(const Duration(days: 1) - kKoreaOffset).millisecondsSinceEpoch;
  }
}

/// 서버의 날짜는 모두 한국 시간이다.
const Duration kKoreaOffset = Duration(hours: 9);

/// 달력으로 [n] 개월 뒤 (서버와 같은 셈: 1월 31일 + 1개월 = 2월 말일).
int addMonthsKorea(int ms, int n) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(kKoreaOffset);
  final last = DateTime.utc(d.year, d.month + n + 1, 0).day;
  final t = DateTime.utc(d.year, d.month + n, d.day > last ? last : d.day, d.hour, d.minute, d.second, d.millisecond);
  return t.subtract(kKoreaOffset).millisecondsSinceEpoch;
}

/// `GET /api/entitlement` — 무엇을 언제까지 열어 줄지.
class Entitlement {
  /// 서버에서 받은 그대로 (기기에 저장할 때 쓴다).
  final Map<String, dynamic> raw;

  final int now;
  final bool freeForAll;
  final int? freeUntil;

  final bool all;
  final Set<String> subjectIds;
  final int? until;
  final int offlineUntil;
  final String source;

  final SubscriptionInfo? subscription;
  final CouponInfo? coupon;
  final PassInfo? pass;
  final int creditMonths;
  final bool phoneVerified, phoneAvailable;
  final bool canUseInvite;
  final String? canUseInviteReason;
  final List<SubjectRef> subjects;

  const Entitlement._({
    required this.raw,
    required this.now,
    required this.freeForAll,
    required this.freeUntil,
    required this.all,
    required this.subjectIds,
    required this.until,
    required this.offlineUntil,
    required this.source,
    required this.subscription,
    required this.coupon,
    required this.pass,
    required this.creditMonths,
    required this.phoneVerified,
    required this.phoneAvailable,
    required this.canUseInvite,
    required this.canUseInviteReason,
    required this.subjects,
  });

  factory Entitlement.fromJson(Map<String, dynamic> j) {
    final free = _m(j['freeForAll']);
    final access = _m(j['access']);
    final phone = _m(j['phone']);
    if (j['access'] is! Map) throw const FormatException('entitlement');
    return Entitlement._(
      raw: j,
      now: _i(j['now']),
      freeForAll: free['active'] == true,
      freeUntil: _oi(free['until']),
      all: access['all'] == true,
      subjectIds: {if (access['subjects'] is List) for (final x in access['subjects'] as List) '$x'},
      until: _oi(access['until']),
      offlineUntil: _i(access['offlineUntil']),
      source: _s(access['source']),
      subscription: j['subscription'] is Map ? SubscriptionInfo.fromJson(_m(j['subscription'])) : null,
      coupon: j['coupon'] is Map ? CouponInfo.fromJson(_m(j['coupon'])) : null,
      pass: j['pass'] is Map ? PassInfo.fromJson(_m(j['pass'])) : null,
      creditMonths: _i(_m(j['credits'])['months']),
      phoneVerified: phone['verified'] == true,
      phoneAvailable: phone['available'] == true,
      canUseInvite: j['canUseInvite'] == true,
      canUseInviteReason: _os(j['canUseInviteReason']),
      subjects: [for (final s in _lm(j['subjects'])) SubjectRef.fromJson(s)],
    );
  }

  String subjectName(String? id) {
    for (final s in subjects) {
      if (s.id == id) return s.name;
    }
    return id ?? '';
  }
}

/// 서버가 알려 준 요금제 하나. 가격은 없다 — 가격은 스토어가 준 글자만 쓴다.
class PlanInfo {
  final String id;
  final bool autoRenew, allSubjects;
  final int months;
  final String googleProductId, googleBasePlanId, appleProductId;
  const PlanInfo({
    required this.id,
    required this.autoRenew,
    required this.allSubjects,
    this.months = 1,
    this.googleProductId = '',
    this.googleBasePlanId = '',
    this.appleProductId = '',
  });

  String productIdFor(String store) => store == 'apple' ? appleProductId : googleProductId;

  factory PlanInfo.fromJson(Map<String, dynamic> j) {
    final g = _m(j['google']);
    return PlanInfo(
      id: _s(j['id']),
      autoRenew: j['autoRenew'] == true,
      allSubjects: j['allSubjects'] == true,
      months: _i(j['months']) < 1 ? 1 : _i(j['months']),
      googleProductId: _s(g['productId']),
      googleBasePlanId: _s(g['basePlanId']),
      appleProductId: _s(_m(j['apple'])['productId']),
    );
  }
}

class PlansInfo {
  final bool open;
  final String? closedReason;
  final String accountTag;
  final List<PlanInfo> plans;
  const PlansInfo({this.open = false, this.closedReason, this.accountTag = '', this.plans = const []});
  factory PlansInfo.fromJson(Map<String, dynamic> j) => PlansInfo(
        open: j['open'] == true,
        closedReason: _os(j['closedReason']),
        accountTag: _s(j['accountTag']),
        plans: [for (final p in _lm(j['plans'])) PlanInfo.fromJson(p)],
      );
}

class InviteWindow {
  final bool open;
  final String? from, to, reason;
  const InviteWindow({this.open = false, this.from, this.to, this.reason});
  factory InviteWindow.fromJson(Map<String, dynamic> j) =>
      InviteWindow(open: j['open'] == true, from: _os(j['from']), to: _os(j['to']), reason: _os(j['reason']));
}

class InviteItem {
  final String id, code, url, status, friend;
  final int sentAt;
  final int? passEndsAt;
  const InviteItem(
      {required this.id, this.code = '', this.url = '', this.status = 'sent', this.friend = '', this.sentAt = 0, this.passEndsAt});
  factory InviteItem.fromJson(Map<String, dynamic> j) => InviteItem(
        id: _s(j['id']),
        code: _s(j['code']),
        url: _s(j['url']),
        status: _s(j['status']),
        friend: _s(j['friend']),
        sentAt: _i(j['sentAt']),
        passEndsAt: _oi(j['passEndsAt']),
      );
}

class RewardItem {
  final String id, kind, status;
  final int months, at;
  const RewardItem({required this.id, required this.kind, required this.status, this.months = 1, this.at = 0});
  factory RewardItem.fromJson(Map<String, dynamic> j) => RewardItem(
      id: _s(j['id']), kind: _s(j['kind']), status: _s(j['status']), months: _i(j['months']), at: _i(j['at']));
}

class InvitesInfo {
  final InviteWindow window;
  final int left, total;
  final List<InviteItem> invites;
  final List<RewardItem> rewards;
  final String shareText;
  const InvitesInfo({
    this.window = const InviteWindow(),
    this.left = 0,
    this.total = 0,
    this.invites = const [],
    this.rewards = const [],
    this.shareText = '',
  });
  factory InvitesInfo.fromJson(Map<String, dynamic> j) {
    final t = _m(j['tickets']);
    return InvitesInfo(
      window: InviteWindow.fromJson(_m(j['window'])),
      left: _i(t['left']),
      total: _i(t['total']),
      invites: [for (final x in _lm(j['invites'])) InviteItem.fromJson(x)],
      rewards: [for (final x in _lm(j['rewards'])) RewardItem.fromJson(x)],
      shareText: _s(j['shareText']),
    );
  }
}

/// `GET /api/invites/code/:code`
class InviteCodeInfo {
  final bool valid;
  final String? reason;
  final String from;
  final int months;
  const InviteCodeInfo({required this.valid, this.reason, this.from = '', this.months = 1});
  factory InviteCodeInfo.fromJson(Map<String, dynamic> j) => InviteCodeInfo(
      valid: j['valid'] == true, reason: _os(j['reason']), from: _s(j['from']), months: _i(j['months']) < 1 ? 1 : _i(j['months']));
}

class BillingApi {
  BillingApi(this.server, [this.token = '']);
  final String server;
  final String token;

  factory BillingApi.of(Account a) => BillingApi(a.server, a.token);

  /// 서버에 한 번 물어본다 (시험에서는 갈아 끼운다).
  Future<Map<String, dynamic>> request(String method, String path, [Map<String, Object?>? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('${AccountApi(server).base}$path');
      final req = await client.openUrl(method, uri).timeout(const Duration(seconds: 8));
      if (token.isNotEmpty) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 25));
      final text = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 25));
      Object? data;
      try {
        data = text.isEmpty ? null : jsonDecode(text);
      } catch (_) {}
      if (res.statusCode >= 400) {
        final m = _m(data);
        throw BillingError(
            _s(m['error']).isEmpty ? '요청 실패 (${res.statusCode})' : _s(m['error']), res.statusCode, _s(m['code']));
      }
      if (data is! Map) throw const BillingError('서버 응답을 읽지 못했어요');
      return _m(data);
    } on ApiError {
      rethrow;
    } on TimeoutException {
      throw const BillingError('서버 응답이 없어요');
    } on IOException {
      throw const BillingError('서버에 연결할 수 없어요 · 인터넷 연결을 확인하세요');
    } on FormatException {
      throw const BillingError('서버 응답을 읽지 못했어요');
    } finally {
      client.close(force: true);
    }
  }

  static Entitlement _ent(Map<String, dynamic> j) {
    try {
      return Entitlement.fromJson(j);
    } on FormatException {
      throw const BillingError('서버 응답을 읽지 못했어요');
    }
  }

  Future<Entitlement> entitlement() async => _ent(await request('GET', '/api/entitlement'));

  /// 솔빗 서버가 살아 있는지 (구독 주소만 모르는 옛 서버인지 볼 때).
  Future<bool> alive() async => (await request('GET', '/api/me'))['user'] is Map;

  Future<PlansInfo> plans() async => PlansInfo.fromJson(await request('GET', '/api/billing/plans'));

  Future<Entitlement> purchase(
          {required String store, required String productId, required String token, String? subjectId}) async =>
      _ent(await request('POST', '/api/billing/purchase', {
        'store': store,
        'productId': productId,
        'token': token,
        if (subjectId != null && subjectId.isNotEmpty) 'subjectId': subjectId,
      }));

  Future<Entitlement> chooseSubject(String subjectId) async =>
      _ent(await request('POST', '/api/billing/subject', {'subjectId': subjectId}));

  /// 가입 쿠폰 쓰기 (누른 때부터 기간이 시작된다).
  Future<Entitlement> useCoupon() async => _ent(await request('POST', '/api/coupon/use', const {}));

  /// 인증번호 보내기 → 몇 초 안에 넣어야 하는지.
  Future<int> requestPhoneCode(String phone) async =>
      _i((await request('POST', '/api/phone/request', {'phone': phone, 'consent': true}))['ttlSec']);

  Future<bool> verifyPhone(String phone, String code) async =>
      (await request('POST', '/api/phone/verify', {'phone': phone, 'code': code}))['verified'] == true;

  Future<InvitesInfo> invites() async => InvitesInfo.fromJson(await request('GET', '/api/invites'));
  Future<InviteItem> createInvite() async =>
      InviteItem.fromJson(_m((await request('POST', '/api/invites', const {}))['invite']));
  Future<void> cancelInvite(String id) => request('DELETE', '/api/invites/${Uri.encodeComponent(id)}');
  Future<InviteCodeInfo> inviteCode(String code) async =>
      InviteCodeInfo.fromJson(await request('GET', '/api/invites/code/${Uri.encodeComponent(code)}'));
  Future<Entitlement> redeem(String code, String subjectId) async =>
      _ent(await request('POST', '/api/invites/redeem', {'code': code, 'subjectId': subjectId}));
}
