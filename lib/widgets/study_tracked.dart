import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../app/app_state.dart';
import '../app/study_clock.dart';

/// 이 화면이 앞에 있고 [solving] 인 동안 공부시간을 잰다 (lib/app/study_clock.dart).
/// 위에 다른 화면이 완전히 덮이면 멈춘다. 펜이 닿으면 푸는 중으로 보고, 손가락으로 쓴 획과 답 입력은
/// 풀이 화면이 [StudyClock.touch] 로 알린다 — 손가락으로 넘기거나 만지기만 한 것은 세지 않는다.
class StudyTracked extends StatefulWidget {
  const StudyTracked({super.key, this.subjectId, this.workbookId, this.solving = false, required this.child});

  /// 과목. 모르면 [workbookId] 교재의 과목으로 센다.
  final String? subjectId;
  final String? workbookId;
  final bool solving;
  final Widget child;

  @override
  State<StudyTracked> createState() => _StudyTrackedState();
}

class _StudyTrackedState extends State<StudyTracked> with WidgetsBindingObserver {
  late final AppState _app = AppScope.read(context);
  StudyClock get _clock => _app.studyClock;
  Timer? _tick;
  int _ticks = 0;

  static bool _awake(AppLifecycleState? s) =>
      s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      _clock.tick();
      // 앱이 갑자기 꺼져도 잃는 것은 1분 남짓
      if (++_ticks % 3 == 0 && _clock.running) unawaited(_app.saveNow());
    });
  }

  void _onPointer(PointerEvent e) {
    final pen = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (pen && (e is PointerDownEvent || e is PointerMoveEvent)) _clock.touch();
  }

  void _show() => _clock.show(this,
      visible: TickerMode.valuesOf(context).enabled && !_app.isTeacher,
      subjectId: widget.subjectId ?? _app.bank.workbook(widget.workbookId ?? '')?.course ?? '',
      solving: widget.solving);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.awake = _awake(WidgetsBinding.instance.lifecycleState);
    _show();
  }

  @override
  void didUpdateWidget(StudyTracked old) {
    super.didUpdateWidget(old);
    if (old.subjectId != widget.subjectId || old.workbookId != widget.workbookId || old.solving != widget.solving) _show();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _clock.awake = _awake(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _tick?.cancel();
    _clock.hide(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
