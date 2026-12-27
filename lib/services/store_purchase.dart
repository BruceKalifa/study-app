import 'dart:async';
import 'dart:io';

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'billing_api.dart' show PlanInfo;

/// 스토어가 준 상품 하나. [price] 는 스토어가 만든 현지 가격 글자 그대로다 (앱은 계산도 바꾸기도 하지 않는다).
class StoreProduct {
  final String productId, basePlanId, price;
  final Object? raw;
  const StoreProduct({required this.productId, this.basePlanId = '', required this.price, this.raw});
}

enum StorePurchaseKind { pending, paid, canceled, failed }

/// 스토어가 알려 온 결제 한 건.
class StorePurchase {
  final StorePurchaseKind kind;
  final String productId, token;

  /// 결제할 때 붙인 솔빗 계정 표시 (구글만 돌려준다. 모르면 빈 값).
  final String accountTag;

  /// 이미 가지고 있는 상품이라 스토어가 결제창을 열지 않았다.
  final bool alreadyOwned;

  /// 스토어에 "처리했다" 고 아직 알리지 않은 결제.
  final bool unfinished;
  final Object? raw;
  const StorePurchase({
    required this.kind,
    this.productId = '',
    this.token = '',
    this.accountTag = '',
    this.alreadyOwned = false,
    this.unfinished = true,
    this.raw,
  });
}

class StoreError implements Exception {
  final String message;
  const StoreError(this.message);
  @override
  String toString() => message;
}

/// 구독 바꾸기: 쓰던 구독을 새 구독으로 갈아 끼운다 (둘 다 결제되지 않게).
class StoreReplace {
  final StorePurchase old;

  /// true 면 지금 바로, false 면 다음 결제일부터.
  final bool immediate;
  const StoreReplace(this.old, {required this.immediate});
}

/// 스토어와 주고받는 일만 한다. 갈아 끼울 수 있게 나눠 두었다 (시험은 가짜 스토어로).
abstract class StoreFront {
  /// google | apple (서버에 보내는 이름). 스토어가 없는 기기는 빈 값.
  String get id;

  /// 화면에 보이는 이름.
  String get label;

  /// 구독끼리 바꿀 때 쓰던 구독을 앱이 직접 넘겨야 하는 스토어 (구글).
  bool get needsReplace;

  Stream<StorePurchase> get events;
  Future<bool> available();

  /// 요금제 id → 스토어 상품. 스토어가 모르는 요금제는 빠진다.
  Future<Map<String, StoreProduct>> products(List<PlanInfo> plans);

  /// 결제창을 연다. 결과는 [events] 로 온다.
  Future<bool> buy(StoreProduct p, {required String accountTag, StoreReplace? replace});

  /// 이 기기의 스토어 계정이 지금 가진 결제 (구글). 애플은 빈 목록 — 못 끝낸 결제는 [events] 로 다시 온다.
  Future<List<StorePurchase>> owned();

  /// 사용자가 "구매 복원" 을 눌렀을 때. 찾은 결제는 [events] 로 온다.
  Future<void> restore();

  /// 서버가 확인해 준 뒤에만 부른다. [consume]: 다시 살 수 있게 비운다 (한 학기권).
  Future<void> finish(StorePurchase p, {required bool consume});

  static StoreFront platform() =>
      Platform.isAndroid || Platform.isIOS ? PluginStore(google: Platform.isAndroid) : const NoStore();
}

/// 스토어가 없는 기기.
class NoStore implements StoreFront {
  const NoStore();
  @override
  String get id => '';
  @override
  String get label => '스토어';
  @override
  bool get needsReplace => false;
  @override
  Stream<StorePurchase> get events => const Stream.empty();
  @override
  Future<bool> available() async => false;
  @override
  Future<Map<String, StoreProduct>> products(List<PlanInfo> plans) async => const {};
  @override
  Future<bool> buy(StoreProduct p, {required String accountTag, StoreReplace? replace}) async => false;
  @override
  Future<List<StorePurchase>> owned() async => const [];
  @override
  Future<void> restore() async {}
  @override
  Future<void> finish(StorePurchase p, {required bool consume}) async {}
}

/// 공식 in_app_purchase 패키지.
class PluginStore implements StoreFront {
  PluginStore({required this.google});
  final bool google;

  static const _wait = Duration(seconds: 12);

  InAppPurchase get _iap => InAppPurchase.instance;
  InAppPurchaseAndroidPlatformAddition get _android =>
      _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();

  @override
  String get id => google ? 'google' : 'apple';
  @override
  String get label => google ? '구글 플레이' : '앱스토어';
  @override
  bool get needsReplace => google;

  @override
  Stream<StorePurchase> get events => _iap.purchaseStream.expand((list) => [for (final p in list) _event(p)]);

  static StorePurchase _event(PurchaseDetails p) {
    var kind = switch (p.status) {
      PurchaseStatus.pending => StorePurchaseKind.pending,
      PurchaseStatus.purchased || PurchaseStatus.restored => StorePurchaseKind.paid,
      PurchaseStatus.canceled => StorePurchaseKind.canceled,
      PurchaseStatus.error => StorePurchaseKind.failed,
    };
    var tag = '';
    if (p is GooglePlayPurchaseDetails) {
      tag = p.billingClientPurchase.obfuscatedAccountId ?? '';
      // 복원하면 패키지가 상태를 모두 "restored" 로 덮어쓴다 — 아직 돈이 안 들어온 결제는 다시 대기로 돌린다
      if (kind == StorePurchaseKind.paid && p.billingClientPurchase.purchaseState != PurchaseStateWrapper.purchased) {
        kind = StorePurchaseKind.pending;
      }
    }
    return StorePurchase(
      kind: kind,
      productId: p.productID,
      token: p.verificationData.serverVerificationData,
      accountTag: tag,
      alreadyOwned: '${p.error?.message}'.contains('itemAlreadyOwned'),
      unfinished: p.pendingCompletePurchase,
      raw: p,
    );
  }

  @override
  Future<bool> available() async {
    try {
      return await _iap.isAvailable().timeout(_wait);
    } catch (_) {
      return false; // 플레이 스토어가 없는 기기
    }
  }

  @override
  Future<Map<String, StoreProduct>> products(List<PlanInfo> plans) async {
    final ids = {for (final p in plans) p.productIdFor(id)}..remove('');
    if (ids.isEmpty) return const {};
    final r = await _iap.queryProductDetails(ids).timeout(_wait);
    final out = <String, StoreProduct>{};
    for (final plan in plans) {
      for (final d in r.productDetails) {
        if (d.id != plan.productIdFor(id) || d.price.isEmpty) continue;
        var base = '';
        if (d is GooglePlayProductDetails) {
          final i = d.subscriptionIndex;
          if (plan.autoRenew != (i != null)) continue; // 구독과 한 번 결제를 섞지 않는다
          if (i != null) {
            // 구독 하나가 base plan · offer 마다 따로 온다 — 정해 둔 base plan 의 정가만 쓴다
            final o = d.productDetails.subscriptionOfferDetails![i];
            if (o.offerId != null) continue;
            if (plan.googleBasePlanId.isNotEmpty && o.basePlanId != plan.googleBasePlanId) continue;
            base = o.basePlanId;
          }
        }
        out[plan.id] = StoreProduct(productId: d.id, basePlanId: base, price: d.price, raw: d);
        break;
      }
    }
    return out;
  }

  @override
  Future<bool> buy(StoreProduct p, {required String accountTag, StoreReplace? replace}) {
    final d = p.raw as ProductDetails;
    final old = replace?.old.raw;
    return _iap.buyNonConsumable(
      purchaseParam: d is GooglePlayProductDetails
          ? GooglePlayPurchaseParam(
              productDetails: d,
              applicationUserName: accountTag,
              offerToken: d.offerToken,
              changeSubscriptionParam: old is GooglePlayPurchaseDetails
                  ? ChangeSubscriptionParam(
                      oldPurchaseDetails: old,
                      // 구글 권장: 올릴 때는 차액만 바로, 내릴 때는 다음 결제일부터
                      replacementMode:
                          replace!.immediate ? ReplacementMode.chargeProratedPrice : ReplacementMode.deferred,
                    )
                  : null,
            )
          : PurchaseParam(productDetails: d, applicationUserName: accountTag),
    );
  }

  @override
  Future<List<StorePurchase>> owned() async {
    if (!google) return const [];
    final r = await _android.queryPastPurchases().timeout(_wait);
    if (r.error != null) throw const StoreError('스토어에서 구매 내역을 받지 못했어요');
    return [for (final p in r.pastPurchases) _event(p)];
  }

  @override
  Future<void> restore() => _iap.restorePurchases().timeout(const Duration(seconds: 40));

  @override
  Future<void> finish(StorePurchase p, {required bool consume}) async {
    final d = p.raw;
    if (d is! PurchaseDetails) return;
    if (google && consume) {
      final r = await _android.consumePurchase(d).timeout(_wait);
      if (r.responseCode != BillingResponse.ok && r.responseCode != BillingResponse.itemNotOwned) {
        throw const StoreError('스토어에 알리지 못했어요');
      }
      return;
    }
    if (d.pendingCompletePurchase) await _iap.completePurchase(d).timeout(_wait);
  }
}
