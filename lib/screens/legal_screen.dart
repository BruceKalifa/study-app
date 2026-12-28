import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../services/legal.dart';
import '../widgets/common.dart';

/// 이용약관·개인정보처리방침 읽기. 가입하기 전에도 열린다.
class LegalScreen extends StatefulWidget {
  const LegalScreen({super.key, required this.doc});
  final LegalDoc doc;

  static Future<void> open(BuildContext context, LegalDoc doc) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LegalScreen(doc: doc)));

  @override
  State<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends State<LegalScreen> {
  Future<LegalText>? _text;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _text ??= LegalText.load(widget.doc, AppScope.read(context).serverAddress);
  }

  static Widget _line(String line) {
    final body = AppText.row.copyWith(fontSize: 15.5, height: 1.75, fontWeight: FontWeight.w400);
    if (line.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 30, bottom: 6),
        child: Semantics(header: true, child: Text(line.substring(3), style: AppText.row.copyWith(fontSize: 18, fontWeight: FontWeight.w600))),
      );
    }
    if (line.startsWith('- ')) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 16, child: Text('·', style: body)),
          Expanded(child: Text(line.substring(2), style: body)),
        ]),
      );
    }
    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(line, style: body));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    return Scaffold(
      appBar: AppBar(toolbarHeight: l.short ? 48 : null),
      body: SafeArea(
        top: false,
        child: FutureBuilder<LegalText>(
          future: _text,
          builder: (context, snap) {
            final t = snap.data;
            if (t == null) return const Center(child: CircularProgressIndicator());
            return SelectionArea(
              child: SingleChildScrollView(
                key: const Key('legal-text'),
                padding: EdgeInsets.fromLTRB(l.gutter, 8, l.gutter, 60),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      PageTitle(t.title),
                      const SizedBox(height: 12),
                      for (final line in t.body.split('\n'))
                        if (line.trim().isNotEmpty) _line(line),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 가입 화면의 필수 동의 한 줄. 눌러 읽을 수 있는 글 두 개가 아래에 붙는다.
class LegalAgreeRow extends StatelessWidget {
  const LegalAgreeRow({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        MergeSemantics(
          child: InkWell(
            onTap: () => onChanged(!value),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            child: Row(children: [
              Transform.translate(
                offset: const Offset(-12, 0), // 네모를 입력 칸 왼쪽 끝에 맞춘다
                child: Checkbox(key: const Key('auth-agree'), value: value, onChanged: (v) => onChanged(v == true)),
              ),
              Expanded(
                child: Transform.translate(
                  offset: const Offset(-8, 0),
                  child: Text('만 14세 이상이고, 이용약관과 개인정보 수집·이용에 동의해요 (필수)',
                      style: AppText.row.copyWith(fontSize: 15.5, color: AppColors.inkSoft)),
                ),
              ),
            ]),
          ),
        ),
        const Padding(padding: EdgeInsets.only(left: 32), child: LegalLinks()),
      ]);
}

/// 설정에 놓는 두 줄.
class LegalSection extends StatelessWidget {
  const LegalSection({super.key});

  @override
  Widget build(BuildContext context) => Section('약관과 개인정보', children: [
        for (final d in LegalDoc.values) LedgerRow(d.label, key: Key('legal-${d.name}'), onTap: () => LegalScreen.open(context, d)),
      ]);
}

/// "이용약관 · 개인정보처리방침" 글자 단추 두 개.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});

  @override
  Widget build(BuildContext context) => Wrap(children: [
        for (final d in LegalDoc.values)
          SectionAction(d.label, key: Key('legal-${d.name}'), onTap: () => LegalScreen.open(context, d)),
      ]);
}
