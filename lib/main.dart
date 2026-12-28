import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app_state.dart';
import 'app/billing_guide.dart';
import 'app/school_look.dart';
import 'app/storage.dart';
import 'app/theme.dart';
import 'core/problem_bank.dart';
import 'screens/app_root.dart';
import 'screens/feedback_screen.dart' show appShotKey;
import 'services/auto_update.dart';
import 'services/content_import.dart';
import 'services/error_log.dart';
import 'services/feedback.dart';
import 'services/learning.dart';
import 'services/handwriting.dart';
import 'services/pencil.dart';
import 'services/updater.dart';
import 'widgets/update_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorLog.instance.install();
  Pencil.attach();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final bank = await ProblemBank.load(rootBundle);
  final storage = await FileStorage.create();
  await ErrorLog.instance.open(storage);
  final state = AppState(storage: storage, baseBank: bank);
  await state.init();
  ErrorLog.instance
    ..profileId = (() => state.profile.id)
    ..secrets = (() => [
          for (final p in state.profiles) ...[p.name, p.account?.name, p.account?.loginId, p.account?.userId, p.account?.token, p.account?.communityKey],
          state.learner.nickname,
        ].nonNulls);
  // download the handwriting model in the background (first launch only)
  Handwriting.instance.prepare();
  runApp(PulinoteApp(state: state));
}

class PulinoteApp extends StatefulWidget {
  const PulinoteApp({super.key, required this.state});
  final AppState state;

  @override
  State<PulinoteApp> createState() => _PulinoteAppState();
}

class _PulinoteAppState extends State<PulinoteApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _nav = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  late final BillingGuide _billing = BillingGuide(widget.state, _nav, _messenger);
  final AutoUpdate _auto = AutoUpdate();
  DateTime? _lastUpdateCheck;
  bool _updateShown = false;
  late SchoolLook _look = SchoolLook.forApp(widget.state);

  /// 학교나 "학교 색 쓰기" 가 바뀌었을 때만 앱 전체 색을 바꾼다.
  void _syncLook() {
    final next = SchoolLook.forApp(widget.state);
    if (next != _look) setState(() => _look = next);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FeedbackService.of(widget.state).start();
    LearningService.of(widget.state).start();
    widget.state.addListener(_syncLook);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdate();
      _checkOpenedFile();
      _billing.checkLink();
    });
  }

  /// 다른 앱(카카오톡, 내 파일…)에서 .pulinote 교재 파일을 이 앱으로 열었을 때.
  Future<void> _checkOpenedFile() async {
    if (!BookFiles.supported) return;
    final bytes = await BookFiles.takeOpened();
    if (bytes == null) return;
    String msg;
    try {
      final books = await widget.state.importBooks(bytes);
      final n = books.fold<int>(0, (n, b) => n + b.problemCount);
      msg = books.length == 1 ? '「${books.first.title}」 교재를 넣었어요 ($n문항)' : '교재 ${books.length}권을 넣었어요 ($n문항)';
    } on FormatException catch (e) {
      msg = e.message;
    } catch (e) {
      msg = '교재 파일을 넣지 못했어요';
    }
    _messenger.currentState?.showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 앱을 열 때(그리고 30분 넘게 지난 뒤 다시 열 때) 새 버전을 찾는다. 조용히 설치할 수 없을 때만 창을 띄운다.
  Future<void> _checkUpdate() async {
    if (!Updater.enabled || !Updater.supported || _updateShown) return;
    final now = DateTime.now();
    final last = _lastUpdateCheck;
    if (last != null && now.difference(last) < const Duration(minutes: 30)) return;
    _lastUpdateCheck = now;
    final u = await _auto.run(auto: widget.state.settings.autoUpdate);
    final ctx = _nav.currentState?.overlay?.context;
    if (u == null || ctx == null || !ctx.mounted || _updateShown) return;
    _updateShown = true;
    await showUpdateDialog(ctx, u);
    _updateShown = false;
  }

  @override
  void dispose() {
    FeedbackService.of(widget.state).stop();
    LearningService.of(widget.state).stop();
    _billing.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.state.removeListener(_syncLook);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      widget.state.saveNow();
      widget.state.notes.pushNow();
      ErrorLog.instance.save();
      _auto.background();
    } else if (s == AppLifecycleState.resumed) {
      _auto.foreground();
      widget.state.onResumed();
      FeedbackService.of(widget.state).resume();
      LearningService.of(widget.state).flush();
      _checkUpdate();
      _checkOpenedFile();
      _billing.checkLink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: MaterialApp(
        title: kAppName,
        navigatorKey: _nav,
        scaffoldMessengerKey: _messenger,
        navigatorObservers: [ErrorLog.instance.screens],
        builder: (_, child) => RepaintBoundary(key: appShotKey, child: child),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(_look),
        themeAnimationDuration: kSchoolLookFade,
        home: const AppRoot(),
      ),
    );
  }
}
