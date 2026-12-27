import 'dart:async';

import 'package:flutter/material.dart';

import '../app/billing.dart';
import '../app/theme.dart';
import '../services/account_api.dart' show ApiError;
import 'billing_parts.dart';

/// 휴대폰 번호 확인: 동의 → 번호 → 인증번호. 끝나면 [onDone].
/// 번호는 이 화면 안에만 있다가 사라진다 — 기기에도 저장하지 않는다.
class PhoneVerify extends StatefulWidget {
  const PhoneVerify({
    super.key,
    required this.billing,
    required this.onDone,
    this.why = '무료 이용을 한 사람당 한 번만 쓰게 하려고',
    this.without = '이 무료 이용만 쓸 수 없어요',
  });
  final Billing billing;

  /// 동의 글: 왜 묻는지, 동의하지 않으면 무엇을 못 하는지.
  final String why, without;
  final VoidCallback onDone;

  @override
  State<PhoneVerify> createState() => _PhoneVerifyState();
}

class _PhoneVerifyState extends State<PhoneVerify> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _agree = false, _busy = false;
  String? _error;

  /// 인증번호를 보낸 번호 (보낸 뒤 번호를 고치면 다시 보내야 한다).
  String? _sentTo;
  int _left = 0;
  Timer? _timer;

  String get _digits => _phone.text.replaceAll(RegExp(r'\D'), '');

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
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

  Future<void> _send() => _run(() async {
        final phone = _digits;
        final ttl = await widget.billing.api!.requestPhoneCode(phone);
        if (!mounted) return;
        _timer?.cancel();
        setState(() {
          _sentTo = phone;
          _code.clear();
          _left = ttl > 0 ? ttl : 180;
        });
        _timer = Timer.periodic(const Duration(seconds: 1), (t) {
          if (_left <= 1) t.cancel();
          if (mounted) setState(() => _left = _left > 0 ? _left - 1 : 0);
        });
      });

  Future<void> _verify() => _run(() async {
        final ok = await widget.billing.api!.verifyPhone(_sentTo!, _code.text.trim());
        if (!mounted) return;
        if (!ok) {
          setState(() => _error = '인증번호가 맞지 않아요');
          return;
        }
        _timer?.cancel();
        await widget.billing.refresh();
        if (mounted) widget.onDone();
      });

  List<(String, String)> get _consent => [
    ('무엇을', '휴대폰 번호'),
    ('왜', widget.why),
    ('얼마나', '번호는 저장하지 않아요. 같은 번호인지 확인할 때만 쓰는, 되돌릴 수 없는 암호값만 서비스를 운영하는 동안 보관해요'),
    ('안 하면', '동의하지 않아도 앱은 그대로 쓸 수 있고, ${widget.without}'),
  ];

  @override
  Widget build(BuildContext context) {
    if (widget.billing.entitlement?.phoneAvailable != true) {
      return const Text('휴대폰 번호 확인을 준비하고 있어요. 준비되면 여기에서 이어서 할 수 있어요.', style: kQuietBody);
    }
    final sent = _sentTo != null && _sentTo == _digits;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('휴대폰 번호 확인', style: kQuietHead),
      const SizedBox(height: 10),
      for (final (k, v) in _consent)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 62, child: Text(k, style: kQuietNote)),
            Expanded(child: Text(v, style: kQuietNote.copyWith(color: AppColors.inkSoft))),
          ]),
        ),
      Material(
        type: MaterialType.transparency,
        child: CheckboxListTile(
          key: const Key('phone-agree'),
          value: _agree,
          onChanged: (v) => setState(() => _agree = v == true),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('휴대폰 번호를 이렇게 쓰는 데 동의해요', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ),
      ),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            key: const Key('phone-number'),
            controller: _phone,
            enabled: _agree,
            keyboardType: TextInputType.phone,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '휴대폰 번호', hintText: '숫자만'),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          height: 54,
          child: OutlinedButton(
            key: const Key('phone-send'),
            onPressed: _agree && !_busy && _digits.length >= 10 && _digits.length <= 11 ? _send : null,
            child: Text(sent ? '다시 받기' : '인증번호 받기'),
          ),
        ),
      ]),
      if (sent) ...[
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              key: const Key('phone-code'),
              controller: _code,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '인증번호',
                helperText: _left > 0
                    ? '${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')} 안에 넣어 주세요'
                    : '시간이 지났어요. 인증번호를 다시 받아 주세요',
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 54,
            child: FilledButton(
              key: const Key('phone-verify'),
              onPressed: !_busy && _left > 0 && _code.text.trim().length >= 4 ? _verify : null,
              child: const Text('확인'),
            ),
          ),
        ]),
      ],
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!,
            key: const Key('phone-error'), style: kQuietBody.copyWith(color: AppColors.wrong, fontWeight: FontWeight.w700)),
      ],
    ]);
  }
}
