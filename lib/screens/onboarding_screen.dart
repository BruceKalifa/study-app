import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/goals.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/billing_parts.dart' show SoftFields;
import '../widgets/common.dart';
import '../widgets/track_picker.dart';
import 'workbook_store_screen.dart' show WorkbookCatalog;

/// First run (and "학습 설정 바꾸기"): 이름·학교 → 목표 → 교재 고르기(내 교재).
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.editing = false});

  /// Opened from settings: prefilled, closes when done.
  final bool editing;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0;
  late final TextEditingController _name;
  /// 고른 학년·과정 (복수 선택, 고른 순서대로 — 첫 번째가 대표)
  final List<String> _grades = [];
  /// 고른 목표 (복수 선택) — 고른 과정에 맞는 목록에서 고른다 (lib/app/goals.dart)
  final List<String> _goals = [];
  final List<String> _workbooks = [];

  @override
  void initState() {
    super.initState();
    final app = AppScope.read(context);
    final acc = app.account;
    _name = TextEditingController(text: acc != null ? acc.name : (app.profile.name == '학생' ? '' : app.profile.name));
    if (acc != null && acc.grades.isNotEmpty) {
      _grades.addAll(acc.grades);
    } else if (acc != null && acc.grade.isNotEmpty) {
      _grades.add(acc.grade);
    }
    if (widget.editing || app.learner.onboarded) {
      _grades
        ..clear()
        ..addAll(app.learner.grades);
      _goals.addAll(app.learner.goals);
      _workbooks.addAll(app.learner.workbooks);
    } else if (kGrades.contains(app.learner.grade) && acc != null && acc.grade.isEmpty) {
      _grades.add(app.learner.grade);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// 과정을 다시 골랐을 수 있으니 목록에 없는 목표는 빼고, 하나도 없으면 맨 위 것을 미리 골라 둔다.
  void _syncGoals() {
    final valid = goalLabels(_grades);
    _goals.removeWhere((g) => !valid.contains(g));
    if (_goals.isEmpty && valid.isNotEmpty) _goals.add(valid.first);
  }

  void _finish(AppState app) {
    app.completeOnboarding(
      name: _name.text,
      grade: _grades.first,
      grades: List<String>.of(_grades),
      goals: List<String>.of(_goals),
      courses: const <String>[],
      workbooks: List<String>.of(_workbooks),
    );
    if (widget.editing && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  static const _titles = ['이름과 학교', '목표', '교재 고르기'];
  static const _notes = [
    '학교와 과정에 맞는 교재가 보여요.',
    '여러 개 골라도 돼요. 목표에 맞춰 D-day와 오늘의 세트를 짜요.',
    '고른 교재가 "내 교재"에 담기고, 그 문제로 오늘의 세트가 만들어져요. 나중에 더 담을 수 있어요.',
  ];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    // 가로로 넓은 화면은 왼쪽에 제목과 단추, 오른쪽에 고를 것. 위아래로 쌓으면 접은 폴드 가로에서 칸이 안 보인다.
    final split = l.wide || l.short;
    final last = _step == 2;
    // 과목 책은 문제집 여러 개가 들어 있어도 한 권으로 센다
    final picked = groupBooks([for (final id in _workbooks) app.bank.workbook(id) ?? app.lockedWorkbook(id) ?? Workbook(id: id, title: id, course: '')]);
    final n = picked.length;

    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('${_step + 1} / 3', style: AppText.note),
      const SizedBox(height: 4),
      PageTitle(_titles[_step], note: _notes[_step]),
    ]);
    final chosen = Text(
      n == 0 ? '아직 고른 교재가 없어요' : '내 교재 $n권: ${[for (final g in picked) g.title].join(', ')}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: AppText.note,
    );
    final back = TextButton(onPressed: () => setState(() => _step--), child: const Text('이전'));
    final next = FilledButton(
      key: Key(last ? 'onb-start' : 'onb-next'),
      onPressed: _grades.isEmpty || (_step == 1 && _goals.isEmpty)
          ? null // 학교·과정, 목표를 하나 이상 골라야 넘어간다
          : (last
              ? () => _finish(app)
              : () => setState(() {
                    _step++;
                    if (_step == 1) _syncGoals();
                  })),
      child: Text(last
          ? (widget.editing
              ? '저장하기'
              : n == 0
                  ? '나중에 고르고 시작하기'
                  : '$n권 담고 시작하기')
          : '다음'),
    );
    final body = KeyedSubtree(key: ValueKey(_step), child: _body(app));

    // 줄이 너무 길어지지 않게 가운데 한 단으로 (아래 줄은 화면 끝까지)
    Widget column(Widget child) =>
        Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 696), child: child));

    return SchoolLookPreview(
        grades: _grades,
        child: SoftFields(
        child: Scaffold(
      backgroundColor: AppColors.paper,
      appBar: widget.editing ? AppBar(title: const Text('학습 설정'), toolbarHeight: l.short ? 48 : null) : null,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: split ? 1240 : double.infinity),
            child: split
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: l.short ? 300 : 400,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(l.gutter, l.top, 0, 20),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          head,
                          if (last) ...[const SizedBox(height: 16), chosen],
                          SizedBox(height: l.short ? 16 : 32),
                          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                            next,
                            if (_step > 0) back,
                          ]),
                        ]),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(l.short ? 40 : 72, l.top, l.gutter, 24),
                        child: body,
                      ),
                    ),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(l.gutter, l.top, l.gutter, 24),
                        child: column(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          head,
                          const SizedBox(height: 28),
                          body,
                        ])),
                      ),
                    ),
                    const Divider(),
                    Padding(
                      padding: EdgeInsets.fromLTRB(l.gutter, 12, l.gutter, 12),
                      child: column(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (last) ...[chosen, const SizedBox(height: 10)],
                        Row(children: [
                          if (_step > 0) back,
                          const Spacer(),
                          next,
                        ]),
                      ])),
                    ),
                  ]),
          ),
        ),
      ),
    )));
  }

  Widget _body(AppState app) {
    switch (_step) {
      case 0:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('onb-name'),
            controller: _name,
            decoration: const InputDecoration(labelText: '이름', hintText: '이름 또는 닉네임'),
          ),
          const SizedBox(height: 24),
          const SectionHeader('학교·과정', subtitle: '여러 개 골라도 돼요. 대학생이면 학교를 골라 주세요'),
          TrackPicker(grades: _grades, onChanged: () => setState(() {})),
        ]);
      case 1:
        final sections = goalSections(_grades);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, (grade, options)) in sections.indexed) ...[
            if (i > 0) const SizedBox(height: 28),
            // 과정을 둘 이상 골랐을 때만 과정 이름으로 나눠 보여 준다
            if (sections.length > 1) SectionHeader(grade),
            for (final o in options)
              PickRow(
                key: Key('goal-${o.label}'),
                label: o.label,
                note: o.desc,
                selected: _goals.contains(o.label),
                onTap: () => setState(() {
                  if (!_goals.remove(o.label)) _goals.add(o.label);
                }),
              ),
          ],
        ]);
      default:
        return WorkbookCatalog(
          grades: _grades,
          shrinkWrap: true,
          isSelected: _workbooks.contains,
          onToggle: (w) => setState(() {
            if (_workbooks.contains(w.id)) {
              _workbooks.remove(w.id);
            } else {
              _workbooks.add(w.id);
            }
          }),
        );
    }
  }
}
