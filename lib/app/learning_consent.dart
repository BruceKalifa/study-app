/// "AI 학습에 활용" 선택 동의의 문구. 가입 화면과 설정이 이것만 쓴다.
///
/// 법률 확인 전의 초안이다. 글을 고치면 [version] 을 올린다 — 서버가 학생마다 어느 판에 동의했는지 적어 둔다 (docs/learning-api.md).
/// 적은 대로 실제로 해야 한다: 모으는 것은 lib/services/learning.dart, 지우기는 server/learning.js, 이름을 빼는 것은 server/tools/export-learning.js.
abstract final class LearningConsent {
  static const int version = 1;

  static const title = 'AI 학습에 활용';

  /// 가입 화면의 한 줄. 필수 항목으로 보이지 않게 늘 (선택) 을 붙인다.
  static const signup = 'AI 학습에 활용 동의 (선택)';

  /// 설정의 스위치 아래 글.
  static const note = '손글씨 답 읽기와 문제 추천을 더 정확하게 만드는 데 써요';

  static const List<(String, String)> details = [
    ('무엇을', '과목·유형별 채점 기록(푼 문제, 맞았는지, 걸린 시간)과 답칸에 쓴 손글씨, 앱이 읽은 답, 고친 답이에요. 동의한 뒤에 푼 것만 쓰고, 풀이 공간의 필기는 쓰지 않아요.'),
    ('왜', '손글씨 답을 더 정확하게 읽고 문제를 더 잘 추천하도록 AI를 학습시키는 데 써요. 학습에 쓸 때는 이름·아이디·연락처를 빼요.'),
    ('얼마나', '동의를 거둘 때까지 보관해요. 거두면 모아 둔 손글씨와 답을 지워요. 이미 학습에 쓴 것은 되돌릴 수 없어요.'),
    ('안 하면', '동의하지 않아도 똑같이 쓸 수 있어요. 설정에서 언제든 켜고 끌 수 있어요.'),
  ];

  static const offTitle = 'AI 학습 활용을 끌까요?';
  static const offBody = '모아 둔 답칸 손글씨와 답을 서버와 이 기기에서 지우고, 채점 기록도 더는 학습에 쓰지 않아요. 내 풀이 기록과 필기는 그대로 남아요.';
}
