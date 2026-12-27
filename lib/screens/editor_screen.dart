import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/problem_bank.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import 'community_screen.dart' show plainLine;
import 'solve_screen.dart';

/// 내 문제: teachers/students add their own problems (with LaTeX preview).
class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final list = app.customProblems;
    final layout = AppLayout.of(context);
    void edit([Problem? p]) =>
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProblemEditor(existing: p)));
    return ListView(
      padding: EdgeInsets.fromLTRB(layout.gutter, layout.top, layout.gutter, 40),
      children: [
        Row(children: [
          Expanded(child: PageTitle('내 문제', note: list.isEmpty ? null : '${list.length}문항')),
          if (list.isNotEmpty)
            SectionAction('모두 풀기', onTap: () => SolveScreen.open(context, title: '내 문제', problems: list)),
          const SizedBox(width: 8),
          FilledButton(onPressed: edit, child: const Text('새 문제')),
        ]),
        SizedBox(height: layout.short ? 8 : 20),
        if (list.isEmpty) const EmptyState(title: '아직 만든 문제가 없어요', message: '만든 문제도 채점과 오답노트에 그대로 들어가요.'),
        for (final (i, p) in list.indexed)
          LedgerRow(
            '${p.subjectName} · ${p.topic.isEmpty ? p.unit : p.topic}',
            lead: '${i + 1}',
            note: plainLine(p.stem, 60),
            onTap: () => edit(p),
            trailing: PopupMenuButton<String>(
              tooltip: '더보기',
              onSelected: (v) => switch (v) {
                'solve' => SolveScreen.open(context, title: '내 문제', problems: [p]),
                'edit' => edit(p),
                _ => _delete(context, app, p),
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'solve', child: Text('풀기')),
                PopupMenuItem(value: 'edit', child: Text('수정')),
                PopupMenuItem(value: 'delete', child: Text('삭제')),
              ],
            ),
          ),
      ],
    );
  }

  static Future<void> _delete(BuildContext context, AppState app, Problem p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('문제를 삭제할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('삭제')),
        ],
      ),
    );
    if (ok == true) app.deleteCustom(p.id);
  }
}

class ProblemEditor extends StatefulWidget {
  const ProblemEditor({super.key, this.existing});
  final Problem? existing;

  @override
  State<ProblemEditor> createState() => _ProblemEditorState();
}

class _ProblemEditorState extends State<ProblemEditor> {
  late String _subjectId;
  late ProblemType _type;
  late int _difficulty;
  final _unit = TextEditingController();
  final _topic = TextEditingController();
  final _stem = TextEditingController();
  final _box = TextEditingController();
  final List<TextEditingController> _choices = List.generate(5, (_) => TextEditingController());
  int _choiceAnswer = 1;

  /// 좁은 화면에서 쓰는 칸 대신 미리보기를 보는 중.
  bool _preview = false;
  final _answer = TextEditingController();
  final _unitLabel = TextEditingController();
  final _solution = TextEditingController();
  final _hint = TextEditingController();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _subjectId = e?.subjectId ?? ProblemBank.customSubjectId;
    _type = e?.type ?? ProblemType.choice;
    _difficulty = e?.difficulty ?? 2;
    if (e != null) {
      _unit.text = e.unit;
      _topic.text = e.topic;
      _stem.text = e.stem;
      _box.text = e.boxItems.join('\n');
      for (var i = 0; i < 5 && i < e.choices.length; i++) {
        _choices[i].text = e.choices[i];
      }
      if (e.isChoice) {
        _choiceAnswer = int.tryParse(e.answer) ?? 1;
      } else {
        _answer.text = e.answer;
      }
      _unitLabel.text = e.answerUnit ?? '';
      _solution.text = e.solution;
      _hint.text = e.hint ?? '';
    }
    for (final c in [_stem, _box, _solution, ..._choices]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_unit, _topic, _stem, _box, _answer, _unitLabel, _solution, _hint, ..._choices]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _valid {
    if (_stem.text.trim().isEmpty) return false;
    if (_type == ProblemType.choice) {
      return _choices.every((c) => c.text.trim().isNotEmpty);
    }
    return _answer.text.trim().isNotEmpty;
  }

  void _save() {
    final app = AppScope.read(context);
    final sub = app.bank.subject(_subjectId);
    final p = Problem(
      id: widget.existing?.id ?? app.newCustomId(),
      subjectId: _subjectId,
      subjectName: sub?.name ?? ProblemBank.customSubjectName,
      unit: _unit.text.trim().isEmpty ? '직접 만든 문제' : _unit.text.trim(),
      topic: _topic.text.trim(),
      stem: _stem.text.trim(),
      answer: _type == ProblemType.choice ? '$_choiceAnswer' : _answer.text.trim(),
      solution: _solution.text.trim(),
      difficulty: _difficulty,
      type: _type,
      boxItems: _box.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      choices: _type == ProblemType.choice ? _choices.map((c) => c.text.trim()).toList() : const <String>[],
      answerUnit: _unitLabel.text.trim().isEmpty ? null : _unitLabel.text.trim(),
      hint: _hint.text.trim().isEmpty ? null : _hint.text.trim(),
      custom: true,
    );
    app.saveCustom(p);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('문제를 저장했어요')));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final subjects = [
      for (final s in app.bank.subjects) (s.id, s.name),
      if (!app.bank.subjects.any((s) => s.id == ProblemBank.customSubjectId))
        (ProblemBank.customSubjectId, ProblemBank.customSubjectName),
    ];
    final layout = AppLayout.of(context);
    final twoPane = layout.size.width >= 800;
    final g = layout.gutter;
    final form = ListView(
      padding: EdgeInsets.fromLTRB(g, 14, twoPane ? 0 : g, 40),
      children: [
        LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth < 560 ? box.maxWidth : (box.maxWidth - 24) / 3;
          return Wrap(spacing: 12, runSpacing: 14, children: [
            SizedBox(
              width: w,
              child: DropdownButtonFormField<String>(
                initialValue: _subjectId,
                isExpanded: true,
                decoration: const InputDecoration(prefixText: '과목  '),
                items: [
                  for (final (id, name) in subjects)
                    DropdownMenuItem(value: id, child: Text(name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _subjectId = v ?? _subjectId),
              ),
            ),
            SizedBox(width: w, child: TextField(controller: _unit, decoration: const InputDecoration(labelText: '단원'))),
            SizedBox(
                width: w, child: TextField(controller: _topic, decoration: const InputDecoration(labelText: '유형'))),
          ]);
        }),
        const SizedBox(height: 8),
        Wrap(spacing: 28, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _pick<ProblemType>('답', const [(ProblemType.choice, '5지선다'), (ProblemType.short, '단답형')], _type,
              (v) => setState(() => _type = v)),
          _pick<int>(
              '난이도', [for (var i = 1; i <= 5; i++) (i, '$i')], _difficulty, (v) => setState(() => _difficulty = v)),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _stem,
          maxLines: 6,
          minLines: 4,
          decoration: const InputDecoration(
            labelText: '문제',
            alignLabelWithHint: true,
            hintText: r'예) $\int_0^1 x e^x\,dx$ 의 값은?',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _box,
          maxLines: 4,
          minLines: 2,
          decoration: const InputDecoration(
              labelText: '〈보기〉 (선택, 한 줄에 하나)', alignLabelWithHint: true, hintText: 'ㄱ. ...\nㄴ. ...\nㄷ. ...'),
        ),
        const SizedBox(height: 20),
        if (_type == ProblemType.choice) ...[
          const SectionHeader('선택지', subtitle: '번호를 눌러 정답을 정해요'),
          const SizedBox(height: 10),
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                InkWell(
                  onTap: () => setState(() => _choiceAnswer = i + 1),
                  child: SizedBox(
                    width: 64,
                    height: 48,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(_choiceAnswer == i + 1 ? '${i + 1} 정답' : '${i + 1}',
                          style: AppText.row.copyWith(
                              fontWeight: _choiceAnswer == i + 1 ? FontWeight.w600 : FontWeight.w400,
                              color: _choiceAnswer == i + 1 ? AppColors.ink : AppColors.inkMuted)),
                    ),
                  ),
                ),
                Expanded(child: TextField(controller: _choices[i])),
              ]),
            ),
        ] else
          Row(children: [
            Expanded(
              flex: 5,
              child: TextField(
                  controller: _answer,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: '정답 (숫자, 분수, 2√3 등)')),
            ),
            const SizedBox(width: 12),
            Expanded(
                flex: 3,
                child: TextField(controller: _unitLabel, decoration: const InputDecoration(labelText: '단위 (선택)'))),
          ]),
        const SizedBox(height: 12),
        TextField(
          controller: _solution,
          maxLines: 6,
          minLines: 3,
          decoration: const InputDecoration(labelText: '해설', alignLabelWithHint: true),
        ),
        const SizedBox(height: 14),
        TextField(controller: _hint, decoration: const InputDecoration(labelText: '힌트 (선택)')),
      ],
    );
    final preview = ListView(padding: EdgeInsets.fromLTRB(twoPane ? 0 : g, 8, g, 40), children: [_previewBody()]);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 52 : 64,
        title: Text(widget.existing == null ? '새 문제' : '문제 수정'),
        actions: [
          if (!twoPane) SectionAction(_preview ? '쓰기' : '미리보기', onTap: () => setState(() => _preview = !_preview)),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 16),
            child: FilledButton(
              onPressed: _valid ? _save : null,
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              child: const Text('저장'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: twoPane
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(flex: 3, child: form),
                SizedBox(width: layout.wide ? 56 : 28),
                Expanded(flex: 2, child: preview),
              ])
            : (_preview ? preview : form),
      ),
    );
  }

  Widget _pick<T>(String label, List<(T, String)> items, T selected, ValueChanged<T> onChanged) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: AppText.note),
        const SizedBox(width: 16),
        Flexible(child: TextTabs<T>(items: items, selected: selected, onChanged: onChanged)),
      ]);

  Widget _previewBody() {
    final body = AppText.row.copyWith(height: 1.7, fontWeight: FontWeight.w400);
    return Section('미리보기', children: [
      const SizedBox(height: 14),
      if (_stem.text.isEmpty) Text('아직 쓴 내용이 없어요', style: AppText.note) else MathText(_stem.text, style: body),
      if (_box.text.trim().isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('〈보기〉', style: AppText.note),
        for (final l in _box.text.split('\n').where((e) => e.trim().isNotEmpty))
          MathText(l, style: body.copyWith(fontSize: 15)),
      ],
      if (_type == ProblemType.choice) ...[
        const SizedBox(height: 14),
        for (var i = 0; i < 5; i++)
          if (_choices[i].text.isNotEmpty)
            MathText('${circled(i + 1)} ${_choices[i].text}',
                style: body.copyWith(
                    fontSize: 15, fontWeight: _choiceAnswer == i + 1 ? FontWeight.w600 : FontWeight.w400)),
      ],
      if (_solution.text.isNotEmpty) ...[
        const SizedBox(height: 24),
        const SectionHeader('해설'),
        const SizedBox(height: 10),
        MathText(_solution.text, style: body.copyWith(fontSize: 15)),
      ],
    ]);
  }
}
