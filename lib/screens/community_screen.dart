import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../services/community_api.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import 'dashboard_screen.dart' show fmtStudy;
import 'solve_screen.dart';

String relTime(int ms) {
  final d = DateTime.now().millisecondsSinceEpoch - ms;
  if (d < 60000) return '방금';
  if (d < 3600000) return '${d ~/ 60000}분 전';
  if (d < 86400000) return '${d ~/ 3600000}시간 전';
  if (d < 7 * 86400000) return '${d ~/ 86400000}일 전';
  return fmtDate(ms, withTime: false);
}

/// 목록에 한 줄로 보여 줄 문제·글 첫머리: 수식 기호를 풀고 [max] 글자에서 자른다.
String plainLine(String s, int max) {
  final t = MathText.plain(s).replaceAll(r'\', '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > max ? '${t.substring(0, max)}…' : t;
}

/// 커뮤니티: 게시판 + 공부시간 순위.
class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key});

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  String? _board;

  /// 좁은 화면: 게시판 대신 순위 표를 본다 (넓으면 옆에 늘 있다).
  bool _rank = false;
  String _sort = 'new';
  String _q = '';
  List<Post> _posts = [];
  bool _loading = false;
  bool _more = true;
  String? _error;

  /// 가입 때 고른 학년·과정에 맞는 게시판 (공통 + 과정별). 전체 보기는 모든 글.
  List<Board> get _boards => Board.forGrades(AppScope.read(context).learner.grades);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool append = false}) async {
    final api = AppScope.read(context).community;
    if (api == null) {
      setState(() => _error = null);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await api.posts(
        board: _board,
        q: _q,
        sort: _sort,
        before: append && _posts.isNotEmpty && _sort == 'new' ? _posts.last.createdAt : null,
      );
      if (!mounted) return;
      setState(() {
        _posts = append ? [..._posts, ...list] : list;
        _more = list.length >= 30 && _sort == 'new';
      });
    } on CommunityError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _write() async {
    final created = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => WritePostScreen(board: _board ?? 'free')));
    if (created == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final api = app.community;
    final layout = AppLayout.of(context);
    return LayoutBuilder(builder: (context, box) {
      final ranking = api != null && !app.isTeacher;
      final side = ranking && box.maxWidth >= 1050;
      final showRank = ranking && !side && _rank;
      final feed = RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.fromLTRB(layout.gutter, layout.top, layout.gutter, 40), children: [
          Row(children: [
            const Expanded(child: PageTitle('커뮤니티')),
            if (api != null) FilledButton(key: const Key('post-write'), onPressed: _write, child: const Text('글쓰기')),
          ]),
          if (api != null) ...[
            SizedBox(height: layout.short ? 4 : 16),
            _boardTabs(ranking && !side),
            SizedBox(height: layout.short ? 4 : 12),
          ],
          if (showRank)
            const RankingPanel()
          else ...[
            if (api != null) ...[_tools(), const SizedBox(height: 6)],
            ..._feed(app, api),
          ],
        ]),
      );
      if (!side) return feed;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: feed),
        SizedBox(
          width: 360,
          child: ListView(
              padding: EdgeInsets.fromLTRB(0, layout.top, layout.gutter, 40), children: const [RankingPanel()]),
        ),
      ]);
    });
  }

  /// 게시판 고르기. [rank] 이면 '순위' 도 같은 줄에 둔다.
  Widget _boardTabs(bool rank) {
    const rankTab = '#rank';
    return TextTabs<String?>(
      items: [
        (null, '전체'),
        if (rank) (rankTab, '공부 시간 순위'),
        for (final b in _boards) (b.id, b.name),
      ],
      selected: rank && _rank ? rankTab : _board,
      keyOf: (v) => v == null ? null : Key('board-$v'),
      onChanged: (v) {
        setState(() {
          _rank = v == rankTab;
          if (!_rank) _board = v;
        });
        if (!_rank) _load();
      },
    );
  }

  Widget _tools() => Row(children: [
        TextTabs<String>(
          items: const [('new', '최신'), ('hot', '인기')],
          selected: _sort,
          onChanged: (v) {
            setState(() => _sort = v);
            _load();
          },
        ),
        const SizedBox(width: 24),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '검색', isDense: true),
                onSubmitted: (v) {
                  _q = v.trim();
                  _load();
                },
              ),
            ),
          ),
        ),
      ]);

  List<Widget> _feed(AppState app, CommunityApi? api) {
    if (api == null) {
      return const [
        SizedBox(height: 40),
        EmptyState(
          title: '커뮤니티 서버에 연결되지 않았어요',
          message: '설정 → 선생님 서버 주소를 입력하면 게시판과 공부시간 순위를 쓸 수 있어요.',
        ),
      ];
    }
    if (_error != null) {
      return [
        const SizedBox(height: 30),
        EmptyState(
          title: '불러오지 못했어요',
          message: _error,
          action: OutlinedButton(onPressed: _load, child: const Text('다시 시도')),
        ),
      ];
    }
    if (_posts.isEmpty) {
      return [
        if (_loading) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
        if (!_loading)
          const Padding(
            padding: EdgeInsets.only(top: 30),
            child: EmptyState(title: '아직 글이 없어요'),
          ),
      ];
    }
    return [
      for (final p in _posts)
        _PostTile(
          post: p,
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PostScreen(postId: p.id)));
            _load();
          },
        ),
      if (_more)
        Center(
          child: SectionAction(_loading ? '불러오는 중…' : '더 보기', onTap: _loading ? null : () => _load(append: true)),
        ),
    ];
  }
}

/// 글 목록의 한 줄: 제목 … 댓글 수, 그 아래 미리보기와 누가 언제.
class _PostTile extends StatelessWidget {
  const _PostTile({required this.post, required this.onTap});
  final Post post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = post;
    final meta = [
      if (!p.notice) Board.nameOf(p.board),
      p.author,
      if (p.grade.isNotEmpty) p.grade,
      relTime(p.createdAt),
      if (p.mine) '내 글',
      if (p.problemId != null) '문제 첨부',
      if (p.attachments.isNotEmpty) 'PDF ${p.attachments.length}',
      if (!p.notice && p.likes > 0) '응원 ${p.likes}',
      '조회 ${p.views}',
    ].join(' · ');
    return LedgerRow(
      p.notice ? '공지  ${p.title}' : p.title,
      key: Key('post-${p.id}'),
      onTap: onTap,
      note: p.preview.isEmpty ? meta : '${plainLine(p.preview, 60)}\n$meta',
      value: p.notice || p.commentCount == 0 ? null : '댓글 ${p.commentCount}',
    );
  }
}

// ============================================================ post
class PostScreen extends StatefulWidget {
  const PostScreen({super.key, required this.postId});
  final String postId;

  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
  Post? _post;
  String? _error;
  final _comment = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  CommunityApi get _api => AppScope.read(context).community!;

  Future<void> _load() async {
    try {
      final p = await _api.post(widget.postId);
      if (mounted) setState(() => _post = p);
    } on CommunityError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _sendComment() async {
    final t = _comment.text.trim();
    if (t.isEmpty || _sending) return;
    final app = AppScope.read(context);
    setState(() => _sending = true);
    try {
      await _api.comment(widget.postId, author: app.communityName, grade: app.communityIdentity, body: t);
      _comment.clear();
      await _load();
    } on CommunityError catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _like() async {
    try {
      await _api.like(widget.postId);
      await _load();
    } on CommunityError catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _menu(String v) async {
    try {
      if (v == 'delete') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('글을 지울까요?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('지우기')),
            ],
          ),
        );
        if (ok != true) return;
        await _api.deletePost(widget.postId);
        if (mounted) Navigator.of(context).pop();
      } else if (v == 'report') {
        final reason = await _askReason();
        if (reason == null) return;
        await _api.report(widget.postId, reason);
        _toast('신고했어요. 운영자가 확인할게요.');
      } else if (v == 'block') {
        final p = _post;
        if (p == null || !await _askBlock(p.author)) return;
        await _api.block(p.id);
        if (!mounted) return;
        _toast('${p.author} 님을 차단했어요');
        Navigator.of(context).pop();
      }
    } on CommunityError catch (e) {
      _toast(e.message);
    }
  }

  Future<String?> _askReason() => showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('신고 사유'),
          children: [
            for (final r in ['욕설·비방', '광고·도배', '음란·불쾌', '개인정보 노출', '저작권 침해', '기타'])
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, r), child: Text(r)),
          ],
        ),
      );

  Future<bool> _askBlock(String name) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$name 님을 차단할까요?'),
          content: const Text('이 사람의 글과 댓글이 더는 보이지 않아요. 상대에게는 알리지 않고, 설정의 "차단한 사람"에서 풀 수 있어요.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            FilledButton(key: const Key('block-go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('차단')),
          ],
        ),
      ) ==
      true;

  Future<void> _commentMenu(Post p, Comment c, String v) async {
    try {
      if (v == 'report') {
        final reason = await _askReason();
        if (reason == null) return;
        await _api.reportComment(p.id, c.id, reason);
        _toast('신고했어요. 운영자가 확인할게요.');
      } else {
        if (!await _askBlock(c.author)) return;
        await _api.block(p.id, commentId: c.id);
        _toast('${c.author} 님을 차단했어요');
        await _load();
      }
    } on CommunityError catch (e) {
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = _post;
    final layout = AppLayout.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 48 : null,
        title: Text(p == null ? '' : Board.nameOf(p.board)),
        actions: [
          if (p != null && !p.notice)
            PopupMenuButton<String>(
              key: const Key('post-menu'),
              tooltip: '글 메뉴',
              onSelected: _menu,
              itemBuilder: (_) => [
                if (p.mine) const PopupMenuItem(value: 'delete', child: Text('삭제')),
                if (!p.mine) const PopupMenuItem(value: 'report', child: Text('신고')),
                if (!p.mine) const PopupMenuItem(value: 'block', child: Text('이 사람 차단')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: p == null
            ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!))
            : Column(children: [
                Expanded(child: _reading(app, p, layout)),
                if (!p.notice) _composer(app, layout),
              ]),
      ),
    );
  }

  /// 본문 폭: 글줄이 너무 길어지지 않게.
  static Widget _measure(Widget child) => Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child),
      );

  Widget _reading(AppState app, Post p, AppLayout layout) {
    final prob = p.problemId == null ? null : app.problem(p.problemId!);
    return ListView(padding: EdgeInsets.fromLTRB(layout.gutter, 8, layout.gutter, 24), children: [
      _measure(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageTitle(p.title,
            note: [p.author, if (p.grade.isNotEmpty) p.grade, relTime(p.createdAt), '조회 ${p.views}'].join(' · ')),
        const SizedBox(height: 20),
        MathText(p.body, style: AppText.row.copyWith(height: 1.75, fontWeight: FontWeight.w400)),
        const SizedBox(height: 20),
        if (p.attachments.isNotEmpty) ...[_AttachmentList(post: p, onChanged: _load), const SizedBox(height: 20)],
        if (p.problemId != null) ...[
          Section('함께 올린 문제', children: [
            LedgerRow(
              prob == null ? '이 기기에서 찾을 수 없는 문제예요' : '${prob.subjectName} ${prob.topic}',
              quiet: prob == null,
              value: prob == null ? null : '문제 보기',
              onTap: prob == null ? null : () => SolveScreen.open(context, title: '질문한 문제', problems: [prob]),
            ),
          ]),
          const SizedBox(height: 20),
        ],
        if (!p.notice) ...[
          Section('댓글 ${p.comments.length}',
              trailing: SectionAction(p.liked ? '응원함 ${p.likes}' : '응원 ${p.likes}',
                  key: const Key('post-like'), onTap: _like),
              children: [for (final c in p.comments) _commentRow(p, c)]),
        ],
      ])),
    ]);
  }

  Widget _commentRow(Post p, Comment c) => LedgerRow(
        c.body,
        note: [c.author, if (c.grade.isNotEmpty) c.grade, relTime(c.createdAt)].join(' · '),
        trailing: !c.mine
            ? PopupMenuButton<String>(
                key: Key('comment-menu-${c.id}'),
                tooltip: '댓글 메뉴',
                iconColor: AppColors.inkMuted,
                onSelected: (v) => _commentMenu(p, c, v),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'report', child: Text('신고')),
                  PopupMenuItem(value: 'block', child: Text('이 사람 차단')),
                ],
              )
            : SectionAction('지우기', onTap: () async {
                try {
                  await _api.deleteComment(p.id, c.id);
                  await _load();
                } on CommunityError catch (e) {
                  _toast(e.message);
                }
              }),
      );

  Widget _composer(AppState app, AppLayout layout) => Column(mainAxisSize: MainAxisSize.min, children: [
        const Divider(),
        Padding(
          padding: EdgeInsets.fromLTRB(layout.gutter, 8, layout.gutter, 8),
          child: _measure(Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: TextField(
                key: const Key('comment-input'),
                controller: _comment,
                minLines: 1,
                maxLines: layout.short ? 2 : 4,
                decoration: InputDecoration(
                    hintText: '${[
                      app.communityName,
                      if (!layout.narrow && app.communityIdentity.isNotEmpty) app.communityIdentity,
                    ].join(' · ')}(으)로 댓글 달기',
                    isDense: true),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              key: const Key('comment-send'),
              onPressed: _sending ? null : _sendComment,
              child: const Text('올리기'),
            ),
          ])),
        ),
      ]);
}

/// 글에 붙은 PDF. 글쓴이와 선생님만 열 수 있다 (서버도 같은 규칙).
class _AttachmentList extends StatefulWidget {
  const _AttachmentList({required this.post, required this.onChanged});
  final Post post;
  final Future<void> Function() onChanged;

  @override
  State<_AttachmentList> createState() => _AttachmentListState();
}

class _AttachmentListState extends State<_AttachmentList> {
  String? _busy;

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _open(Attachment a) async {
    final api = AppScope.read(context).community;
    if (api == null || _busy != null) return;
    setState(() => _busy = a.id);
    try {
      final bytes = await api.downloadAttachment(widget.post.id, a.id);
      // 밖으로 내줄 수 있는 폴더는 여기뿐이다 (tools/patch_android.sh 의 filepaths.xml). 지난번에 연 파일은 지운다.
      final dir = Directory('${(await getTemporaryDirectory()).path}/community');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final safe = a.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final f = File('${dir.path}/${a.id}_$safe');
      await f.writeAsBytes(bytes, flush: true);
      final r = await OpenFilex.open(f.path, type: 'application/pdf');
      if (r.type != ResultType.done) _toast('PDF를 열 수 있는 앱이 없어요 (${r.message})');
    } on CommunityError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('파일을 열지 못했어요');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove(Attachment a) async {
    final api = AppScope.read(context).community;
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('첨부 파일을 지울까요?'),
        content: Text(a.name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('지우기')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.deleteAttachment(widget.post.id, a.id);
      await widget.onChanged();
    } on CommunityError catch (e) {
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = widget.post;
    final canOpen = p.mine || app.isTeacher;
    return Section('첨부 PDF', note: canOpen ? null : '글쓴이와 선생님만 열 수 있어요', children: [
      for (final a in p.attachments)
        LedgerRow(
          a.name,
          note: a.sizeLabel,
          trailing: !canOpen && !p.mine
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  if (p.mine) SectionAction('지우기', onTap: () => _remove(a)),
                  if (canOpen)
                    SectionAction(_busy == a.id ? '여는 중…' : '열기',
                        key: Key('attachment-open-${a.id}'), onTap: _busy != null ? null : () => _open(a)),
                ]),
        ),
    ]);
  }
}

class _PickedPdf {
  const _PickedPdf(this.name, this.bytes);
  final String name;
  final List<int> bytes;
}

// ============================================================ write
class WritePostScreen extends StatefulWidget {
  const WritePostScreen({super.key, this.board = 'free', this.problem});
  final String board;

  /// "이 문제 질문하기" from the solve screen.
  final Problem? problem;

  @override
  State<WritePostScreen> createState() => _WritePostScreenState();
}

class _WritePostScreenState extends State<WritePostScreen> {
  late String _board = widget.problem != null ? 'qna' : widget.board;
  late final _title = TextEditingController(
      text: widget.problem == null ? '' : '[${widget.problem!.subjectName}] ${widget.problem!.topic} 질문');
  final _body = TextEditingController();
  bool _sending = false;

  /// 자료요청 글에 붙일 PDF (글을 올린 뒤 하나씩 올린다).
  final List<_PickedPdf> _files = [];
  static const _maxFiles = 3;
  static const _maxBytes = 20 * 1024 * 1024;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _pickFiles() async {
    try {
      const pdf = XTypeGroup(
          label: 'PDF', extensions: ['pdf'], mimeTypes: ['application/pdf'], uniformTypeIdentifiers: ['com.adobe.pdf']);
      final picked = await openFiles(acceptedTypeGroups: const [pdf]);
      if (picked.isEmpty || !mounted) return;
      final add = <_PickedPdf>[];
      for (final f in picked) {
        if (_files.length + add.length >= _maxFiles) {
          _snack('PDF는 $_maxFiles개까지 붙일 수 있어요');
          break;
        }
        final size = await f.length();
        if (size > _maxBytes) {
          _snack('${f.name} 은(는) 20MB를 넘어서 붙일 수 없어요');
          continue;
        }
        final bytes = await f.readAsBytes();
        if (bytes.length < 5 || String.fromCharCodes(bytes.sublist(0, 5)) != '%PDF-') {
          _snack('${f.name} 은(는) PDF 파일이 아니에요');
          continue;
        }
        add.add(_PickedPdf(f.name.isEmpty ? '자료.pdf' : f.name, bytes));
      }
      if (mounted) setState(() => _files.addAll(add));
    } catch (_) {
      _snack('파일을 고르지 못했어요');
    }
  }

  Future<void> _send() async {
    final app = AppScope.read(context);
    final api = app.community;
    if (api == null || _sending) return;
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('제목과 내용을 써 주세요')));
      return;
    }
    setState(() => _sending = true);
    try {
      final created = await api.write(
        author: app.communityName,
        grade: app.communityIdentity,
        board: _board,
        title: _title.text.trim(),
        body: _body.text.trim(),
        problemId: widget.problem?.id,
      );
      var failed = 0;
      String? why;
      if (Board.canAttach(_board)) {
        for (final f in _files) {
          try {
            await api.attach(created.id, f.name, f.bytes);
          } on CommunityError catch (e) {
            failed++;
            why = e.message;
          }
        }
      }
      if (failed > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('글은 올렸지만 PDF $failed개는 올리지 못했어요 · $why')));
      }
      if (mounted) Navigator.of(context).pop(true);
    } on CommunityError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = AppLayout.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 52 : 64,
        title: const Text('글쓰기'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton(
              key: const Key('post-send'),
              onPressed: _sending ? null : _send,
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              child: Text(_sending ? '올리는 중…' : '올리기'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(padding: EdgeInsets.fromLTRB(layout.gutter, 4, layout.gutter, 32), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Wrap(spacing: 20, children: [
                  for (final b in Board.forGrades(app.learner.grades))
                    _WordChoice(
                      key: Key('write-board-${b.id}'),
                      label: b.name,
                      selected: _board == b.id,
                      onTap: () => setState(() => _board = b.id),
                    ),
                ]),
                const SizedBox(height: 12),
                if (_board == 'request')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      '과목·교재·단원(예: 공업수학1 라플라스 변환), 원하는 유형과 문항 수를 적어 주세요. '
                      '강의 자료나 수업 필기를 PDF로 올려 주시면 그 내용에 맞춰 문제를 새로 만들 수 있어요.',
                      style: AppText.note.copyWith(color: AppColors.inkSoft),
                    ),
                  ),
                TextField(
                  key: const Key('post-title'),
                  controller: _title,
                  maxLength: 80,
                  decoration: const InputDecoration(hintText: '제목', counterText: ''),
                  style: AppText.row.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('post-body'),
                  controller: _body,
                  minLines: layout.short ? 4 : 10,
                  maxLines: 24,
                  maxLength: 5000,
                  decoration: const InputDecoration(hintText: '내용 · 수식은 \$x^2\$ 처럼 써요', alignLabelWithHint: true),
                ),
                if (widget.problem != null) LedgerRow('함께 올리는 문제', note: plainLine(widget.problem!.stem, 80)),
                if (Board.canAttach(_board)) ...[
                  const SizedBox(height: 14),
                  Section('PDF 첨부 (선택)',
                      trailing: SectionAction('고르기',
                          key: const Key('attach-pick'),
                          onTap: _sending || _files.length >= _maxFiles ? null : _pickFiles),
                      children: [
                        for (var i = 0; i < _files.length; i++)
                          LedgerRow(
                            _files[i].name,
                            note: '${(_files[i].bytes.length / 1048576).toStringAsFixed(1)}MB',
                            trailing:
                                SectionAction('빼기', onTap: _sending ? null : () => setState(() => _files.removeAt(i))),
                          ),
                        const SizedBox(height: 8),
                        Text('파일당 20MB까지, 최대 3개 · 글쓴이와 선생님만 열어 볼 수 있어요', style: AppText.note),
                      ]),
                ],
                const SizedBox(height: 14),
                Text(
                    '${app.communityName}${app.communityIdentity.isEmpty ? '' : ' · ${app.communityIdentity}'}(으)로 올라가요 · 실명·연락처 등 개인정보는 쓰지 마세요',
                    style: AppText.note),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// 여러 줄로 늘어놓는 글자 고르기 (게시판이 한 줄에 다 안 들어가 가려지지 않게).
class _WordChoice extends StatelessWidget {
  const _WordChoice({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(height: 10),
              Text(label,
                  style: AppText.row.copyWith(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? AppColors.ink : AppColors.inkMuted)),
              const SizedBox(height: 10),
            ]),
          ),
        ),
      );
}

// ============================================================ ranking
/// 공부시간 순위 — names are masked (오XX) before they leave the tablet.
class RankingPanel extends StatefulWidget {
  const RankingPanel({super.key});

  @override
  State<RankingPanel> createState() => _RankingPanelState();
}

class _RankingPanelState extends State<RankingPanel> {
  String _period = 'day';
  bool _myGrade = false;
  Ranking? _r;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = AppScope.read(context);
    final api = app.community;
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await app.reportStudy();
      final r = await api.ranking(period: _period, grade: _myGrade ? app.learner.grade : null);
      if (mounted) setState(() => _r = r);
    } on CommunityError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = _r;
    final entries = r?.entries ?? const <RankEntry>[];
    final grade = app.learner.grade;
    return Column(key: const Key('ranking-panel'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('공부 시간 순위', trailing: SectionAction('새로고침', onTap: _loading ? null : _load)),
      Row(children: [
        Expanded(
          child: TextTabs<String>(
            items: const [('day', '오늘'), ('week', '이번 주')],
            selected: _period,
            onChanged: (v) {
              setState(() => _period = v);
              _load();
            },
          ),
        ),
        if (grade.isNotEmpty)
          Flexible(
            child: TextTabs<bool>(
              items: [(false, '전체'), (true, grade)],
              selected: _myGrade,
              onChanged: (v) {
                setState(() => _myGrade = v);
                _load();
              },
            ),
          ),
      ]),
      const SizedBox(height: 4),
      if (!app.learner.rankingOptIn)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text('순위 참여가 꺼져 있어요 · 설정에서 켤 수 있어요', style: AppText.note),
        ),
      if (_error != null)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(_error!, style: AppText.note.copyWith(color: AppColors.wrong)))
      else if (r == null)
        const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
      else if (entries.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text('아직 기록이 없어요', style: AppText.note))
      else
        for (final e in entries) _RankRow(e),
      if (r != null && r.myRank != null && !entries.any((e) => e.me))
        _RankRow(RankEntry(r.myRank!, maskName(app.profile.name), grade, r.myStudyMs, 0, true)),
      const SizedBox(height: 12),
      Text('전체 ${r?.total ?? 0}명 · 이름은 첫 글자만 보여요\n공부 시간은 타이머와 앱에서 공부한 시간을 더한 값이에요.', style: AppText.note),
    ]);
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow(this.e);
  final RankEntry e;

  @override
  Widget build(BuildContext context) => LedgerRow(
        e.me ? '${e.name} (나)' : e.name,
        lead: '${e.rank}',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (e.grade.isNotEmpty) Text(e.grade, style: AppText.note),
          SizedBox(
            width: 104,
            child: Text(fmtStudy(e.studyMs),
                textAlign: TextAlign.right,
                style: AppText.row.copyWith(
                    fontSize: 15,
                    fontWeight: e.me ? FontWeight.w600 : FontWeight.w500,
                    color: e.me ? AppColors.ink : AppColors.inkSoft)),
          ),
        ]),
      );
}
