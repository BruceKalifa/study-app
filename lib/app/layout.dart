import 'package:flutter/widgets.dart';

/// 화면 크기를 나누는 한 곳. 기기 이름이 아니라 지금 창의 크기로 정한다 (접고 펴거나 화면을 나눠 써도 바로 따라온다).
///
/// | 예 | 너비 × 높이 |
/// |---|---|
/// | 폰·접은 폴드 세로 | 369 × 905 |
/// | 폰·접은 폴드 가로 | 905 × 369 → [short] |
/// | 펼친 폴드 세로 / 가로 | 707 × 823 / 823 × 707 → [middle] |
/// | 태블릿 | 1480 × 924 → [wide] |
class AppLayout {
  const AppLayout(this.size);
  factory AppLayout.of(BuildContext context) => AppLayout(MediaQuery.sizeOf(context));
  final Size size;

  /// 폰 세로: 한 단.
  bool get narrow => size.width < 600;

  /// 펼친 폴드·작은 태블릿.
  bool get middle => size.width >= 600 && size.width < 1000;

  /// 태블릿 가로: 두 단.
  bool get wide => size.width >= 1000;

  /// 폰을 가로로 든 화면. 높이가 모자라니 세로로 쌓지 말고 옆에 놓는다.
  bool get short => size.height < 480 && size.width > size.height;

  /// 왼쪽 메뉴를 세로로 놓을 만한가 (아니면 아래 줄).
  bool get sideMenu => size.width >= 760;

  /// 필기 도구 바의 방향. 필기하는 화면은 모두 이것을 쓴다: 교재 쪽에서 문제로 넘어가도 바가 제자리에 있게.
  /// 폰 세로는 종이 아래 가로 한 줄, 그 밖(폰 가로·폴드·태블릿)은 오른쪽 끝 세로 한 줄.
  Axis get penTools => narrow && size.width <= size.height * 1.15 ? Axis.horizontal : Axis.vertical;

  /// 본문 좌우 여백.
  double get gutter => narrow ? 20 : (wide ? 56 : 32);

  /// 본문 위 여백.
  double get top => short ? 12 : (narrow ? 20 : 40);
}
