import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../services/community_api.dart';
import '../widgets/common.dart';
import 'community_screen.dart' show relTime;

/// 커뮤니티에서 차단한 사람들. 여기서 푼다.
class BlocksScreen extends StatefulWidget {
  const BlocksScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BlocksScreen()));

  @override
  State<BlocksScreen> createState() => _BlocksScreenState();
}

class _BlocksScreenState extends State<BlocksScreen> {
  List<BlockedPerson>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await AppScope.read(context).community?.blocks() ?? const <BlockedPerson>[];
      if (mounted) setState(() => _list = list);
    } on CommunityError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _unblock(BlockedPerson b) async {
    try {
      await AppScope.read(context).community?.unblock(b.id);
      await _load();
    } on CommunityError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    final list = _list;
    return Scaffold(
      appBar: AppBar(toolbarHeight: l.short ? 48 : null),
      body: SafeArea(
        top: false,
        child: ListView(padding: EdgeInsets.fromLTRB(l.gutter, 8, l.gutter, 40), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const PageTitle('차단한 사람', note: '이 사람들의 글과 댓글은 나에게 보이지 않아요'),
                const SizedBox(height: 16),
                if (_error != null)
                  EmptyState(
                      title: '불러오지 못했어요', message: _error, action: OutlinedButton(onPressed: _load, child: const Text('다시 시도')))
                else if (list == null)
                  const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                else if (list.isEmpty)
                  const EmptyState(title: '차단한 사람이 없어요')
                else
                  for (final b in list)
                    LedgerRow(b.name,
                        note: '${relTime(b.at)} 차단',
                        trailing: SectionAction('차단 풀기', key: Key('unblock-${b.id}'), onTap: () => _unblock(b))),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
