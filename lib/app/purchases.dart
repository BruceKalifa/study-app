import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/account_api.dart' show ApiError;
import '../services/billing_api.dart';
import '../services/store_purchase.dart';
import 'billing.dart';

/// 서버가 아직 확인해 주지 않은 결제. 기기에 적어 두고 될 때까지 다시 보낸다.
class _Waiting {
  final String productId, token, store;
  final String? subjectId;
  final int at;
  const _Waiting(this.productId, this.token, this.store, this.subjectId, this.at);
  Map<String, dynamic> toJson() =>
      {'productId': productId, 'token': token, 'store': store, 'subjectId': subjectId, 'at': at};
}

/// 스토어 결제 → 서버 확인 → 스토어에 "처리했다" 알리기.
///
/// 순서를 지키는 까닭: 서버가 확인하기 전에 스토어에 끝났다고 알리면, 돈만 내고 권한이 안 생길 수 있다.
/// 반대로 확인이 안 된 채 두면 구글은 3일 뒤 저절로 환불한다.
class Purchases extends ChangeNotifier {
  Purchases(this.billing, this.store);
  final Billing billing;
  final StoreFront store;

  StreamSubscription<StorePurchase>? _sub;
  PlansInfo? plans;
  Map<String, StoreProduct> products = const {};
  bool loading = false;

  /// 결제창을 열었거나 확인하는 중 — 단추를 두 번 누르지 못하게.
  bool get busy => _opening || _checking > 0 || _restoring;
  bool _opening = false, _restoring = false;
  int _checking = 0;

  /// 사용자에게 보여 줄 한 줄 ([noteBad] 면 잘 안 된 일).
  String? note;
  bool noteBad = false;

  List<_Waiting> _waiting = [];

  /// 상품 id → 살 때 고른 과목 (한 과목 요금제).
  Map<String, String> _subjects = {};

  bool get hasWaiting => _waiting.isNotEmpty;

  String get _path => '${billing.dir}/purchases.json';

  Future<void> load() async {
    plans = null;
    products = const {};
    _waiting = [];
    _subjects = {};
    _opening = _restoring = false;
    note = null;
    if (billing.account == null || billing.account!.isTeacher) return;
    final raw = await billing.storage.read(_path);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _waiting = [
        for (final x in (j['waiting'] as List? ?? const []))
          _Waiting('${x['productId']}', '${x['token']}', '${x['store']}', x['subjectId'] as String?, (x['at'] as num).toInt()),
      ];
      _subjects = {for (final e in ((j['subjects'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
    } catch (e) {
      debugPrint('purchases.json: $e');
    }
  }

  Future<void> _save() => billing.storage.write(
      _path, jsonEncode({'waiting': [for (final w in _waiting) w.toJson()], 'subjects': _subjects}));

  void _say(String? text, {bool bad = false}) {
    note = text;
    noteBad = bad;
    notifyListeners();
  }

  void clearNote() {
    if (note != null && !busy) _say(null);
  }

  void _listen() => _sub ??= store.events.listen((p) => unawaited(_onEvent(p)), onError: (Object e) {
        _opening = false;
        _say('결제하지 못했어요', bad: true);
      });

  PlanInfo? planOfProduct(String productId) {
    for (final p in plans?.plans ?? const <PlanInfo>[]) {
      if (productId.isNotEmpty && p.productIdFor(store.id) == productId) return p;
    }
    return null;
  }

  PlanInfo? plan(String? id) {
    for (final p in plans?.plans ?? const <PlanInfo>[]) {
      if (p.id == id) return p;
    }
    return null;
  }

  // ------------------------------------------------------------ 요금제와 가격

  Future<void> refreshPlans() async {
    final g = billing.generation;
    final api = billing.api;
    if (api == null || loading) return;
    loading = true;
    notifyListeners();
    try {
      final p = await api.plans();
      if (g != billing.generation) return;
      plans = p;
      products = const {};
      if (p.plans.isNotEmpty && await store.available()) {
        final got = await store.products(p.plans);
        if (g != billing.generation) return;
        products = got;
        _listen();
      }
    } catch (e) {
      debugPrint('plans: $e'); // 가격 자리에 "준비 중" 이 남는다
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------ 사기

  Future<void> buy(PlanInfo target, {String? subjectId}) async {
    if (busy) return;
    final product = products[target.id];
    final tag = plans?.accountTag ?? '';
    if (product == null || plans?.open != true || tag.isEmpty) return;
    _opening = true;
    _say(null);
    try {
      StoreReplace? replace;
      final sub = billing.entitlement?.subscription;
      final current = sub == null ? null : plan(sub.plan);
      if (target.autoRenew && sub != null && sub.live && (current?.autoRenew ?? sub.autoRenew)) {
        if (sub.store.isNotEmpty && sub.store != store.id) {
          throw StoreError('지금 구독은 ${sub.store == 'apple' ? '앱스토어' : '구글 플레이'}에서 시작했어요. 그곳에서 바꿔 주세요');
        }
        if (store.needsReplace) {
          // 쓰던 구독을 넘기지 않으면 두 구독이 함께 결제된다 → 못 찾으면 사지 않는다
          final oldId = current?.productIdFor(store.id);
          final old = (await store.owned())
              .where((p) => p.kind == StorePurchaseKind.paid && p.productId == oldId && _mine(p))
              .firstOrNull;
          if (old == null) throw const StoreError('구독할 때 쓴 스토어 계정으로 로그인한 뒤 다시 해 주세요');
          replace = StoreReplace(old, immediate: target.allSubjects);
        }
      }
      if (subjectId != null) {
        _subjects[product.productId] = subjectId;
        await _save();
      }
      _listen();
      if (!await store.buy(product, accountTag: tag, replace: replace)) {
        throw const StoreError('결제창을 열지 못했어요');
      }
    } catch (e) {
      _opening = false;
      _say(e is StoreError ? e.message : '결제창을 열지 못했어요', bad: true);
    }
  }

  bool _mine(StorePurchase p) {
    final tag = plans?.accountTag ?? '';
    return p.accountTag.isEmpty || tag.isEmpty || p.accountTag == tag;
  }

  Future<void> _onEvent(StorePurchase p) async {
    switch (p.kind) {
      case StorePurchaseKind.pending:
        _opening = false;
        _say('결제가 끝나기를 기다리고 있어요. 끝나면 저절로 열려요');
      case StorePurchaseKind.canceled:
        _opening = false;
        notifyListeners();
      case StorePurchaseKind.failed:
        _opening = false;
        if (p.alreadyOwned) {
          await restore();
        } else {
          _say('결제하지 못했어요. 돈은 나가지 않았어요', bad: true);
        }
      case StorePurchaseKind.paid:
        _found++;
        await _confirm(p);
        _opening = false;
        notifyListeners();
    }
  }

  int _found = 0;
  final Map<String, Future<bool>> _confirming = {};

  Future<bool> _confirm(StorePurchase p, {bool quiet = false}) =>
      _confirming[p.token] ??= _send(p, quiet).whenComplete(() {
        _confirming.remove(p.token); // 돌려주면 자기 자신을 기다리게 된다
      });

  Future<bool> _send(StorePurchase p, bool quiet) async {
    final g = billing.generation;
    final api = billing.api;
    if (api == null || p.token.isEmpty || billing.account!.isTeacher) return false;
    if (!_mine(p)) {
      if (!quiet) _say('다른 솔빗 계정으로 산 구독이에요. 그 계정으로 로그인해 주세요', bad: true);
      return false;
    }
    final w = _waiting.where((x) => x.token == p.token).firstOrNull ??
        _Waiting(p.productId, p.token, store.id, _subjects[p.productId], billing.now());
    if (!_waiting.contains(w)) {
      _waiting = [..._waiting, w];
      await _save();
    }
    _checking++;
    if (!quiet) _say('결제를 확인하고 있어요');
    try {
      final e = await api.purchase(store: w.store, productId: w.productId, token: w.token, subjectId: w.subjectId);
      if (g != billing.generation) return false;
      _waiting = [for (final x in _waiting) if (x.token != w.token) x];
      await _save();
      await billing.apply(e);
      if (p.raw != null) {
        try {
          await store.finish(p, consume: planOfProduct(p.productId)?.autoRenew == false);
        } catch (err) {
          debugPrint('finish: $err'); // 서버는 이미 확인했다 — 다음에 앱을 켤 때 다시 알린다
        }
      }
      if (!quiet) _say('확인했어요. 이제 교재를 쓸 수 있어요');
      return true;
    } on ApiError catch (e) {
      if (g != billing.generation) return false;
      if (!quiet) {
        final later = e is! BillingError || e.retryable;
        _say(
            e is BillingError && e.code == 'pending'
                ? '결제가 끝나기를 기다리고 있어요. 끝나면 저절로 열려요'
                : later
                ? '결제는 됐고 확인만 남았어요. 인터넷이 되면 저절로 열리니 다시 결제하지 마세요'
                : '결제를 확인하지 못했어요. ${e.message}',
            bad: !later);
      }
      return false;
    } finally {
      _checking--;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------ 못 끝낸 결제 다시 보내기

  bool _settling = false;

  /// 앱을 켜거나 돌아왔을 때 조용히: 확인받지 못한 결제를 다시 보낸다.
  Future<void> settle() async {
    final e = billing.entitlement;
    if (_settling || e == null || (e.freeForAll && _waiting.isEmpty)) return;
    _settling = true;
    final g = billing.generation;
    try {
      plans ??= await billing.api!.plans();
      if (g != billing.generation) return;
      final month = billing.now() - 30 * Duration.millisecondsPerDay;
      _waiting = [for (final w in _waiting) if (w.at > month) w];
      if (await store.available()) {
        _listen();
        for (final p in await store.owned()) {
          if (g != billing.generation) return;
          if (p.kind != StorePurchaseKind.paid || !_mine(p)) continue;
          // 한 학기권은 비워 두어야 다음 학기에 또 살 수 있다
          if (p.unfinished || planOfProduct(p.productId)?.autoRenew == false) await _confirm(p, quiet: true);
        }
      }
      for (final w in [..._waiting]) {
        if (g != billing.generation) return;
        await _confirm(
            StorePurchase(kind: StorePurchaseKind.paid, productId: w.productId, token: w.token), quiet: true);
      }
    } catch (e) {
      debugPrint('settle: $e');
    } finally {
      _settling = false;
    }
  }

  /// "구매 복원"
  Future<void> restore() async {
    if (_restoring || _checking > 0) return;
    _restoring = true;
    _found = 0;
    _say('구매 내역을 찾고 있어요');
    try {
      if (!await store.available()) throw const StoreError('이 기기에서는 스토어를 쓸 수 없어요');
      plans ??= await billing.api!.plans();
      _listen();
      var ok = false, bad = false;
      if (store.id == 'google') {
        for (final p in await store.owned()) {
          if (p.kind != StorePurchaseKind.paid) continue;
          _found++;
          if (await _confirm(p)) {
            ok = true;
          } else {
            bad = true;
          }
        }
      } else {
        await store.restore();
        await Future<void>.delayed(Duration.zero);
        await Future.wait([..._confirming.values]);
      }
      if (_found == 0) _say('복원할 구매가 없어요');
      if (ok && !bad) _say('구매를 복원했어요');
    } catch (e) {
      _say(e is StoreError ? e.message : (e is ApiError ? e.message : '구매 내역을 찾지 못했어요'), bad: true);
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  /// 결제창이 닫혔는데 스토어가 아무 말도 없는 때를 대비해 단추를 다시 살린다.
  void onResumed() {
    if (!_opening) return;
    _opening = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
