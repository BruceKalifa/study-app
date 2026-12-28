// docs/billing-api.md 대로 답하는 가짜 서버와 가짜 스토어 (시험용).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:study_app/services/billing_api.dart';
import 'package:study_app/services/store_purchase.dart';
import 'package:study_app/services/text_share.dart';

const int kDay = 24 * 3600 * 1000;

/// 2027-03-10 12:00 (한국)
final int kT0 = DateTime.utc(2027, 3, 10, 3).millisecondsSinceEpoch;

class FakeServer {
  int now = kT0;

  /// 구독을 아는 서버인지 (false 면 옛 서버처럼 404).
  bool knowsBilling = true;

  /// 연결이 끊긴 것처럼.
  bool down = false;

  /// 결제 확인이 잠깐 안 되는 서버 (503).
  bool purchaseBroken = false;
  String? purchaseReject;

  bool freeForAll = false;
  int? freeUntil;
  bool all = false;
  List<String> open = [];
  int? until;
  int offlineDays = 3;
  String source = 'none';
  Map<String, dynamic>? subscription, coupon, pass;
  int creditMonths = 0;
  bool phoneVerified = false, phoneAvailable = true;
  bool canUseInvite = true;
  String? canUseInviteReason;
  List<Map<String, String>> subjects = [
    {'id': 'math', 'name': '수학'},
    {'id': 'apt', 'name': '인적성'},
  ];

  bool plansOpen = true;
  String accountTag = '11111111-2222-4333-8444-555555555555';
  int semesterMonths = 4;

  Map<String, dynamic> window = {'open': true, 'from': '2027-03-02', 'to': '2027-03-23', 'reason': null};
  int ticketsLeft = 2, ticketsTotal = 3;
  List<Map<String, dynamic>> invites = [];
  List<Map<String, dynamic>> rewards = [];
  String shareText = '';

  /// 교재 id → (파일, 과목, 콕 집어 준 교재인지)
  final Map<String, (List<int>, String, bool)> books = {};

  /// 교재 id → 파일을 받기 전에 보여 줄 겉모습 (없으면 옛 서버처럼).
  final Map<String, Map<String, dynamic>> outlines = {};

  /// 교재 파일을 내주기 전에 기다릴 것 (받는 동안의 화면을 볼 때).
  Future<void> Function(String id)? beforeFile;
  final List<String> log = [];
  final List<Map<String, dynamic>> purchases = [];
  String? redeemed, chosenSubject, lastPhone;

  void useCoupon() {
    final end = addMonthsKorea(now, (coupon!['months'] as int));
    coupon = {...coupon!, 'status': 'active', 'startedAt': now, 'endsAt': end};
    all = true;
    until = end;
    source = 'coupon';
  }

  Map<String, dynamic> newCoupon({int months = 1, int? useBy, bool needsPhone = false}) => coupon = {
        'id': 'c1', 'status': 'available', 'months': months, 'useBy': useBy, 'startedAt': 0, 'endsAt': 0, 'needsPhone': needsPhone,
      };

  Map<String, dynamic> entitlement() => {
        'now': now,
        'freeForAll': {'active': freeForAll, 'until': freeUntil},
        'access': {
          'all': all || freeForAll,
          'subjects': open,
          'until': freeForAll ? freeUntil : until,
          'offlineUntil': now + offlineDays * kDay,
          'source': freeForAll ? 'free' : source,
        },
        'subscription': subscription,
        'coupon': coupon,
        'pass': pass,
        'credits': {'months': creditMonths},
        'phone': {'verified': phoneVerified, 'available': phoneAvailable},
        'canUseInvite': canUseInvite,
        'canUseInviteReason': canUseInviteReason,
        'subjects': subjects,
      };

  /// 과목이 섞인 교재('math+apt')는 모두 열려 있어야 한다.
  bool _allowed(String subjects) => all || freeForAll || subjects.split('+').every(open.contains);

  (int, Object) handle(String method, String path, Map<String, dynamic> body) {
    log.add('$method $path');
    (int, Object) no(int s, String code, [String m = '안 돼요']) => (s, {'error': m, 'code': code});
    if (path == '/api/me') return (200, {'user': {'id': 'u1', 'loginId': 'stu', 'role': 'student', 'name': '김학생'}});
    if (path == '/api/books') {
      return (200, {
        'books': [
          for (final e in books.entries)
            {
              'id': e.key, 'title': e.key, 'titles': [e.key], 'bookIds': [e.key], 'sha': 's1',
              if (knowsBilling) 'subjects': [for (final s in e.value.$2.split('+')) {'id': s, 'name': s}],
              if (knowsBilling && !e.value.$3 && !_allowed(e.value.$2)) 'locked': true,
              if (outlines[e.key] case final o?) 'outline': [o],
              'bytes': e.value.$1.length,
            }
        ]
      });
    }
    final file = RegExp(r'^/api/books/([^/]+)/file$').firstMatch(path);
    if (file != null) {
      final b = books[file.group(1)]!;
      if (knowsBilling && !b.$3 && !_allowed(b.$2)) return no(402, 'subscription_needed');
      return (200, b.$1);
    }
    if (!knowsBilling) return no(404, '', '없는 주소예요');
    switch ('$method $path') {
      case 'GET /api/entitlement':
        return (200, entitlement());
      case 'GET /api/billing/plans':
        Map<String, dynamic> plan(String id, bool renew, bool allSubjects, int months) => {
              'id': id, 'autoRenew': renew, 'allSubjects': allSubjects, 'months': months,
              'google': {'productId': 'p.$id', 'basePlanId': renew ? 'monthly' : ''},
              'apple': {'productId': 'a.$id'},
            };
        return (200, {
          'open': plansOpen && !freeForAll,
          'closedReason': freeForAll ? 'free_for_all' : (plansOpen ? null : 'not_ready'),
          'accountTag': accountTag,
          'plans': plansOpen
              ? [plan('single_monthly', true, false, 1), plan('all_monthly', true, true, 1), plan('all_semester', false, true, semesterMonths)]
              : [],
        });
      case 'POST /api/billing/purchase':
        if (purchaseBroken) return no(503, 'store_down', '스토어에 확인하지 못했어요');
        if (purchaseReject != null) return no(400, purchaseReject!, '확인할 수 없는 결제예요');
        purchases.add(body);
        final semester = '${body['productId']}'.contains('semester');
        final single = '${body['productId']}'.contains('single');
        final end = addMonthsKorea(now, semester ? semesterMonths : 1);
        subscription = {
          'plan': semester ? 'all_semester' : (single ? 'single_monthly' : 'all_monthly'),
          'status': 'active', 'autoRenew': !semester, 'endsAt': end, 'store': body['store'],
          'subjectId': single ? body['subjectId'] : null, 'nextSubjectId': null, 'needsSubject': single && body['subjectId'] == null,
        };
        all = !single;
        open = [if (single && body['subjectId'] != null) '${body['subjectId']}'];
        until = end;
        source = semester ? 'semester' : 'subscription';
        return (200, entitlement());
      case 'POST /api/billing/subject':
        chosenSubject = '${body['subjectId']}';
        subscription = {...subscription!, 'nextSubjectId': chosenSubject};
        return (200, entitlement());
      case 'POST /api/coupon/use':
        if (freeForAll) return no(409, 'free_for_all');
        if (coupon == null) return no(409, 'none');
        if (coupon!['status'] == 'expired') return no(409, 'expired');
        if (coupon!['status'] != 'available') return no(409, 'used');
        if (subscription != null || pass?['status'] == 'active') return no(409, 'already_active');
        if (coupon!['needsPhone'] == true && !phoneVerified) return no(409, 'phone_needed');
        useCoupon();
        return (200, entitlement());
      case 'POST /api/phone/request':
        if (body['consent'] != true) return no(400, 'consent');
        lastPhone = '${body['phone']}';
        return (200, {'ok': true, 'ttlSec': 180});
      case 'POST /api/phone/verify':
        if (body['code'] != '123456') return no(400, 'wrong_code', '인증번호가 맞지 않아요');
        phoneVerified = true;
        return (200, {'verified': true});
      case 'GET /api/invites':
        return (200, {
          'window': window, 'tickets': {'left': ticketsLeft, 'total': ticketsTotal},
          'invites': invites, 'rewards': rewards, 'shareText': shareText,
        });
      case 'POST /api/invites':
        if (!phoneVerified) return no(403, 'phone_needed');
        ticketsLeft--;
        final i = {'id': 'n${log.length}', 'code': 'NEWCODE1', 'url': 'https://example.test/i/NEWCODE1', 'status': 'sent', 'sentAt': now, 'friend': '', 'passEndsAt': null};
        invites = [i, ...invites];
        return (200, {'invite': i, 'tickets': {'left': ticketsLeft, 'total': ticketsTotal}});
      case 'POST /api/invites/redeem':
        if (!phoneVerified) return no(409, 'phone_needed');
        redeemed = '${body['code']}/${body['subjectId']}';
        final end = addMonthsKorea(now, 1);
        pass = {'status': 'active', 'subjectId': body['subjectId'], 'startedAt': now, 'endsAt': end};
        open = ['${body['subjectId']}'];
        until = end;
        source = 'pass';
        canUseInvite = false;
        canUseInviteReason = 'used';
        return (200, entitlement());
    }
    if (method == 'DELETE' && path.startsWith('/api/invites/')) {
      invites = [for (final i in invites) if (i['id'] != path.split('/').last) i];
      ticketsLeft++;
      return (200, {'ok': true});
    }
    if (path.startsWith('/api/invites/code/')) {
      final c = path.split('/').last;
      return (200, c == 'GOODCODE' ? {'valid': true, 'reason': null, 'from': '홍*동', 'months': 1} : {'valid': false, 'reason': 'invalid', 'from': '', 'months': 1});
    }
    return no(404, '', '없는 주소예요');
  }

  HttpServer? _http;
  String get url => 'http://127.0.0.1:${_http!.port}';

  /// 진짜 HTTP 로 (127.0.0.1 에만).
  Future<void> listen() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http!.listen((req) async {
      final text = await utf8.decoder.bind(req).join();
      if (down) {
        final s = await req.response.detachSocket(writeHeaders: false);
        s.destroy();
        return;
      }
      Map<String, dynamic> body = {};
      try {
        body = (jsonDecode(text) as Map).cast<String, dynamic>();
      } catch (_) {}
      if (RegExp(r'^/api/books/([^/]+)/file$').firstMatch(req.uri.path)?.group(1) case final id?) await beforeFile?.call(id);
      final (status, out) = handle(req.method, req.uri.path, body);
      req.response.statusCode = status;
      if (out is List<int>) {
        req.response.add(out);
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.add(utf8.encode(jsonEncode(out)));
      }
      await req.response.close();
    });
  }

  Future<void> close() async => _http?.close(force: true);
}

/// HTTP 없이 [FakeServer] 에 바로 묻는 API (화면 시험용).
class DirectApi extends BillingApi {
  DirectApi(this.fake) : super('http://127.0.0.1:1', 't');
  final FakeServer fake;

  @override
  Future<Map<String, dynamic>> request(String method, String path, [Map<String, Object?>? body]) async {
    if (fake.down) throw const BillingError('서버에 연결할 수 없어요');
    final (status, out) = fake.handle(method, Uri.decodeComponent(path), {...?body});
    final j = (jsonDecode(jsonEncode(out)) as Map).cast<String, dynamic>();
    if (status >= 400) throw BillingError('${j['error']}', status, '${j['code']}');
    return j;
  }
}

class FakeStore implements StoreFront {
  FakeStore({this.id = 'google', this.up = true});
  @override
  final String id;
  bool up;

  /// 스토어가 아는 가격 (글자 그대로).
  Map<String, String> prices = {'single_monthly': '₩A', 'all_monthly': '₩B', 'all_semester': '₩C'};
  final StreamController<StorePurchase> out = StreamController.broadcast();
  List<StorePurchase> has = [];
  final List<String> finished = [], consumed = [], bought = [];
  String? tag;
  StoreReplace? replace;
  bool restored = false;

  @override
  String get label => id == 'google' ? '구글 플레이' : '앱스토어';
  @override
  bool get needsReplace => id == 'google';
  @override
  Stream<StorePurchase> get events => out.stream;
  @override
  Future<bool> available() async => up;
  @override
  Future<Map<String, StoreProduct>> products(List<PlanInfo> plans) async => {
        for (final p in plans)
          if (prices[p.id] != null) p.id: StoreProduct(productId: p.productIdFor(id), price: prices[p.id]!)
      };
  @override
  Future<bool> buy(StoreProduct p, {required String accountTag, StoreReplace? replace}) async {
    bought.add(p.productId);
    tag = accountTag;
    this.replace = replace;
    return true;
  }

  @override
  Future<List<StorePurchase>> owned() async => has;
  @override
  Future<void> restore() async {
    restored = true;
    has.forEach(out.add);
  }

  @override
  Future<void> finish(StorePurchase p, {required bool consume}) async {
    finished.add(p.token);
    if (consume) consumed.add(p.token);
  }

  /// 결제가 끝났다고 스토어가 알린다.
  void pay(String productId, String token, {String tag = '', StorePurchaseKind kind = StorePurchaseKind.paid}) =>
      out.add(StorePurchase(kind: kind, productId: productId, token: token, accountTag: tag, raw: token));
}

class FakeShare implements TextShare {
  final List<String> texts = [], kakaos = [], copied = [], managed = [];
  bool works = true;
  String? link;
  @override
  Future<bool> system(String text) async {
    if (works) texts.add(text);
    return works;
  }

  @override
  Future<bool> kakao(String text) async {
    if (works) kakaos.add(text);
    return works;
  }

  @override
  Future<bool> copy(String text) async {
    copied.add(text);
    return true;
  }

  @override
  Future<bool> manageSubscriptions(String productId) async {
    managed.add(productId);
    return works;
  }

  @override
  Future<String?> takeInvite() async {
    final l = link;
    link = null;
    return inviteCodeOf(l);
  }
}
