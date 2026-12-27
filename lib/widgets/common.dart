import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/subject_book.dart' show BookGroup;

/// 짧은 표시 글. 배경도 테두리도 없는 글자다 (알약 딱지를 쓰지 않는다).
class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.color = AppColors.inkMuted, this.dense = false});
  final String label;
  final Color color;
  final bool dense;

  @override
  Widget build(BuildContext context) =>
      Text(label, style: AppText.note.copyWith(fontSize: dense ? 12.5 : 13.5, fontWeight: FontWeight.w500, color: color));
}

/// 화면 제목. 한 번만. 옆에는 버튼이나 글자 하나까지.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.tag, this.note, this.trailing});
  final String title;

  /// 이름 옆 작은 박스 ([EditionBox]).
  final Widget? tag;
  final String? note;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < 560;
        final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TaggedName(Text(title, style: narrow ? AppText.titleSmall : AppText.title), tag: tag, gap: 10),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note!, style: AppText.note)),
        ]);
        if (trailing == null) return head;
        if (narrow) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head, const SizedBox(height: 16), trailing!]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: head), const SizedBox(width: 24), trailing!]);
      });
}

/// 구획: 이름 → 내용. 상자로 감싸지 않는다.
class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.note, this.trailing, required this.children});
  final String title;
  final String? note;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SectionHeader(title, subtitle: note, trailing: trailing),
        ...children,
      ]);
}

/// 차례의 한 줄: 이름(과 설명) … 오른쪽 끝에 숫자나 글자. 아래 가는 줄.
class LedgerRow extends StatelessWidget {
  const LedgerRow(this.label, {super.key, this.lead, this.tag, this.note, this.value, this.trailing, this.onTap, this.quiet = false, this.accent = false, this.last = false});
  final String label;

  /// 앞의 번호 ("3" 처럼 짧게).
  final String? lead;

  /// 이름 바로 옆에 붙는 작은 박스 ([EditionBox]).
  final Widget? tag;
  final String? note;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 이미 끝낸 것처럼 옅게 보일 줄.
  final bool quiet;

  /// 지금 할 줄 하나 (학교 색). 한 화면에 하나.
  final bool accent;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final now = accent ? SchoolLook.of(context).accent : null;
    final body = Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: last ? null : const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(children: [
        if (lead != null) SizedBox(width: 34, child: Text(lead!, style: AppText.note)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            TaggedName(
              Text(label, style: AppText.row.copyWith(color: now ?? (quiet ? AppColors.inkMuted : null))),
              tag: tag,
            ),
            if (note != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(note!, style: AppText.note)),
          ]),
        ),
        if (value != null)
          Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(value!, style: AppText.row.copyWith(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w400,
                      color: now ?? (quiet ? AppColors.inkMuted : AppColors.inkSoft)))),
        if (trailing != null) Padding(padding: const EdgeInsets.only(left: 16), child: trailing!),
      ]),
    );
    return onTap == null
        ? body
        : Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(AppTheme.radiusSmall), child: body));
  }
}

/// 이름과 그 옆의 작은 박스. 이름이 길면 이름만 줄을 바꾼다.
class TaggedName extends StatelessWidget {
  const TaggedName(this.name, {super.key, this.tag, this.gap = 8});
  final Widget name;
  final Widget? tag;
  final double gap;

  @override
  Widget build(BuildContext context) => tag == null
      ? name
      : Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: name), SizedBox(width: gap), tag!]);
}

/// 어느 판 교재인지 적는 작은 박스: 학교 판은 그 학교 색, 대학공통은 옅은 회색.
class EditionBox extends StatelessWidget {
  const EditionBox(this.label, {super.key, this.look, this.large = false});

  /// 박스가 필요 없는 묶음(시리즈 등)이면 null.
  static Widget? of(BookGroup g, {bool large = false}) => switch (g.edition) {
        final e? => EditionBox(e, look: g.schools.isEmpty ? null : SchoolLook.forSchool(g.schools.first), large: large),
        null => null,
      };

  final String label;

  /// 학교 판이면 그 학교의 색 (대학공통은 없음).
  final SchoolLook? look;
  final bool large;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: large ? 9 : 7, vertical: large ? 4 : 3),
        decoration: BoxDecoration(
            color: look == null ? AppColors.paperDeep : Color.alphaBlend(look!.accent.withValues(alpha: .1), AppColors.paper), borderRadius: BorderRadius.circular(large ? 8 : 6)),
        child: Text(label,
            maxLines: 1,
            style: TextStyle(
                fontFamily: AppTheme.font,
                fontSize: large ? 14 : 12,
                height: 1.2,
                letterSpacing: -.1,
                fontWeight: FontWeight.w600,
                color: look?.accent ?? AppColors.inkSoft)),
      );
}

/// 글자 탭: 고른 것만 옅은 면 위에 진하게. 좁으면 옆으로 민다.
class TextTabs<T> extends StatelessWidget {
  const TextTabs({super.key, required this.items, required this.selected, required this.onChanged, this.keyOf});

  /// (값, 이름)
  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final Key? Function(T value)? keyOf;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (i, (v, name)) in items.indexed)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
              child: Semantics(
                selected: v == selected,
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: keyOf?.call(v),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    onTap: () => onChanged(v),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: SchoolLook.of(context).selected.withValues(alpha: v == selected ? 1 : 0),
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
                      child: Text(name,
                          style: AppText.row.copyWith(
                              fontSize: 15.5,
                              fontWeight: v == selected ? FontWeight.w600 : FontWeight.w400,
                              color: v == selected ? SchoolLook.of(context).picked : AppColors.inkMuted)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

class DifficultyDots extends StatelessWidget {
  const DifficultyDots(this.level, {super.key, this.color = AppColors.ink, this.size = 7});
  final int level;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '난이도 $level / 5',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= 5; i++)
            Container(
              width: size,
              height: size,
              margin: EdgeInsets.only(right: i == 5 ? 0 : size * 0.45),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i <= level ? color : color.withValues(alpha: 0.15),
              ),
            ),
        ],
      ),
    );
  }
}

class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    this.size = 120,
    this.stroke = 12,
    this.color = AppColors.accent,
    this.track = AppColors.line,
    this.child,
  });
  final double value;
  final double size;
  final double stroke;
  final Color color;
  final Color track;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(v, stroke, color, track),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.v, this.stroke, this.color, this.track);
  final double v, stroke;
  final Color color, track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (math.min(size.width, size.height) - stroke) / 2;
    final c = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawCircle(c, r, p);
    if (v > 0) {
      p.color = color;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * v, false, p);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.v != v || old.color != color;
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.sub, this.icon, this.color = AppColors.ink});
  final String label;
  final String value;
  final String? sub;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // 라벨 한 줄 (작은 색 점 또는 아이콘) → 큰 고정폭 숫자 → 보조 글. 아이콘을 색 네모에 가두지 않는다.
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              if (icon != null)
                Icon(icon, size: 16, color: color)
              else
                Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 7),
              Flexible(
                child: Text(label,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
                    overflow: TextOverflow.ellipsis),
              ),
            ]),
            const SizedBox(height: 10),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1.2,
                    color: AppColors.ink,
                    height: 1.05,
                    fontFeatures: AppColors.tabular)),
            if (sub != null) ...[
              const SizedBox(height: 6),
              Text(sub!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, fontWeight: FontWeight.w600)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 구획 이름. 줄을 긋지 않고 여백으로 나눈다.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            Expanded(
              child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(title, style: AppText.section),
                if (subtitle != null) Text(subtitle!, style: AppText.note),
              ]),
            ),
            if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12), child: trailing!),
          ]),
        ),
      );
}

/// 구획 이름 오른쪽에 놓는 작은 글자 버튼.
class SectionAction extends StatelessWidget {
  const SectionAction(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: AppColors.inkSoft,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(
              fontFamily: AppTheme.font, fontSize: 14.5, fontWeight: FontWeight.w500, letterSpacing: -0.2),
        ),
        child: Text(label),
      );
}

/// 지금 할 일 하나를 받쳐 주는 옅은 면. **한 화면에 하나만** 쓴다 (여러 개 놓으면 다시 카드 격자가 된다).
class FocusPanel extends StatelessWidget {
  const FocusPanel({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Container(
          width: double.infinity,
          padding: padding ?? EdgeInsets.all(box.maxWidth < 560 ? 22 : 30),
          decoration: BoxDecoration(color: SchoolLook.of(context).soft, borderRadius: BorderRadius.circular(AppTheme.radiusLarge)),
          child: child,
        ),
      );
}

/// 비어 있을 때: 그림 없이 사실 한 줄과 할 수 있는 일 하나.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, this.message, this.action});
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink, letterSpacing: -0.3)),
            if (message != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Text(message!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14.5, height: 1.55, color: AppColors.inkMuted, fontWeight: FontWeight.w500)),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

/// 비율을 나타내는 가는 줄.
class AccuracyBar extends StatelessWidget {
  const AccuracyBar({super.key, required this.value, this.color, this.height = 4});
  final double value;

  /// 비우면 학교 색.
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height / 2),
          child: ColoredBox(
            color: AppColors.line,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.0, 1.0),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: color ?? SchoolLook.of(context).accent, borderRadius: BorderRadius.circular(height / 2))),
            ),
          ),
        ),
      );
}

class ResultMark extends StatelessWidget {
  const ResultMark({super.key, required this.correct, this.size = 26});
  final bool? correct;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = correct;
    final color = c == null ? AppColors.inkMuted : (c ? AppColors.correct : AppColors.wrong);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c == null ? AppColors.paperDeep : color.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(c == null ? Icons.remove_rounded : (c ? Icons.check_rounded : Icons.close_rounded),
          size: size * 0.6, color: color),
    );
  }
}

/// 푼 문제 표시: 맞힘은 초록 체크, 틀림은 빨강 X. 안 푼 문제([correct] 가 null)는 자리만 남긴다.
class SolvedMark extends StatelessWidget {
  const SolvedMark({super.key, required this.correct, this.size = 18});
  final bool? correct;
  final double size;

  /// 표시와 함께 쓰는 글자색. 안 풀었으면 null.
  static Color? colorOf(bool? correct) => correct == null ? null : (correct ? AppColors.correct : AppColors.wrong);

  @override
  Widget build(BuildContext context) {
    final c = correct;
    if (c == null) return SizedBox.square(dimension: size);
    return Icon(c ? Icons.check_rounded : Icons.close_rounded,
        size: size, color: colorOf(c), semanticLabel: c ? '맞음' : '틀림');
  }
}

/// Accent colour for accuracy values.
Color accuracyColor(double v) {
  if (v >= 0.8) return AppColors.correct;
  if (v >= 0.5) return AppColors.review;
  return AppColors.wrong;
}

String pct(double v) => '${(v * 100).round()}%';

/// 글 + 버튼 한 줄. 좁은 화면(폰 세로)에서는 버튼을 글 아래로 내려 글자가 잘리지 않게 한다.
class ActionRow extends StatelessWidget {
  const ActionRow({super.key, this.leading, required this.child, required this.actions, this.breakAt = 620, this.gap = 10});
  final Widget? leading;
  final Widget child;
  final List<Widget> actions;
  final double breakAt;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < breakAt;
      final head = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        if (leading != null) ...[leading!, SizedBox(width: gap + 2)],
        Expanded(child: child),
        if (!narrow)
          for (final a in actions) ...[SizedBox(width: gap), a],
      ]);
      if (!narrow) return head;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: gap, runSpacing: 8, children: actions),
        ],
      ]);
    });
  }
}
