import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../services/error_log.dart';
import '../services/feedback.dart';
import '../widgets/billing_parts.dart' show ActionSlot, QuietPage, askQuiet, kFlushButton, kQuietBody, kQuietNote;
import '../widgets/common.dart';
import '../widgets/snapshot.dart';

/// 앱 전체를 감싸는 자리 (main.dart). 신고에 붙일 화면 사진을 여기서 뜬다.
final GlobalKey appShotKey = GlobalKey(debugLabel: 'app-shot');

/// 어디서든 "불편한 점 알리기" 를 연다.
///
/// [where]: 보던 화면 이름 (없으면 지금 화면을 알아서 적는다). [problemId]: 보던 문제.
/// 열기 직전의 화면을 잡아 두지만, 사용자가 사진 붙이기를 켜기 전에는 그림 파일로 만들지도 보내지도 않는다.
Future<void> showFeedback(BuildContext context, {String? where, String? problemId}) async {
  final app = AppScope.read(context);
  final nav = Navigator.of(context);
  if (!app.signedIn) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('로그인하면 보낼 수 있어요')));
    return;
  }
  final screens = ErrorLog.instance.screens;
  final place = where ?? screens.current;
  // 이 메뉴를 연 판이나 창이 닫힌 다음의 화면을 뜬다
  if (screens.settling > Duration.zero) await Future<void>.delayed(screens.settling);
  await WidgetsBinding.instance.endOfFrame;
  if (!nav.mounted) return;
  final view = View.of(nav.context);
  final size = view.physicalSize / view.devicePixelRatio;
  final info = FeedbackInfo(
    build: ErrorLog.instance.build,
    device: FeedbackInfo.thisDevice,
    size: '${size.width.round()}×${size.height.round()}, ${view.devicePixelRatio.toStringAsFixed(1)}배',
    where: place,
    problemId: problemId ?? '',
  );
  final shot = captureImage(appShotKey);
  await nav.push(MaterialPageRoute<void>(builder: (_) => FeedbackScreen(info: info, shot: shot)));
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, required this.info, this.shot});
  final FeedbackInfo info;
  final Future<ui.Image?>? shot;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  final TextEditingController _text = TextEditingController();
  late final AppState _app = AppScope.read(context);
  late final FeedbackService _box = FeedbackService.of(_app);
  late final List<ErrorEntry> _errors = ErrorLog.instance.recent(_app.profile.id);
  FeedbackKind _kind = FeedbackKind.broken;
  ui.Image? _image;
  Uint8List? _png;
  bool _photo = false, _noPhoto = false, _busy = false;
  late bool _withErrors = _errors.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    unawaited(_takeShot());
  }

  Future<void> _takeShot() async {
    final img = await widget.shot;
    if (!mounted) {
      img?.dispose();
      return;
    }
    setState(() {
      _image = img;
      _noPhoto = img == null;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    if (_photo && _image != null) _png ??= await encodePng(_image!);
    final r = await _box.submit(
        kind: _kind, text: text, info: widget.info, errors: _withErrors ? _errors : const [], photo: _photo ? _png : null);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.state == SendState.refused) {
      _say(r.message);
      return;
    }
    _say(switch (r.state) {
      SendState.waiting => '아직 보내지 못했어요. 인터넷이 이어지면 저절로 보내요',
      _ when r.photoDropped => '보냈어요. 사진은 서버에 자리가 없어 빠졌어요',
      _ => '보냈어요. 답장은 설정의 ‘내가 보낸 신고’에 와요',
    });
    _sent = true;
    Navigator.of(context).pop();
  }

  bool _sent = false;
  void _say(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));

  Future<void> _leave() async {
    if (await askQuiet(context, title: '쓰던 글을 버릴까요?', body: '나가면 지금 쓴 글이 지워져요.', ok: '버리기') && mounted) {
      _sent = true;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _text.text.trim().characters.length;
    final over = _text.text.trim().runes.length > FeedbackService.maxText;
    return PopScope(
      canPop: _sent || (n == 0 && !_busy),
      onPopInvokedWithResult: (did, _) {
        if (!did && !_busy) _leave();
      },
      child: QuietPage(
        title: '불편한 점 알리기',
        wideAside: true,
        aside: [
          const SizedBox(height: 20),
          ActionSlot(FilledButton(
            key: const Key('fb-send'),
            onPressed: n == 0 || over || _busy ? null : _send,
            child: Text(_busy ? '보내는 중' : '보내기'),
          )),
          const SizedBox(height: 28),
          _What(info: widget.info, photo: _photo, errors: _withErrors ? _errors : const []),
        ],
        children: [
          _Kinds(selected: _kind, onChanged: (k) => setState(() => _kind = k)),
          const SizedBox(height: 14),
          TextField(
            key: const Key('fb-text'),
            controller: _text,
            minLines: 5,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(
              hintText: _kind == FeedbackKind.book ? '어느 교재의 어디가 어떻게 틀렸는지 적어 주세요' : '무엇을 하다가 어떻게 됐는지 적어 주세요',
              errorText: over ? '${FeedbackService.maxText}자까지 쓸 수 있어요 (지금 ${_text.text.trim().runes.length}자)' : null,
            ),
          ),
          const SizedBox(height: 10),
          MergeSemantics(
            child: LedgerRow(
              '지금 화면 사진 붙이기',
              note: _noPhoto ? '이 화면은 사진으로 뜰 수 없어요' : '화면에 보이는 필기, 답, 이름도 사진에 그대로 나와요',
              trailing: Switch(key: const Key('fb-photo'), value: _photo, onChanged: _image == null ? null : (v) => setState(() => _photo = v)),
              onTap: _image == null ? null : () => setState(() => _photo = !_photo),
              last: _photo || _errors.isEmpty,
            ),
          ),
          if (_photo && _image != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(border: Border.all(color: AppColors.lineStrong)),
                    child: RawImage(key: const Key('fb-preview'), image: _image, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
          if (_errors.isNotEmpty)
            MergeSemantics(
              child: LedgerRow(
                '오류 기록도 함께 보내기',
                note: '앱이 최근에 멈칫한 자리예요. 고칠 곳을 찾는 데 써요',
                trailing: Switch(key: const Key('fb-errors'), value: _withErrors, onChanged: (v) => setState(() => _withErrors = v)),
                onTap: () => setState(() => _withErrors = !_withErrors),
                last: true,
              ),
            ),
        ],
      ),
    );
  }
}

/// 종류 넷. 좁으면 다음 줄로 넘긴다.
class _Kinds extends StatelessWidget {
  const _Kinds({required this.selected, required this.onChanged});
  final FeedbackKind selected;
  final ValueChanged<FeedbackKind> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 4, runSpacing: 2, children: [
        for (final k in FeedbackKind.values)
          Semantics(
            selected: k == selected,
            button: true,
            child: InkWell(
              key: Key('fb-kind-${k.name}'),
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              onTap: () => onChanged(k),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                    color: k == selected ? AppColors.paperDeep : null, borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
                child: Text(k.label,
                    style: AppText.row.copyWith(
                        fontSize: 15.5,
                        fontWeight: k == selected ? FontWeight.w600 : FontWeight.w400,
                        color: k == selected ? AppColors.ink : AppColors.inkMuted)),
              ),
            ),
          ),
      ]);
}

/// 함께 보내는 것을 빠짐없이.
class _What extends StatelessWidget {
  const _What({required this.info, required this.photo, required this.errors});
  final FeedbackInfo info;
  final bool photo;
  final List<ErrorEntry> errors;

  @override
  Widget build(BuildContext context) => Column(key: const Key('fb-what'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('글과 함께 보내는 것', style: AppText.section),
        const SizedBox(height: 8),
        for (final (name, value) in [...info.lines, if (photo) ('사진', '위에 보이는 한 장')]) _line(name, Text(value, style: kQuietBody)),
        if (errors.isNotEmpty)
          _line(
              '오류 기록',
              Align(
                alignment: Alignment.centerLeft,
                child: InkWell(
                  key: const Key('fb-errors-show'),
                  onTap: () => _show(context),
                  child: Text('${errors.length}개 · 내용 보기', style: kQuietBody.copyWith(color: AppColors.accent)),
                ),
              )),
        const SizedBox(height: 10),
        const Text('필기, 답, 이름, 전화번호는 붙이지 않아요. 답장을 드려야 해서 어느 계정이 언제 보냈는지는 서버에 남아요.', style: kQuietNote),
      ]);

  Widget _line(String name, Widget value) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 30),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 84, child: Padding(padding: const EdgeInsets.only(top: 1), child: Text(name, style: kQuietNote))),
          Expanded(child: value),
        ]),
      );

  void _show(BuildContext context) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('오류 기록'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final e in errors) ...[
                  Text([fmtDate(e.at), if (e.where.isNotEmpty) e.where, versionLabel(e.build), '${e.n}번'].join(' · '), style: kQuietNote),
                  Text(e.message, style: kQuietBody),
                  if (e.stack.isNotEmpty) Text(e.stack, style: kQuietNote.copyWith(fontSize: 12)),
                  const SizedBox(height: 16),
                ],
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('닫기'))],
        ),
      );
}

/// 설정에 넣는 구획 (학생·선생님 설정이 함께 쓴다).
class FeedbackSection extends StatefulWidget {
  const FeedbackSection({super.key});

  @override
  State<FeedbackSection> createState() => _FeedbackSectionState();
}

class _FeedbackSectionState extends State<FeedbackSection> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(FeedbackService.of(AppScope.of(context)).load());
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final box = FeedbackService.of(app);
    if (!app.signedIn) {
      return const Section('불편한 점', children: [LedgerRow('불편한 점 알리기', note: '로그인하면 보낼 수 있어요', quiet: true)]);
    }
    return ListenableBuilder(
      listenable: box,
      builder: (context, _) => Section('불편한 점', children: [
        LedgerRow('불편한 점 알리기',
            key: const Key('open-feedback'), note: '안 되는 것, 불편한 것, 바라는 것을 바로 보내요', value: '쓰기', onTap: () => showFeedback(context, where: '설정')),
        LedgerRow('내가 보낸 신고',
            key: const Key('open-my-feedback'), value: box.hasNewReply ? '새 답장' : '보기', onTap: () => MyFeedbackScreen.open(context)),
        MergeSemantics(
          child: LedgerRow(
            '오류 기록 자동으로 보내기',
            note: '켜면 앱에 오류가 났을 때 오류 종류, 난 자리와 횟수, 화면 이름, 앱 버전, 기기 정보가 내 계정으로 가요. 필기, 답, 쓴 글, 화면 사진은 가지 않아요',
            trailing: Switch(key: const Key('auto-errors'), value: box.autoErrors, onChanged: box.setAutoErrors),
            onTap: () => box.setAutoErrors(!box.autoErrors),
          ),
        ),
      ]),
    );
  }
}

String _day(int ms) => fmtDate(ms, withTime: false);
Color _statusColor(FeedbackReport r) => switch (r.status) {
      'done' => AppColors.correct,
      'waiting' when r.refused.isNotEmpty => AppColors.wrong,
      'fixing' => AppColors.accent,
      _ => AppColors.inkMuted,
    };

/// 내가 보낸 신고: 상태와 답장.
class MyFeedbackScreen extends StatefulWidget {
  const MyFeedbackScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyFeedbackScreen()));

  @override
  State<MyFeedbackScreen> createState() => _MyFeedbackScreenState();
}

class _MyFeedbackScreenState extends State<MyFeedbackScreen> {
  late final FeedbackService _box = FeedbackService.of(AppScope.read(context));
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _box.load();
    await _box.flush();
    final e = await _box.refresh();
    if (!mounted) return;
    setState(() {
      _error = e;
      _loading = false;
    });
    await _box.markSeen();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _box,
        builder: (context, _) {
          final list = _box.reports;
          return QuietPage(title: '내가 보낸 신고', children: [
            if (_error != null) ...[
              Text('$_error. 전에 받아 둔 것을 보여 드려요', style: kQuietNote),
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(style: kFlushButton, onPressed: _loading ? null : _load, child: const Text('다시 불러오기'))),
            ],
            if (list.isEmpty && _loading)
              const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator()))
            else if (list.isEmpty)
              EmptyState(
                  title: '아직 보낸 신고가 없어요',
                  action: OutlinedButton(onPressed: () => showFeedback(context), child: const Text('불편한 점 알리기')))
            else
              for (final r in list)
                LedgerRow(
                  r.text.replaceAll(RegExp(r'\s+'), ' ').characters.take(60).toString(),
                  key: Key('fb-${r.id}'),
                  note: [r.kind.label, _day(r.at), if (r.replies.isNotEmpty) '답장 ${r.replies.length}개'].join(' · '),
                  trailing: Pill(r.statusLabel, color: _statusColor(r)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeedbackDetailScreen(id: r.id))),
                ),
          ]);
        },
      );
}

class FeedbackDetailScreen extends StatelessWidget {
  const FeedbackDetailScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final box = FeedbackService.of(AppScope.read(context));
    return ListenableBuilder(
      listenable: box,
      builder: (context, _) {
        final r = box.reports.where((x) => x.id == id).firstOrNull;
        if (r == null) return const QuietPage(title: '보낸 신고', children: [EmptyState(title: '지워진 신고예요')]);
        return QuietPage(title: '보낸 신고', children: [
          Row(children: [
            Expanded(child: Text([r.kind.label, fmtDate(r.at), if (r.photo) '사진 있음'].join(' · '), style: kQuietNote)),
            Pill(r.statusLabel, color: _statusColor(r)),
          ]),
          const SizedBox(height: 14),
          Text(r.text, style: AppText.row.copyWith(fontWeight: FontWeight.w400)),
          const SizedBox(height: 32),
          if (r.waiting) ...[
            Text(r.refused.isEmpty ? '아직 보내지 못했어요. 인터넷이 이어지면 저절로 보내요.' : r.refused, style: kQuietBody),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('fb-discard'),
                style: kFlushButton,
                onPressed: () {
                  Navigator.of(context).pop();
                  box.discard(id);
                },
                child: const Text('보내지 않고 지우기'),
              ),
            ),
          ] else if (r.replies.isEmpty)
            const Text('아직 답장이 없어요.', style: kQuietNote)
          else
            Section('답장', children: [
              for (final x in r.replies)
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(x.text, style: kQuietBody.copyWith(color: AppColors.ink)),
                    const SizedBox(height: 4),
                    Text(fmtDate(x.at), style: kQuietNote),
                  ]),
                ),
            ]),
        ]);
      },
    );
  }
}
