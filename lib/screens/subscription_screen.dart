import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart';
import '../app/purchases.dart';
import '../app/theme.dart';
import '../services/account_api.dart' show ApiError;
import '../services/billing_api.dart';
import '../widgets/billing_parts.dart';
import '../widgets/phone_verify.dart';

/// 요금제 이름. 가격은 코드에 없다 — 스토어가 준 글자만 보여 준다.
String planName(String id) => switch (id) {
      'single_monthly' => '한 과목',
      'all_monthly' => '전 과목',
      'all_semester' => '전 과목 한 학기권',
      _ => '구독',
    };

/// 서버가 아직 상품을 주지 않아도 무엇이 있는지는 보여 준다 (months 0 = 기간은 아직 모름).
const _known = [
  PlanInfo(id: 'single_monthly', autoRenew: true, allSubjects: false),
  PlanInfo(id: 'all_monthly', autoRenew: true, allSubjects: true),
  PlanInfo(id: 'all_semester', autoRenew: false, allSubjects: true, months: 0),
];

/// 구독: 쿠폰(있으면) → 지금 상태 → 요금제 셋 → 결제 단추 하나.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key, this.subjectId});

  /// 잠긴 교재를 눌러서 왔으면 그 과목.
  final String? subjectId;

  static Future<void> open(BuildContext context, {String? subjectId}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SubscriptionScreen(subjectId: subjectId)));

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  late final Billing _b = AppScope.read(context).billing;
  Purchases get _p => _b.purchases;
  String _picked = 'all_monthly';
  late String? _subject = widget.subjectId;
  bool _saving = false, _phone = false;
  String? _couponError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _p.clearNote();
      unawaited(_b.refresh());
      unawaited(_p.refreshPlans());
    });
  }

  void _toast(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));

  Future<bool> _ask(String title, String body, String ok) => askQuiet(context, title: title, body: body, ok: ok);

  /// 고른 과목 (지금은 없는 과목 id 면 아직 안 고른 것으로 본다).
  String? get _subjectOk => (_b.entitlement?.subjects ?? const []).any((s) => s.id == _subject) ? _subject : null;

  Future<void> _pickSubject() async {
    final id = await pickSubject(context, _b.entitlement?.subjects ?? const [], current: _subject);
    if (id != null && mounted) setState(() => _subject = id);
  }

  // ------------------------------------------------------------ 쿠폰

  Future<void> _useCoupon(CouponInfo c) async {
    if (c.needsPhone && _b.entitlement?.phoneVerified != true) {
      setState(() => _phone = true);
      return;
    }
    if (!await _ask(
            '지금 쿠폰을 쓸까요?',
            '오늘부터 ${fmtLastDay(_b.couponEndsAt(c))}까지 전 과목을 무료로 쓸 수 있어요.\n\n'
                '한 번 시작하면 멈추거나 되돌릴 수 없어요. '
                '시험 기간에 맞춰 ${c.useBy == null ? '나중에' : '${fmtLastDay(c.useBy!)}까지 아무 때나'} 써도 돼요.',
            '쓰기') ||
        !mounted) {
      return;
    }
    setState(() {
      _saving = true;
      _couponError = null;
    });
    try {
      final e = await _b.api!.useCoupon();
      await _b.apply(e);
      if (!mounted) return;
      final top = PrimaryScrollController.maybeOf(context);
      if (top != null && top.hasClients) top.jumpTo(0); // 끝나는 날이 맨 위에 있다
      _toast('이제 모든 교재를 쓸 수 있어요');
    } on ApiError catch (e) {
      unawaited(_b.refresh());
      if (mounted) setState(() => _couponError = billingMessage(e, coupon: true));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _coupon(CouponInfo c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('첫 ${fmtMonths(c.months)} 무료 쿠폰이 있어요', key: const Key('coupon-title'), style: kQuietTitle),
      const SizedBox(height: 10),
      Text('전 과목 교재를 모두 쓸 수 있어요. 누른 날부터 ${fmtMonths(c.months)}이고, 누르기 전에는 기간이 줄지 않아요.', style: kQuietBody),
      if (c.useBy != null) ...[
        const SizedBox(height: 14),
        MarkedText('${fmtLastDay(c.useBy!)}까지 쓸 수 있어요', key: const Key('coupon-useby')),
      ],
      const SizedBox(height: 22),
      // 확인이 끝나면 onDone 이 이어서 진행한다 (여기서 먼저 걷어 내면 이어지지 않는다)
      if (_phone)
        PhoneVerify(
            billing: _b,
            onDone: () {
              setState(() => _phone = false);
              final now = _b.usableCoupon;
              if (now != null) _useCoupon(now);
            })
      else
        FilledButton(
          key: const Key('coupon-use'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
          onPressed: _saving ? null : () => _useCoupon(c),
          child: const Text('쿠폰 쓰기'),
        ),
      const SizedBox(height: 12),
      const Text('끝나도 저절로 결제되지 않아요.', style: kQuietNote),
    ]);
  }

  // ------------------------------------------------------------ 구독 바꾸기·사기

  /// 이미 쓰는 한 과목 구독의 과목 정하기·바꾸기 (서버가 다음 결제일부터 바꾼다).
  Future<void> _changeSubject(SubscriptionInfo s) async {
    final now = s.nextSubjectId ?? s.subjectId;
    final id = await pickSubject(context, _b.entitlement?.subjects ?? const [],
        current: now, title: s.needsSubject ? '과목 고르기' : '다음 결제일부터 볼 과목');
    if (id == null || !mounted || id == now) return;
    setState(() => _saving = true);
    try {
      final e = await _b.api!.chooseSubject(id);
      await _b.apply(e);
      if (mounted) _toast(s.needsSubject ? '${e.subjectName(id)} 교재를 열었어요' : '다음 결제일부터 ${e.subjectName(id)} 교재를 볼 수 있어요');
    } on ApiError catch (e) {
      if (mounted) _toast(billingMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _manage() async {
    final sub = _b.entitlement?.subscription;
    final ok = await _b.share.manageSubscriptions(_p.plan(sub?.plan)?.productIdFor(_p.store.id) ?? '');
    if (!ok && mounted) _toast('${_storeName(sub?.store)} 앱의 "구독" 메뉴에서 볼 수 있어요');
  }

  String _storeName(String? id) => switch (id) { 'google' => '구글 플레이', 'apple' => '앱스토어', _ => _p.store.label };

  Future<void> _buy(PlanInfo plan) async {
    final e = _b.entitlement;
    final sub = e?.subscription;
    if (!plan.allSubjects && _subjectOk == null) {
      await _pickSubject();
      if (_subjectOk == null) return;
    }
    if (!mounted) return;
    final freeEnd = e?.coupon?.active == true ? e!.coupon!.endsAt : (e?.pass?.active == true ? e!.pass!.endsAt : 0);
    if (sub != null && sub.live) {
      final semester = sub.plan == 'all_semester';
      if (!plan.autoRenew) {
        if (sub.autoRenew &&
            !await _ask('월 구독은 따로 해지해야 해요',
                '한 학기권을 사도 지금 쓰는 월 구독은 저절로 끝나지 않아요. 두 번 결제되지 않게 구독 관리에서 월 구독을 해지해 주세요.', '알겠어요, 계속')) {
          return;
        }
      } else if (semester) {
        if (!await _ask('한 학기권이 아직 남았어요',
            '${fmtLastDay(sub.endsAt)}까지 전 과목을 쓸 수 있어요. 지금 구독하면 기간이 겹치고 바로 결제돼요.', '그래도 구독')) {
          return;
        }
      } else if (!plan.allSubjects) {
        if (!await _ask('한 과목으로 바꿀까요?', '다음 결제일부터 한 과목으로 바뀌어요. 그때까지는 전 과목을 그대로 써요.', '바꾸기')) return;
      } else {
        if (!await _ask('전 과목으로 바꿀까요?', '지금 바로 모든 교재가 열려요. 결제할 금액은 스토어 결제창에서 확인할 수 있어요.', '바꾸기')) return;
      }
    } else if (_b.usableCoupon != null) {
      if (!await _ask('무료 쿠폰이 남아 있어요', '쿠폰을 먼저 쓰면 그동안은 결제하지 않아도 돼요. 구독하는 동안에는 쿠폰을 쓸 수 없어요.', '그래도 구독')) return;
    } else if (freeEnd > 0) {
      if (!await _ask('무료 이용이 아직 남았어요', '${fmtLastDay(freeEnd)}까지 무료로 쓸 수 있어요. 지금 구독하면 기간이 겹치고 바로 결제돼요.', '그래도 구독')) return;
    }
    if (mounted) await _p.buy(plan, subjectId: plan.allSubjects ? null : _subjectOk);
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_b, _p]),
      builder: (context, _) {
        final e = _b.entitlement;
        final free = e == null || e.freeForAll;
        final sub = e?.subscription;
        final live = sub != null && sub.live;
        final coupon = _b.usableCoupon;
        return QuietPage(title: '구독', children: [
          if (coupon != null) ...[
            _coupon(coupon),
          ] else if (e == null)
            const Text('지금은 모든 교재를 쓸 수 있어요', style: kQuietTitle)
          else if (free)
            _free(e)
          else
            _status(e),
          if (_couponError != null) ...[
            const SizedBox(height: 14),
            Text(_couponError!,
                key: const Key('coupon-error'),
                style: kQuietBody.copyWith(color: AppColors.wrong, fontWeight: FontWeight.w700)),
          ],
          if (live && free) ...[const SizedBox(height: 32), _subscription(e!, sub)],
          if (!free) ...[
            SizedBox(height: coupon != null ? 44 : 32),
            if (coupon != null) ...[const Text('구독', style: kQuietHead), const SizedBox(height: 12)],
            ..._plans(e, quiet: coupon != null),
          ],
          if (_p.note != null) ...[
            const SizedBox(height: 16),
            Text(_p.note!,
                key: const Key('sub-note'),
                style: kQuietBody.copyWith(color: _p.noteBad ? AppColors.wrong : AppColors.ink, fontWeight: FontWeight.w700)),
          ],
          if (e != null && (!free || live)) ...[
            const SizedBox(height: 20),
            Wrap(spacing: 4, children: [
              TextButton(
                  key: const Key('sub-restore'), onPressed: _p.busy ? null : _p.restore, child: const Text('구매 복원')),
              TextButton(key: const Key('sub-manage'), onPressed: _manage, child: const Text('구독 관리·해지')),
            ]),
          ],
        ]);
      },
    );
  }

  Widget _free(Entitlement e) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('지금은 모두 무료예요', style: kQuietTitle),
        const SizedBox(height: 10),
        const Text('모든 과목의 교재를 결제 없이 쓸 수 있어요.', style: kQuietBody),
        if (e.freeUntil != null) ...[
          const SizedBox(height: 14),
          MarkedText('${fmtLastDay(e.freeUntil!)}까지', key: const Key('free-until')),
        ],
        const SizedBox(height: 14),
        Text(
            '무료 기간이 끝나도 저절로 결제되지 않아요.'
            '${e.coupon?.available == true ? ' 받은 무료 쿠폰은 그대로 남아 있어요.' : ''}',
            style: kQuietNote),
      ]);

  // ------------------------------------------------------------ 지금 상태

  Widget _status(Entitlement e) {
    final sub = e.subscription, pass = e.pass, coupon = e.coupon;
    final lines = <Widget>[];
    void freeLines(String title, int endsAt) => lines.addAll([
          Text(title, style: kQuietTitle),
          const SizedBox(height: 14),
          MarkedText('${fmtLastDay(endsAt)}까지', key: const Key('free-until')),
          const SizedBox(height: 14),
          const Text('끝나도 저절로 결제되지 않아요.', style: kQuietNote),
        ]);
    if (sub != null && sub.live) {
      lines.add(_subscription(e, sub));
    } else if (coupon != null && coupon.active) {
      freeLines('무료 쿠폰으로 전 과목 이용 중', coupon.endsAt);
    } else if (pass != null && pass.active) {
      freeLines('${e.subjectName(pass.subjectId)} 무료 이용 중', pass.endsAt);
    } else if (e.source == 'credit' && e.until != null) {
      lines.addAll([
        const Text('받은 이용권을 쓰는 중', style: kQuietTitle),
        const SizedBox(height: 8),
        Text('${fmtLastDay(e.until!)}까지 전 과목을 쓸 수 있어요.', style: kQuietBody),
      ]);
    } else {
      final freeEnd = [
        if (coupon != null && coupon.ended) coupon.endsAt,
        if (pass != null) pass.endsAt,
      ].fold(0, (int a, int b) => a > b ? a : b);
      final wasFree = freeEnd > 0 && freeEnd >= (sub?.endsAt ?? 0);
      lines.addAll([
        Text(wasFree ? '무료 이용이 끝났어요' : (sub != null ? '이용 기간이 끝났어요' : '교재를 보려면 구독이 필요해요'), style: kQuietTitle),
        const SizedBox(height: 8),
        Text('${wasFree ? '결제된 것은 없어요. ' : ''}필기와 풀이 기록은 그대로 있고, 구독하면 이어서 쓸 수 있어요.', style: kQuietBody),
        if (coupon?.status == 'expired') ...[
          const SizedBox(height: 8),
          const Text('무료 쿠폰은 쓸 수 있는 날이 지났어요.', style: kQuietNote),
        ],
      ]);
    }
    if (_b.coupon != null) {
      lines.addAll([
        const SizedBox(height: 10),
        Text(
            '무료 쿠폰도 남아 있어요. 지금 이용이 끝난 뒤에 쓸 수 있어요'
            '${_b.coupon!.useBy != null ? ' (${fmtLastDay(_b.coupon!.useBy!)}까지).' : '.'}',
            key: const Key('coupon-later'),
            style: kQuietBody),
      ]);
    }
    if (_b.lockReason == LockReason.needsOnline && _b.hasLocks) {
      lines.addAll([const SizedBox(height: 10), const Text('인터넷에 한 번 연결하면 이용권을 확인하고 교재를 열어요.', style: kQuietBody)]);
    }
    if (e.creditMonths > 0) {
      lines.addAll([
        const SizedBox(height: 10),
        Text('받은 이용권 ${fmtMonths(e.creditMonths)}이 남아 있어요. 지금 이용이 끝나면 이어서 쓰여요.', style: kQuietBody),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines);
  }

  Widget _subscription(Entitlement e, SubscriptionInfo s) {
    final end = s.endsAt;
    final when = s.plan == 'all_semester'
        ? '${fmtLastDay(end)}까지 쓸 수 있어요. 자동으로 결제되지 않아요.'
        : s.grace
            ? '결제가 되지 않았어요. 스토어에서 결제 수단을 확인해 주세요. 그동안은 계속 쓸 수 있어요.'
            : s.canceled || !s.autoRenew
                ? '해지했어요. ${fmtLastDay(end)}까지 쓸 수 있고, 더 결제되지 않아요.'
                : '다음 결제일은 ${fmtYmd(end)}이에요. ${_storeName(s.store)}에서 자동으로 결제돼요.';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${planName(s.plan)} 이용 중', style: kQuietTitle),
      const SizedBox(height: 8),
      Text(when, key: const Key('sub-when'), style: s.grace ? kQuietBody.copyWith(color: AppColors.wrong) : kQuietBody),
      if (s.plan == 'single_monthly') ...[
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.needsSubject || s.subjectId == null ? '아직 과목을 고르지 않았어요' : e.subjectName(s.subjectId), style: kQuietHead),
              if (s.nextSubjectId != null && s.nextSubjectId != s.subjectId)
                Text('${fmtYmd(end)}부터 ${e.subjectName(s.nextSubjectId)}', style: kQuietNote),
            ]),
          ),
          TextButton(
            key: const Key('sub-subject'),
            onPressed: _saving ? null : () => _changeSubject(s),
            child: Text(s.needsSubject ? '과목 고르기' : '과목 바꾸기'),
          ),
        ]),
      ],
    ]);
  }

  // ------------------------------------------------------------ 요금제

  List<Widget> _plans(Entitlement e, {required bool quiet}) {
    final server = _p.plans?.plans ?? const <PlanInfo>[];
    final list = [
      for (final k in _known) server.where((p) => p.id == k.id).firstOrNull ?? k,
      for (final p in server)
        if (!_known.any((k) => k.id == p.id)) p,
    ];
    final plan = list.where((p) => p.id == _picked).firstOrNull ?? list.first;
    final sub = e.subscription;
    final using = sub != null && sub.live && sub.plan == plan.id;
    final ready = _p.plans?.open == true && (_p.plans?.accountTag ?? '').isNotEmpty && _p.products[plan.id] != null;
    final onBuy = ready && !using && !_p.busy ? () => _buy(plan) : null;
    final label = _p.busy
        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.inkMuted))
        : Text(using
            ? '이용 중'
            : !ready
                ? '준비 중'
                : !plan.autoRenew
                    ? '한 번 결제하기'
                    : sub != null && sub.live && sub.plan != 'all_semester'
                        ? '${planName(plan.id)}으로 바꾸기'
                        : '구독하기');
    return [
      for (final p in list) ...[const Divider(height: 1), _planRow(e, p)],
      const Divider(height: 1),
      const SizedBox(height: 22),
      if (!using && _b.account != null) ...[
        // 다른 솔빗 계정에 결제하는 실수를 막는다
        Text('지금 로그인한 ${_b.account!.name}(${_b.account!.loginId}) 계정으로 이용해요',
            key: const Key('sub-account'), style: kQuietBody.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
      ],
      // 강조하는 단추는 한 화면에 하나 — 쿠폰이 있으면 쿠폰 쪽이다
      if (quiet)
        OutlinedButton(
            key: const Key('sub-buy'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: onBuy,
            child: label)
      else
        FilledButton(
            key: const Key('sub-buy'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
            onPressed: onBuy,
            child: label),
      const SizedBox(height: 12),
      Text(_small(plan, using ? sub : null), key: const Key('sub-small'), style: kQuietNote),
    ];
  }

  String _small(PlanInfo p, SubscriptionInfo? using) {
    if (using != null && using.canceled) return '다시 구독하려면 아래 "구독 관리·해지"에서 구독을 다시 켜 주세요.';
    if (!p.autoRenew) {
      return '한 번 결제하면 ${p.months > 0 ? '${p.months}개월' : '한 학기'} 동안 써요. '
          '자동 갱신이 없어서 기간이 끝나도 더 결제되지 않아요.';
    }
    return '${_every(p)} 자동으로 결제돼요. ${_p.store.label}의 구독 관리에서 언제든 해지할 수 있고, 해지해도 이미 결제한 기간까지는 써요. '
        '앱을 지우는 것만으로는 해지되지 않아요.'
        '${p.allSubjects ? '' : ' 과목은 나중에 바꿀 수 있고, 다음 결제일부터 바뀌어요.'}';
  }

  static String _every(PlanInfo p) => p.months <= 1 ? '매달' : '${p.months}개월마다';

  Widget _planRow(Entitlement e, PlanInfo p) {
    final on = _picked == p.id;
    final price = _p.products[p.id]?.price;
    final desc = !p.allSubjects
        ? '과목 하나를 골라 그 과목 교재를 모두'
        : p.autoRenew
            ? '모든 과목의 교재를 모두'
            : '모든 과목을 ${p.months > 0 ? '${p.months}개월' : '한 학기'} 동안\n한 번 결제, 자동 갱신 없음';
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        selected: on,
        button: true,
        child: InkWell(
          key: Key('plan-${p.id}'),
          onTap: () => setState(() => _picked = p.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    size: 22, color: on ? AppColors.accent : AppColors.lineStrong),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(planName(p.id),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                  const SizedBox(height: 3),
                  Text(desc, style: kQuietNote.copyWith(fontSize: 13.5)),
                  if (on && !p.allSubjects && !(e.subscription?.live == true && e.subscription?.plan == p.id))
                    InkWell(
                      key: const Key('plan-subject'),
                      onTap: _pickSubject,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 6),
                        child: Text(_subjectOk == null ? '과목 고르기' : '${e.subjectName(_subjectOk)}  ·  바꾸기',
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.accent)),
                      ),
                    ),
                ]),
              ),
              const SizedBox(width: 14),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(price ?? '준비 중',
                    key: Key('price-${p.id}'),
                    style: TextStyle(
                        fontSize: price == null ? 14 : 17,
                        fontWeight: price == null ? FontWeight.w600 : FontWeight.w800,
                        color: price == null ? AppColors.inkMuted : AppColors.ink,
                        fontFeatures: AppColors.tabular)),
                if (price != null) Text(p.autoRenew ? _every(p) : '한 번', style: kQuietNote),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
