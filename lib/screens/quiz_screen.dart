import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../services/auto_update.dart';
import '../widgets/answer_panel.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/study_tracked.dart';
import 'feedback_screen.dart';
import 'result_screen.dart';
import 'solve_screen.dart';

/// 폰으로 읽고 눌러 푸는 화면 — 인적성을 걸어 다니거나 버스에서 한 손으로 푼다. 필기 종이는 없다.
///
/// * 세로: 지문 · 표 · 선지가 한 흐름으로 이어지고, 맨 아래 엄지 자리에 번호와 큰 버튼 하나가 늘 있다.
/// * 가로(펼친 폴드 포함): 왼쪽 문제, 오른쪽 선지와 버튼.
/// * 옆으로 밀면 앞뒤 문제.
/// * 시험은 화면을 보고 있는 동안만 시간이 가고, 끊겨도 풀던 데서 이어진다.
class QuizScreen extends StatefulWidget {
  const QuizScreen({
    super.key,
    required this.title,
    required this.problems,
    this.mode = 'practice',
    this.timeLimitMs,
    this.backLabel,
    this.solutionAfterGrade = false,
  });

  final String title;
  final List<Problem> problems;
  final String mode;
  final int? timeLimitMs;
  final String? backLabel;
  final bool solutionAfterGrade;

  /// 이 문제들을 이 화면으로 풀까: 폰이고, 모두 글로 된 인적성 객관식일 때.
  static bool fits(BuildContext context, List<Problem> problems) {
    if (problems.isEmpty || MediaQuery.sizeOf(context).shortestSide >= 600) return false;
    final bank = AppScope.read(context).bank;
    return problems.every((p) => p.isChoice && p.pdf == null && p.choices.isNotEmpty && bank.subject(p.subjectId)?.group == 'apt');
  }

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> with WidgetsBindingObserver {
  late final AppState _app = AppScope.read(context);
  late final List<Problem> _ps = List.of(widget.problems);
  final PageController _pages = PageController();
  final Map<int, int> _answers = {};
  final Map<int, GradedAnswer> _graded = {};
  final Set<int> _again = {};
  final Map<int, int> _elapsed = {};
  final Map<int, GlobalKey> _verdict = {};
  final ValueNotifier<int> _clock = ValueNotifier(0);
  int _index = 0;
  DateTime? _since = DateTime.now();
  Timer? _tick, _after;
  bool _finishing = false;

  bool get _exam => widget.mode == 'exam';
  bool _done(int i) => !_exam && _graded.containsKey(i);
  bool get _last => _index == _ps.length - 1;

  // ------------------------------------------------------------ 켜고 끄기
  @override
  void initState() {
    super.initState();
    if (_exam) AutoUpdate.exams++;
    WidgetsBinding.instance.addObserver(this);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    if (_exam) unawaited(_resume());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _app.studyClock.touch();
    });
  }

  @override
  void dispose() {
    if (_exam) AutoUpdate.exams--;
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _after?.cancel();
    _bank();
    _save();
    _pages.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _since ??= DateTime.now();
    } else if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _bank();
      _since = null;
      _save();
    }
  }

  // ------------------------------------------------------------ 시간
  int _spent(int i) =>
      (_elapsed[i] ?? 0) +
      (i == _index && !_done(i) && _since != null ? DateTime.now().difference(_since!).inMilliseconds : 0);

  /// 지금까지 잰 시간을 이 문제에 적는다.
  void _bank() {
    _elapsed[_index] = _spent(_index);
    if (_since != null) _since = DateTime.now();
  }

  int get _total => [for (var i = 0; i < _ps.length; i++) _spent(i)].fold(0, (a, b) => a + b);

  void _onTick() {
    if (!mounted) return;
    _clock.value++;
    final limit = widget.timeLimitMs;
    if (_exam && limit != null && _total >= limit && !_finishing) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('시간이 끝났어요. 채점할게요.')));
      _finish();
    }
  }

  // ------------------------------------------------------------ 풀던 시험 이어 풀기
  String get _file => 'quiz_exam.json';
  String get _sig => '${_ps.length}|${widget.timeLimitMs}|${_ps.first.id}|${_ps.last.id}';
  Future<void> _writing = Future.value();

  /// 풀던 시험들: 어느 시험인지 → 답 · 걸린 시간 · 보던 문제. 최근 것 열 개까지.
  Future<Map<String, dynamic>> _saved() async {
    try {
      final j = jsonDecode(await _app.readProfileFile(_file) ?? '{}');
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  void _store(Map<String, dynamic>? now) {
    _writing = _writing.then((_) async {
      final all = await _saved()..remove(_sig);
      if (now != null) all[_sig] = now;
      while (all.length > 10) {
        all.remove(all.keys.first);
      }
      await _app.writeProfileFile(_file, jsonEncode(all));
    }).catchError((Object _) {});
  }

  void _save() {
    if (!_exam || _finishing || _answers.isEmpty) return;
    _store({
      'at': _index,
      'answers': {for (final e in _answers.entries) '${e.key}': e.value},
      'elapsed': {for (final e in _elapsed.entries) '${e.key}': e.value},
    });
  }

  Future<void> _resume() async {
    final was = (await _saved())[_sig];
    if (!mounted || was is! Map || _answers.isNotEmpty) return;
    Map<int, int> read(Object? m) => {
          if (m is Map)
            for (final e in m.entries)
              if (int.tryParse('${e.key}') case final i? when i >= 0 && i < _ps.length && e.value is num)
                i: (e.value as num).toInt(),
        };
    final answers = read(was['answers']);
    if (answers.isEmpty) return;
    setState(() {
      _answers.addAll(answers);
      _elapsed.addAll(read(was['elapsed']));
    });
    final at = was['at'];
    if (at is int && at > 0 && at < _ps.length) _go(at, jump: true);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('풀던 데서 이어서 풀어요'),
      action: SnackBarAction(
          label: '처음부터',
          onPressed: () {
            if (!mounted) return;
            setState(() {
              _answers.clear();
              _elapsed.clear();
              _since = DateTime.now();
            });
            _store(null);
            _go(0, jump: true);
          }),
    ));
  }

  // ------------------------------------------------------------ 넘기기
  void _go(int i, {bool jump = false}) {
    _after?.cancel();
    if (i < 0 || i >= _ps.length || i == _index || !_pages.hasClients) return;
    jump || (i - _index).abs() > 1
        ? _pages.jumpToPage(i)
        : _pages.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  void _onPage(int i) {
    _after?.cancel();
    _bank();
    setState(() => _index = i);
    if (!_done(i)) _app.studyClock.touch();
    _save();
  }

  // ------------------------------------------------------------ 답과 채점
  void _pick(int i, int n) {
    if (_done(i)) return;
    HapticFeedback.selectionClick();
    _app.studyClock.touch();
    setState(() => _answers[i] == n ? _answers.remove(i) : _answers[i] = n);
    _bank();
    _save();
    if (!_exam && _app.settings.gradeOnPick && _answers[i] != null) _grade(i);
  }

  Future<void> _grade(int i) async {
    final n = _answers[i];
    if (n == null || _exam || _done(i)) return;
    _bank();
    final p = _ps[i], time = _elapsed[i] ?? 0;
    final g = gradeAnswer(p, '$n');
    HapticFeedback.mediumImpact();
    setState(() => _graded[i] = g);
    if (g.correct && _app.settings.autoAdvance && !widget.solutionAfterGrade) {
      _after = Timer(const Duration(milliseconds: 1200), () {
        if (mounted && _index == i) _go(i + 1);
      });
    } else {
      // 해설이 바로 아래에 이어진다: 채점 줄이 보이도록 올려 준다
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _verdict[i]?.currentContext;
        if (at != null && at.mounted) {
          Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 360), curve: Curves.easeOutCubic, alignment: .3);
        }
      });
    }
    if (!_again.contains(i)) {
      await _app.record(p,
          answer: '$n', expected: g.expectedDisplay, correct: g.correct, timeMs: time, mode: widget.mode);
    }
  }

  void _retry(int i) {
    _after?.cancel();
    setState(() {
      _graded.remove(i);
      _answers.remove(i);
      _again.add(i);
      _since = DateTime.now();
    });
  }

  Future<void> _confirmFinish() async {
    final missing = _ps.length - _answers.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('시험을 마칠까요?'),
        content: Text(missing > 0 ? '아직 답하지 않은 문제가 $missing개 있어요. 마치면 바로 채점돼요.' : '모든 문제에 답했어요. 채점할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('계속 풀기')),
          FilledButton(
              key: const Key('exam-finish-ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('채점하기')),
        ],
      ),
    );
    if (ok == true && mounted) await _finish();
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _bank();
    _finishing = true;
    if (_exam) {
      _store(null);
      for (final e in _answers.entries) {
        final p = _ps[e.key], g = gradeAnswer(p, '${e.value}');
        _graded[e.key] = g;
        await _app.record(p,
            answer: '${e.value}',
            expected: g.expectedDisplay,
            correct: g.correct,
            timeMs: _elapsed[e.key] ?? 0,
            mode: 'exam');
      }
      if (!mounted) return;
    }
    final items = [
      for (final (i, p) in _ps.indexed) SessionItem(problem: p, graded: _graded[i], timeMs: _elapsed[i] ?? 0),
    ];
    final nav = Navigator.of(context), route = ModalRoute.of(context);
    if (route != null) nav.popUntil((r) => r == route);
    nav.pushReplacement(MaterialPageRoute<void>(
        builder: (_) => ResultScreen(title: widget.title, items: items, mode: widget.mode)));
  }

  // ------------------------------------------------------------ 화면
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final size = MediaQuery.sizeOf(context);
    final side = size.width > size.height || size.width >= 600; // 왼쪽 문제 · 오른쪽 선지
    final short = AppLayout(size).short;
    final fs = 17.0 * app.settings.quizScale;
    final pages = PageView.builder(
      key: const Key('quiz-pages'),
      controller: _pages,
      onPageChanged: _onPage,
      itemCount: _ps.length,
      itemBuilder: (_, i) => side ? _sideBySide(i, fs) : _oneColumn(i, fs),
    );
    return StudyTracked(
      subjectId: _ps[_index].subjectId,
      solving: !_done(_index),
      child: Listener(
        // 필기가 없는 화면이라 읽으며 밀어 올리는 손가락이 푸는 중이라는 표시다
        onPointerDown: (_) {
          if (!_done(_index)) _app.studyClock.touch();
        },
        child: Scaffold(
          backgroundColor: AppColors.surface,
          body: SafeArea(
            child: Column(children: [
              _head(short),
              Expanded(
                child: side
                    ? Stack(children: [
                        Positioned.fill(child: pages),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          width: _rightOf(size.width - MediaQuery.paddingOf(context).horizontal),
                          child: ColoredBox(
                            color: AppColors.surface,
                            child: Padding(padding: EdgeInsets.fromLTRB(14, 6, 16, short ? 6 : 10), child: _mainRow(short ? 44 : 52)),
                          ),
                        ),
                      ])
                    : pages,
              ),
              if (!side)
                DecoratedBox(
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      _numbers(_index),
                      const SizedBox(height: 8),
                      _mainRow(52),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  static double _rightOf(double width) => width * .45;

  /// 맨 위: 나가기 · 몇 번째 · 시간 · 더보기, 그 아래 가는 진행선.
  Widget _head(bool short) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: short ? 40 : 48,
        child: Row(children: [
          const SizedBox(width: 4),
          IconButton(
            key: const Key('leave'),
            tooltip: widget.backLabel ?? '나가기',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 22),
          ),
          Expanded(
            child: InkWell(
              key: const Key('jump'),
              onTap: _jump,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('${_index + 1} / ${_ps.length}', style: AppText.row.copyWith(fontWeight: FontWeight.w600)),
                  if (_ps[_index].unit.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Flexible(child: Text(_ps[_index].unit, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note)),
                  ],
                ]),
              ),
            ),
          ),
          if (_exam || _app.settings.showTimer)
            ValueListenableBuilder<int>(valueListenable: _clock, builder: (_, __, ___) => _time()),
          IconButton(
            key: const Key('quiz-more'),
            tooltip: '더보기',
            onPressed: _more,
            icon: const Icon(Icons.more_horiz_rounded, size: 24),
          ),
          const SizedBox(width: 4),
        ]),
      ),
      SizedBox(
        height: 2,
        width: double.infinity,
        child: ColoredBox(
          color: AppColors.line,
          child: AnimatedFractionallySizedBox(
            duration: const Duration(milliseconds: 220),
            alignment: Alignment.centerLeft,
            widthFactor: (_index + 1) / _ps.length,
            child: const ColoredBox(color: AppColors.accent),
          ),
        ),
      ),
    ]);
  }

  Widget _time() {
    final limit = widget.timeLimitMs;
    final left = _exam && limit != null ? math.max(0, limit - _total) : null;
    return Text(fmtClock(left ?? _spent(_index)),
        key: const Key('quiz-time'),
        style: AppText.row.copyWith(color: left != null && left < 60000 ? AppColors.wrong : AppColors.inkSoft));
  }

  Widget _oneColumn(int i, double fs) => SingleChildScrollView(
        key: PageStorageKey('quiz-$i'),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ..._question(i, fs),
          SizedBox(height: fs * .7),
          ..._choices(i, fs),
          ..._verdictOf(i, fs),
        ]),
      );

  Widget _sideBySide(int i, double fs) => LayoutBuilder(builder: (context, box) {
        final right = _rightOf(box.maxWidth);
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: box.maxWidth - right,
            child: SingleChildScrollView(
              key: PageStorageKey('quiz-$i-left'),
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _question(i, fs)),
            ),
          ),
          SizedBox(
            width: right,
            child: SingleChildScrollView(
              key: PageStorageKey('quiz-$i-right'),
              padding: const EdgeInsets.fromLTRB(14, 8, 16, 84),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ..._choices(i, fs),
                ..._verdictOf(i, fs),
              ]),
            ),
          ),
        ]);
      });

  static String _plain(String s) => s.replaceAll(RegExp(r'\[\[/?box\]\]\n?'), '').trim();

  /// 묻는 말은 진하게, 지문과 표는 그 아래에 상자 없이 화면 너비를 다 쓴다.
  List<Widget> _question(int i, double fs) {
    final p = _ps[i];
    final passage = _app.bank.passageOf(p);
    final stem = _plain(p.stem);
    final cut = stem.indexOf('\n\n');
    final ask = cut < 0 ? stem : stem.substring(0, cut);
    final rest = [
      if (passage != null) _plain(passage.body),
      if (cut >= 0) stem.substring(cut).trim(),
    ].where((t) => t.isNotEmpty);
    final body = TextStyle(fontSize: fs, height: 1.72, letterSpacing: -.2, color: AppColors.ink);
    return [
      MathText(ask, style: body.copyWith(fontSize: fs * 1.04, height: 1.55, fontWeight: FontWeight.w600)),
      for (final t in rest) ...[SizedBox(height: fs * .8), MathText(t, style: body, fitTables: true)],
      if (p.boxItems.isNotEmpty) ...[
        SizedBox(height: fs * .8),
        Text('보기', style: AppText.note.copyWith(fontWeight: FontWeight.w600)),
        for (final b in p.boxItems)
          Padding(padding: EdgeInsets.only(top: fs * .35), child: MathText(b, style: body.copyWith(height: 1.6))),
      ],
    ];
  }

  Color _choiceColor(int i, int n) {
    final g = _exam ? null : _graded[i];
    if (g == null) return _answers[i] == n ? AppColors.accent : AppColors.ink;
    if ('$n' == _ps[i].answer) return AppColors.correct;
    return _answers[i] == n ? AppColors.wrong : AppColors.inkMuted;
  }

  bool _marked(int i, int n) => _answers[i] == n || (_done(i) && '$n' == _ps[i].answer);

  Widget _bullet(int i, int n, double size) {
    final on = _marked(i, n), c = _choiceColor(i, n);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? c : AppColors.surface,
        border: Border.all(color: on ? c : AppColors.lineStrong, width: 1.2),
      ),
      child: Text('$n',
          style: TextStyle(
              fontSize: size * .46,
              height: 1.1,
              fontWeight: FontWeight.w600,
              fontFeatures: AppColors.tabular,
              color: on ? Colors.white : (_done(i) ? AppColors.inkMuted : AppColors.ink))),
    );
  }

  List<Widget> _choices(int i, double fs) => [
        for (final (k, text) in _ps[i].choices.indexed)
          Semantics(
            button: true,
            selected: _answers[i] == k + 1,
            child: InkWell(
              key: Key('choice-${k + 1}'),
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              onTap: _done(i) ? null : () => _pick(i, k + 1),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _bullet(i, k + 1, 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: MathText(text,
                          style: TextStyle(
                              fontSize: fs * .97,
                              height: 1.5,
                              letterSpacing: -.2,
                              fontWeight: _marked(i, k + 1) ? FontWeight.w600 : FontWeight.w400,
                              color: _done(i) || _marked(i, k + 1) ? _choiceColor(i, k + 1) : AppColors.ink)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
      ];

  /// 채점한 뒤: 맞음·틀림 한 줄과 해설이 바로 이어진다.
  List<Widget> _verdictOf(int i, double fs) {
    final g = _exam ? null : _graded[i];
    if (g == null) return const [];
    final p = _ps[i];
    return [
      const SizedBox(height: 14),
      const Divider(),
      Padding(
        key: _verdict[i] ??= GlobalKey(),
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Row(children: [
          Expanded(
            child: Text(g.correct ? '정답이에요' : '정답은 ${p.answer}번이에요',
                key: const Key('quiz-verdict'),
                style: AppText.section.copyWith(color: g.correct ? AppColors.correct : AppColors.wrong)),
          ),
          Text(fmtDuration(_elapsed[i] ?? 0), style: AppText.note),
          if (!g.correct)
            TextButton(key: const Key('quiz-retry'), onPressed: () => _retry(i), child: const Text('다시 풀기')),
        ]),
      ),
      if (p.solution.trim().isNotEmpty)
        MathText(_plain(p.solution),
            key: const Key('quiz-solution'),
            fitTables: true,
            style: TextStyle(fontSize: fs * .97, height: 1.72, letterSpacing: -.2, color: AppColors.ink)),
    ];
  }

  // ------------------------------------------------------------ 엄지 자리
  /// 1 2 3 4 5 — 선지까지 올라가지 않고 고른다.
  Widget _numbers(int i) => Row(children: [
        for (var n = 1; n <= _ps[i].choices.length; n++)
          Expanded(
            child: Semantics(
              button: true,
              label: '$n번',
              child: GestureDetector(
                key: Key('pick-$n'),
                behavior: HitTestBehavior.opaque,
                onTap: _done(i) ? null : () => _pick(i, n),
                child: SizedBox(height: 52, child: Center(child: _bullet(i, n, 44))),
              ),
            ),
          ),
      ]);

  Widget _mainRow(double height) {
    final i = _index, done = _done(i), has = _answers[i] != null;
    final (String label, VoidCallback act, Key key) = _exam
        ? (_last ? ('시험 마치기', _confirmFinish, const Key('exam-finish')) : ('다음', () => _go(i + 1), const Key('next')))
        : (has && !done
            ? ('채점', () => _grade(i), const Key('submit'))
            : (_last ? ('결과 보기', _finish, const Key('next')) : ('다음', () => _go(i + 1), const Key('next'))));
    final strong = has || (_exam && _last);
    final child = Text(label);
    return Row(children: [
      SizedBox(
        width: 48,
        height: height,
        child: IconButton(
          key: const Key('prev'),
          tooltip: '이전',
          onPressed: i == 0 ? null : () => _go(i - 1),
          icon: const Icon(Icons.chevron_left_rounded, size: 28),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: strong
            ? FilledButton(
                key: key, onPressed: act, style: FilledButton.styleFrom(minimumSize: Size(64, height), padding: EdgeInsets.zero), child: child)
            : OutlinedButton(
                key: key, onPressed: act, style: OutlinedButton.styleFrom(minimumSize: Size(64, height), padding: EdgeInsets.zero), child: child),
      ),
    ]);
  }

  // ------------------------------------------------------------ 번호판 · 더보기
  Future<void> _jump() async {
    final to = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(context).height * .8),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(children: [
              for (var i = 0; i < _ps.length; i++)
                InkWell(
                  key: Key('jump-${i + 1}'),
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(ctx, i),
                  child: Container(
                    width: 56,
                    height: 52,
                    alignment: Alignment.center,
                    decoration:
                        i == _index ? const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle) : null,
                    child: Text('${i + 1}',
                        style: AppText.row.copyWith(
                            fontWeight: _answers.containsKey(i) || i == _index ? FontWeight.w600 : FontWeight.w400,
                            color: switch (_exam ? null : _graded[i]?.correct ?? _app.lastResult(_app.baseIdOf(_ps[i]))) {
                              true => AppColors.correct,
                              false => AppColors.wrong,
                              null => _answers.containsKey(i) ? AppColors.accent : AppColors.inkMuted,
                            })),
                  ),
                ),
            ]),
            if (_exam) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    key: const Key('exam-finish-early'),
                    onPressed: () => Navigator.pop(ctx, -1),
                    child: Text('시험 마치기 · ${_answers.length} / ${_ps.length} 답함')),
              ),
            ],
          ]),
        ),
      ),
    );
    if (to == null || !mounted) return;
    to < 0 ? await _confirmFinish() : _go(to, jump: true);
  }

  Future<void> _more() async {
    final id = _app.baseIdOf(_ps[_index]);
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: StatefulBuilder(builder: (ctx, redraw) {
            void size(double by) {
              _app.updateSettings((s) => s.quizScale = (s.quizScale + by).clamp(.85, 1.45));
              redraw(() {});
            }

            return Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                const Expanded(child: Text('글자 크기', style: AppText.row)),
                IconButton(key: const Key('font-down'), tooltip: '작게', onPressed: () => size(-.1), icon: const Icon(Icons.remove_rounded)),
                SizedBox(
                    width: 52,
                    child: Text('${(_app.settings.quizScale * 100).round()}%', textAlign: TextAlign.center, style: AppText.row)),
                IconButton(key: const Key('font-up'), tooltip: '크게', onPressed: () => size(.1), icon: const Icon(Icons.add_rounded)),
              ]),
              const Divider(),
              LedgerRow(_app.stateOf(id).bookmarked ? '북마크 해제' : '북마크',
                  key: const Key('bookmark'), onTap: () => Navigator.pop(ctx, 'mark')),
              if (!_exam) LedgerRow('필기하며 풀기', key: const Key('quiz-pen'), onTap: () => Navigator.pop(ctx, 'pen')),
              LedgerRow('불편한 점 알리기', key: const Key('feedback'), last: true, onTap: () => Navigator.pop(ctx, 'feedback')),
            ]);
          }),
        ),
      ),
    );
    if (act == null || !mounted) return;
    switch (act) {
      case 'mark':
        _app.toggleBookmark(id);
      case 'pen':
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
            builder: (_) => SolveScreen(
                title: widget.title,
                problems: [..._ps.sublist(_index), ..._ps.sublist(0, _index)],
                mode: widget.mode,
                backLabel: widget.backLabel,
                solutionAfterGrade: widget.solutionAfterGrade)));
      case 'feedback':
        await showFeedback(context, where: '문제 풀기', problemId: _ps[_index].id);
    }
  }
}
