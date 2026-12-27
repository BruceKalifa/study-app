import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../services/live_sync.dart';
import '../widgets/common.dart';
import '../widgets/logo.dart';
import 'dashboard_screen.dart';
import 'community_screen.dart';
import 'library_screen.dart';
import 'onboarding_screen.dart';
import 'planner_screen.dart';
import 'questions_screen.dart';
import 'settings_screen.dart';
import 'wrong_note_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => HomeShellState();
}

/// 학생 화면의 탭 번호 (홈에서 다른 탭으로 보낼 때 쓴다).
abstract final class StudentTab {
  static const home = 0, books = 1, wrong = 2, planner = 3, questions = 4, community = 5, settings = 6;
}

class HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// 공부에 꼭 필요한 것만: 통계·풀이 기록은 학습관리 안으로, 연습장·내 문제(출제)는 뺐다.
  static const _dests = ['오늘', '내 교재', '오답', '학습 관리', '질문', '커뮤니티', '설정'];

  void go(int tab) => setState(() => _tab = tab);

  /// 질문은 선생님과 연결된 계정에서만 보인다 (혼자 쓰면 보낼 곳이 없다).
  List<int> _visible(AppState app) => [
        for (var i = 0; i < _dests.length; i++)
          if (i != StudentTab.questions || app.signedIn) i
      ];

  Widget _page(int i) {
    switch (i) {
      case 0:
        return DashboardScreen(onNavigate: go);
      case 1:
        return const LibraryScreen();
      case 2:
        return const WrongNoteScreen();
      case 3:
        return const PlannerScreen();
      case 4:
        return const QuestionsScreen();
      case 5:
        return const CommunityScreen();
      default:
        return const SettingsScreen();
    }
  }

  /// 이름 옆 작은 숫자: 복습할 문제, 읽지 않은 답변.
  static int _count(AppState app, int tab) =>
      tab == StudentTab.wrong ? app.dueCount : (tab == StudentTab.questions ? app.unreadAnswers : 0);

  /// 폰 아래 줄에 두는 탭 (나머지는 더보기).
  static const _phoneTabs = [StudentTab.home, StudentTab.books, StudentTab.wrong, StudentTab.planner];

  /// 더보기 — 아래 줄에 없는 화면들.
  Future<void> _showMore(BuildContext context) async {
    final app = AppScope.read(context);
    final rest = [for (final i in _visible(app)) if (!_phoneTabs.contains(i)) i];
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.82),
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(AppLayout.of(ctx).gutter, 16, AppLayout.of(ctx).gutter, 12),
          children: [
            for (final (n, i) in rest.indexed)
              LedgerRow(
                _dests[i],
                key: Key('more-${_dests[i]}'),
                value: _count(app, i) > 0 ? '${_count(app, i)}' : null,
                last: n == rest.length - 1,
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (picked != null) go(picked);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.needsOnboarding) return const OnboardingScreen();
    final body = AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: KeyedSubtree(key: ValueKey(_tab), child: _page(_tab)),
    );
    if (!AppLayout.of(context).sideMenu) {
      final inMore = !_phoneTabs.contains(_tab);
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: Container(
          key: const Key('phone-nav'),
          decoration: BoxDecoration(
              color: SchoolLook.of(context).menu, border: const Border(top: BorderSide(color: AppColors.line))),
          child: SafeArea(
            top: false,
            child: Material(
              type: MaterialType.transparency,
              child: Row(children: [
                for (final t in _phoneTabs)
                  Expanded(child: _MenuItem(_dests[t], count: _count(app, t), selected: _tab == t, center: true, onTap: () => go(t))),
                Expanded(
                  child: _MenuItem('더보기',
                      key: const Key('phone-more'),
                      count: app.unreadAnswers,
                      selected: inMore,
                      center: true,
                      onTap: () => _showMore(context)),
                ),
              ]),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: Row(children: [
        _SideMenu(tab: _tab, visible: _visible(app), onTap: go),
        Expanded(child: SafeArea(left: false, child: body)),
      ]),
    );
  }
}

/// 왼쪽 글자 메뉴. 위에 글자 로고, 맨 아래 내 이름과 설정.
/// 높이가 모자라면(가로로 든 폰) 줄을 좁히고, 그래도 모자라면 메뉴 전체를 민다.
class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.tab, required this.visible, required this.onTap});
  final int tab;
  final List<int> visible;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    final side = l.wide ? 16.0 : (l.short ? 4.0 : 10.0), text = side + 12;
    final live = app.live != null && app.settings.liveEnabled ? app.live : null;
    return Container(
      decoration: BoxDecoration(
          color: SchoolLook.of(context).menu, border: const Border(right: BorderSide(color: AppColors.line))),
      // 고른 줄의 옅은 면이 메뉴 바탕 위에 그려지게
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
        right: false,
        child: SizedBox(
          width: l.wide ? 196 : (l.short ? 112 : 136),
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: l.short ? EdgeInsets.fromLTRB(text, 8, 8, 6) : EdgeInsets.fromLTRB(text, 32, 8, 24),
                      child: Align(
                          alignment: Alignment.centerLeft, child: LogoWord(height: l.wide ? 44 : (l.short ? 28 : 36))),
                    ),
                    for (final i in visible)
                      if (i != StudentTab.settings) ...[
                        _MenuItem(HomeShellState._dests[i],
                            count: HomeShellState._count(app, i),
                            selected: tab == i,
                            side: side,
                            tall: !l.short,
                            onTap: () => onTap(i)),
                        if (!l.short) const SizedBox(height: 4),
                      ],
                    const Spacer(),
                    if (live != null && !l.short)
                      ValueListenableBuilder<LiveStatus>(
                        valueListenable: live.status,
                        builder: (context, s, _) => Tooltip(
                          message: s == LiveStatus.online ? '선생님과 실시간 공유 중' : '공유 서버에 연결되지 않음',
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(text, 12, text, 0),
                            child: Text(s == LiveStatus.online ? '실시간 공유 중' : '공유 끊김', style: AppText.note),
                          ),
                        ),
                      ),
                    if (!l.short)
                      Padding(
                        padding: EdgeInsets.fromLTRB(text, 12, text, 4),
                        child: Text(app.profile.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
                      ),
                    Tooltip(
                      message: app.profile.name,
                      child: _MenuItem(HomeShellState._dests[StudentTab.settings],
                          selected: tab == StudentTab.settings, side: side, onTap: () => onTap(StudentTab.settings)),
                    ),
                    if (!l.short) const SizedBox(height: 16),
                  ]),
                ),
              ),
            ),
          ),
        ),
      )),
    );
  }
}

/// 메뉴의 한 칸: 이름과 작은 숫자. 고른 것은 굵게, 옅은 면 위에 (폰 아래 줄은 면 없이 굵기와 색).
class _MenuItem extends StatelessWidget {
  const _MenuItem(this.label,
      {super.key,
      this.count = 0,
      required this.selected,
      required this.onTap,
      this.center = false,
      this.tall = false,
      this.side = 0});
  final String label;
  final int count;
  final bool selected, center, tall;
  final double side;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = SchoolLook.of(context);
    return Semantics(
        button: true,
        selected: selected,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            child: Ink(
              height: center ? 54 : (tall ? 46 : 44),
              padding: center ? null : const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                  color: look.selected.withValues(alpha: selected && !center ? 1 : 0),
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
              child: Row(mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.row.copyWith(
                          fontSize: center ? 14.5 : 16,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? look.picked : AppColors.inkMuted)),
                ),
                if (count > 0)
                  Padding(
                      padding: EdgeInsets.only(left: center ? 4 : 8),
                      child: Text('$count', style: AppText.note.copyWith(fontSize: 12.5, color: AppColors.inkSoft))),
              ]),
            ),
          ),
        ),
      );
  }
}
