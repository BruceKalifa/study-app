import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart';
import '../app/theme.dart';
import '../services/account_api.dart' show ApiError;
import '../services/billing_api.dart';
import '../services/text_share.dart';
import '../widgets/billing_parts.dart';
import '../widgets/phone_verify.dart';

/// 친구 초대: 남은 초대권 → 보내기 → 보낸 초대 → 받은 보상.
class InviteScreen extends StatefulWidget {
  const InviteScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const InviteScreen()));

  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  late final Billing _b = AppScope.read(context).billing;
  InvitesInfo? _info;
  String? _error;
  bool _busy = false;

  /// 번호 확인이 끝나면 이어서 할 보내기 (카카오톡이면 true). null 이면 번호를 묻지 않는다.
  bool? _verifyFor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _toast(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));

  Future<void> _load() async {
    final api = _b.api;
    if (api == null) return;
    try {
      final i = await api.invites();
      if (mounted) {
        setState(() {
          _info = i;
          _error = null;
        });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = billingMessage(e));
    }
  }

  String _text(InviteItem i) {
    final t = (_info?.shareText ?? '').trim();
    final link = i.url.isNotEmpty ? i.url : 'solvit://invite/${i.code}';
    if (t.isEmpty) return '솔빗 초대장이에요. 링크를 열면 무료로 써 볼 수 있어요.\n$link';
    return t.contains(link) ? t : '$t\n$link';
  }

  Future<void> _share(InviteItem i, {bool kakao = false}) async {
    final text = _text(i);
    final ok = kakao ? await _b.share.kakao(text) : await _b.share.system(text);
    if (ok || !mounted) return;
    final copied = await _b.share.copy(text);
    if (mounted) _toast(copied ? '링크를 복사했어요. 친구에게 붙여 넣어 보내 주세요' : '링크를 보내지 못했어요');
  }

  /// 초대권 한 장으로 링크를 만들고 바로 보낸다.
  Future<void> _send({bool kakao = false}) => _run(() async {
        final InviteItem i;
        try {
          i = await _b.api!.createInvite();
        } on BillingError catch (e) {
          if (e.code != 'phone_needed') rethrow;
          await _b.refresh(); // 지금 번호를 확인할 수 있는지
          if (mounted) setState(() => _verifyFor = kakao);
          return;
        }
        await _load();
        if (mounted) await _share(i, kakao: kakao);
      });

  Future<void> _cancel(InviteItem i) async {
    if (!await askQuiet(context,
        title: '초대를 취소할까요?', body: '보낸 링크는 더 쓸 수 없게 되고, 초대권은 돌아와요.', ok: '초대 취소')) {
      return;
    }
    await _run(() async {
      await _b.api!.cancelInvite(i.id);
      await _load();
    });
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } on ApiError catch (e) {
      if (mounted) _toast(billingMessage(e));
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _windowLine(InviteWindow w) {
    final from = w.from == null ? null : fmtDayKey(w.from!), to = w.to == null ? null : fmtDayKey(w.to!);
    if (w.open) return to == null ? '지금 보낼 수 있어요.' : '$to까지 보낼 수 있어요. 친구도 $to까지 링크를 써야 해요.';
    return switch (w.reason) {
      'before' when from != null => '$from부터 ${to == null ? '' : '$to까지 '}보낼 수 있어요.',
      'after' => '이번 학기에 보낼 수 있는 기간이 끝났어요.',
      _ => '아직 초대를 보낼 수 있는 기간이 아니에요. 날짜가 정해지면 여기에 나와요.',
    };
  }

  static String _status(InviteItem i) => switch (i.status) {
        'sent' => '보냄',
        'using' => '사용 중',
        'paid' => '결제함',
        'ended' => '무료 이용 끝남',
        'refunded' => '환불함',
        'expired' => '기간 지남',
        _ => '취소됨',
      };

  static String _reward(RewardItem r) {
    final m = fmtMonths(r.months);
    if (r.status == 'revoked') return '친구가 환불해서 보상 $m이 취소됐어요';
    if (r.status == 'pending') return '보상 $m을 준비하고 있어요';
    return switch (r.kind) {
      'store_extend' => '다음 결제일이 $m 미뤄졌어요',
      'semester_extend' => '이용 기간이 $m 늘었어요',
      _ => '이용권 $m을 받았어요. 지금 이용이 끝나면 이어서 쓰여요',
    };
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context);
    final info = _info;
    return QuietPage(title: '친구 초대', children: [
      if (info == null && _error == null)
        const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator()))
      else if (info == null) ...[
        Text(_error!, style: kQuietBody),
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _load, child: const Text('다시 불러오기'))),
      ] else
        ..._body(info),
      const SizedBox(height: 40),
      const Divider(height: 1),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('invite-have-code'),
          onPressed: () => RedeemScreen.open(context),
          child: const Text('받은 초대 코드 넣기'),
        ),
      ),
    ]);
  }

  List<Widget> _body(InvitesInfo info) {
    final e = _b.entitlement;
    // 보내는 사람도 처음 한 번 번호를 확인한다. 아직 확인할 길이 없으면 누르기 전에 알린다
    final waiting = e != null && !e.phoneVerified && !e.phoneAvailable;
    final can = info.window.open && info.left > 0 && !_busy && !waiting;
    return [
      Text(info.left > 0 ? '초대권 ${info.left}장이 있어요' : '지금은 보낼 초대권이 없어요',
          key: const Key('invite-left'), style: kQuietTitle),
      const SizedBox(height: 10),
      const Text('친구는 과목 하나를 골라 무료로 써 볼 수 있어요. 친구가 구독하면 내 이용 기간이 늘어나요.', style: kQuietBody),
      const SizedBox(height: 10),
      Text(_windowLine(info.window), key: const Key('invite-window'), style: kQuietBody),
      if (info.left == 0) ...[
        const SizedBox(height: 10),
        const Text('초대권은 전 과목을 구독하거나 한 학기권을 사면 받아요.', style: kQuietNote),
      ],
      const SizedBox(height: 22),
      if (_verifyFor != null)
        PhoneVerify(
          key: const Key('invite-phone'),
          billing: _b,
          why: '한 사람이 자기 자신을 초대하는 것을 막으려고. 처음 보낼 때 한 번만 확인해요',
          without: '초대만 보낼 수 없어요',
          onDone: () {
            final kakao = _verifyFor!;
            setState(() => _verifyFor = null);
            _send(kakao: kakao);
          },
        )
      else ...[
      FilledButton(
        key: const Key('invite-send'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
        onPressed: can ? _send : null,
        child: Text(waiting ? '준비 중' : '초대 링크 보내기'),
      ),
      const SizedBox(height: 10),
      OutlinedButton(
        key: const Key('invite-kakao'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        onPressed: can ? () => _send(kakao: true) : null,
        child: const Text('카카오톡으로 보내기'),
      ),
      const SizedBox(height: 12),
      if (waiting)
        const Text('초대를 보내려면 휴대폰 번호 확인이 필요한데, 아직 준비하고 있어요.', style: kQuietNote)
      else
      const Text('링크 하나는 한 사람만 쓸 수 있고, 보낼 때마다 초대권을 한 장 써요.', style: kQuietNote),
      ],
      if (info.invites.isNotEmpty) ...[
        const SizedBox(height: 40),
        const Text('보낸 초대', style: kQuietHead),
        const SizedBox(height: 10),
        for (final i in info.invites) ...[const Divider(height: 1), _inviteRow(i)],
        const Divider(height: 1),
      ],
      if (info.rewards.isNotEmpty) ...[
        const SizedBox(height: 40),
        const Text('받은 보상', style: kQuietHead),
        const SizedBox(height: 10),
        for (final r in info.rewards) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_reward(r),
                  style: TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      fontWeight: FontWeight.w700,
                      color: r.status == 'granted' ? AppColors.ink : AppColors.inkMuted)),
              if (r.at > 0) Text(fmtYmd(r.at), style: kQuietNote),
            ]),
          ),
        ],
        const Divider(height: 1),
      ],
    ];
  }

  Widget _inviteRow(InviteItem i) {
    final sent = i.status == 'sent';
    final sub = i.status == 'using' && i.passEndsAt != null
        ? '${fmtLastDay(i.passEndsAt!)}까지 무료 이용'
        : i.sentAt > 0
            ? '${fmtYmd(i.sentAt)}에 보냄'
            : '';
    return Padding(
      key: Key('invite-${i.id}'),
      padding: EdgeInsets.fromLTRB(2, 14, 2, sent ? 4 : 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(i.friend.isEmpty ? '아직 쓰지 않은 링크' : i.friend,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
              if (sub.isNotEmpty) Text(sub, style: kQuietNote),
            ]),
          ),
          const SizedBox(width: 12),
          Text(_status(i),
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: switch (i.status) {
                    'paid' => AppColors.correct,
                    'using' => AppColors.accent,
                    'sent' => AppColors.inkSoft,
                    _ => AppColors.inkMuted,
                  })),
        ]),
        if (sent)
          Transform.translate(
            offset: const Offset(-12, 0),
            child: Row(children: [
              TextButton(
                  key: Key('invite-again-${i.id}'),
                  onPressed: _busy ? null : () => _share(i),
                  child: const Text('다시 보내기')),
              TextButton(
                  key: Key('invite-cancel-${i.id}'),
                  style: TextButton.styleFrom(foregroundColor: AppColors.inkMuted),
                  onPressed: _busy ? null : () => _cancel(i),
                  child: const Text('취소')),
            ]),
          ),
      ]),
    );
  }
}

/// 초대 받은 쪽: 코드 확인 → 휴대폰 번호 확인 → 과목 하나 고르기 → 시작.
class RedeemScreen extends StatefulWidget {
  const RedeemScreen({super.key, this.code});
  final String? code;

  static Future<void> open(BuildContext context, {String? code}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RedeemScreen(code: code)));

  @override
  State<RedeemScreen> createState() => _RedeemScreenState();
}

class _RedeemScreenState extends State<RedeemScreen> {
  late final Billing _b = AppScope.read(context).billing;
  final _input = TextEditingController();
  InviteCodeInfo? _info;
  String _code = '';
  String? _error, _subject;
  bool _busy = false, _done = false;

  @override
  void initState() {
    super.initState();
    _input.text = widget.code ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _b.refresh();
      if (mounted && (widget.code ?? '').isNotEmpty) await _check();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = billingMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() => _run(() async {
        final code = inviteCodeOf(_input.text);
        if (code == null) {
          setState(() => _error = '초대 코드나 링크를 넣어 주세요');
          return;
        }
        final info = await _b.api!.inviteCode(code);
        if (!mounted) return;
        if (!info.valid) {
          setState(() => _error = billingMessage(BillingError('쓸 수 없는 초대 코드예요', 400, info.reason ?? ''),
              used: '이미 다른 사람이 쓴 초대예요'));
          // 못 쓰는 코드를 앱을 켤 때마다 다시 묻지 않는다
          if (_b.pendingInvite == code) await _b.setInvite(null);
          return;
        }
        setState(() {
          _info = info;
          _code = code;
        });
      });

  Future<void> _start() => _run(() async {
        final e = await _b.api!.redeem(_code, _subject!);
        await _b.setInvite(null);
        await _b.apply(e);
        if (mounted) setState(() => _done = true);
      });

  /// 시작하기 전에 알 수 있는 거절 이유.
  String? _blocked() {
    final e = _b.entitlement;
    if (e == null) return '지금은 초대를 쓸 수 없어요. 잠시 뒤에 다시 해 주세요';
    String say(String code) => billingMessage(BillingError('', 400, code));
    if (e.freeForAll) return say('free_for_all');
    if (!e.canUseInvite && e.canUseInviteReason != null) return say(e.canUseInviteReason!);
    if (_b.using) return say('already_active');
    return null;
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context);
    return ListenableBuilder(
      listenable: _b,
      builder: (context, _) => QuietPage(title: '초대 받기', children: [
        if (_done) ..._doneBody() else if (_info == null) ..._codeBody() else ..._stepsBody(_info!),
        if (_error != null && !_done) ...[
          const SizedBox(height: 16),
          Text(_error!,
              key: const Key('redeem-error'), style: kQuietBody.copyWith(color: AppColors.wrong, fontWeight: FontWeight.w700)),
        ],
      ]),
    );
  }

  List<Widget> _codeBody() => [
        const Text('초대 코드를 넣어 주세요', style: kQuietTitle),
        const SizedBox(height: 10),
        const Text('친구가 보낸 링크를 그대로 붙여 넣어도 돼요.', style: kQuietBody),
        const SizedBox(height: 22),
        TextField(
          key: const Key('redeem-code'),
          controller: _input,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _check(),
          decoration: const InputDecoration(labelText: '초대 코드 또는 링크'),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('redeem-check'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
          onPressed: _busy ? null : _check,
          child: const Text('다음'),
        ),
      ];

  List<Widget> _stepsBody(InviteCodeInfo info) {
    final e = _b.entitlement;
    final blocked = _blocked();
    final head = [
      Text('${info.from.isEmpty ? '친구' : '${info.from}님'}의 초대', style: kQuietTitle),
      const SizedBox(height: 10),
      Text('과목 하나를 골라 ${fmtMonths(info.months)} 동안 무료로 써요. 끝나도 저절로 결제되지 않아요.', style: kQuietBody),
      const SizedBox(height: 28),
    ];
    if (blocked != null) return [...head, Text(blocked, key: const Key('redeem-blocked'), style: kQuietHead)];
    if (!e!.phoneVerified) return [...head, PhoneVerify(billing: _b, onDone: () => setState(() {}))];
    return [
      ...head,
      const Text('과목 고르기', style: kQuietHead),
      const SizedBox(height: 2),
      const Text('시작한 뒤에는 바꿀 수 없어요.', style: kQuietNote),
      const SizedBox(height: 10),
      if (e.subjects.isEmpty) const Text('아직 고를 과목이 없어요.', style: kQuietBody),
      for (final s in e.subjects) ...[
        const Divider(height: 1),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: Key('redeem-${s.id}'),
            onTap: () => setState(() => _subject = s.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
              child: Row(children: [
                Icon(_subject == s.id ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    size: 22, color: _subject == s.id ? AppColors.accent : AppColors.lineStrong),
                const SizedBox(width: 14),
                Expanded(child: Text(s.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              ]),
            ),
          ),
        ),
      ],
      const Divider(height: 1),
      const SizedBox(height: 22),
      FilledButton(
        key: const Key('redeem-start'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
        onPressed: _subject == null || _busy ? null : _start,
        child: const Text('무료로 시작하기'),
      ),
    ];
  }

  List<Widget> _doneBody() {
    final p = _b.entitlement?.pass;
    return [
      Text('${_b.entitlement?.subjectName(p?.subjectId ?? _subject) ?? ''} 교재를 열었어요',
          key: const Key('redeem-done'), style: kQuietTitle),
      if (p != null && p.endsAt > 0) ...[
        const SizedBox(height: 14),
        MarkedText('${fmtLastDay(p.endsAt)}까지'),
      ],
      const SizedBox(height: 14),
      const Text('기간이 끝나면 저절로 결제되지 않고, 구독 안내만 한 번 보여 드려요.', style: kQuietBody),
      const SizedBox(height: 22),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AppColors.accent),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('교재 보러 가기'),
      ),
    ];
  }
}
