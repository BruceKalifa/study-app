# 답칸 필기 읽기 모델 (`model.bin`)

답칸에 쓴 획(좌표)을 숫자 · `+ − ± = / . , ( )` · √ · π · i · j · 영문자(e x y t n r a c g h l o p s z) ·
θ ω λ μ α β φ 로 읽는 작은 신경망입니다. ln · sin 같은 함수 이름, × 와 C, 첨자(c₁)는 글자의 자리와 크기로 알아봅니다.
태블릿 안에서만 돌고, 필기를 밖으로 보내지 않습니다. 읽는 코드는 `lib/services/answer_reader.dart`,
학습 코드는 `tools/answer_model/` 에 있습니다. 자료 자체는 이 저장소에 넣지 않았습니다.

## 학습에 쓴 공개 자료와 이용 조건

| 자료 | 만든 사람 | 이용 조건 | 쓴 것 |
| --- | --- | --- | --- |
| [HWRT database of handwritten symbols](https://doi.org/10.5281/zenodo.50022) | Martin Thoma | [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) | 숫자, 수학 기호, 문자, "기호 아님" 예 |
| [Pen-Based Recognition of Handwritten Digits](https://doi.org/10.24432/C5MG6K) (UCI) | E. Alpaydin, F. Alimoglu | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | 숫자 |
| [UJI Pen Characters (Version 2)](https://doi.org/10.24432/C5FG8S) (UCI) | F. Prat, M. Castro, D. Llorens, A. Marzal, J. Vilar | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | 숫자, 문자, 괄호, 쉼표, 점 |

자료를 바꾼 점: 필요한 기호만 골라 크기를 맞추고, ± 를 + 와 − 로 나눠 쓰고, 기호들을 붙여 답 모양으로 합성하면서
기울기 · 크기 · 간격 · 떨림을 바꿨습니다. 바꾸는 방법 전체가 `tools/answer_model/prepare.py` 와 `synth.py` 에 있습니다.

앱 화면이나 도움말에 넣을 표시 문구:

> 답 필기 인식에 다음 공개 자료를 썼습니다: HWRT database (Martin Thoma, ODbL 1.0), Pen-Based Digits (Alpaydin · Alimoglu, CC BY 4.0), UJI Pen Characters v2 (Prat 외, CC BY 4.0). 자료는 골라서 변형했습니다.

## 성적 (2026-12-28, 학습에 없던 사람의 기호로 합성한 답)

첫 후보 / 세 후보 안에 정답이 있는 비율(%). 앞 모델과 같은 표본으로 쟀습니다.

| 종류 (300개씩) | 앞 모델 | 지금 |
| --- | --- | --- |
| 허수 | 80.3 / 85.3 | 94.3 / 97.0 |
| 복소수 | 94.0 / 97.0 | 95.3 / 97.7 |
| 분수 | 96.7 / 99.7 | 97.0 / 99.7 |
| 루트 | 96.3 / 100 | 98.0 / 100 |
| 지수 · e | 87.0 / 91.3 | 95.3 / 97.3 |
| 함수 (ln sin …) | 읽지 않음 | 89.7 / 93.0 |
| 그리스 문자 | 읽지 않음 | 90.7 / 96.7 |
| ×10ⁿ | 읽지 않음 | 95.7 / 97.3 |
| 문자가 든 식 | 12.0 / 12.7 | 85.3 / 91.0 |
| 정수 · 음수 · 소수 | 99.0 · 98.3 · 98.3 | 99.3 · 99.0 · 98.3 |

앞 모델의 시험 표본(4,000개)에서는 96.7 / 98.9 → 97.7 / 99.3 입니다.
**합성한 답의 성적이고 실제 필기 성적이 아닙니다.** 답의 배치(간격 · 분수 · 지수)는 학습 때와 같은 방법으로 만들었습니다.
HWRT 자료의 사용자 한 명(번호 16925)이 자료의 92%라 여러 사람이 섞였는지 알 수 없어, 그 자료는 시험에 쓰지 않았습니다.

읽지 못하는 것: 기호를 이어서 한 획으로 쓴 것, 4획 이상으로 쓴 기호, 30획이 넘는 답, ∞ · 부등호 · 대괄호 · 중괄호 · 절댓값 · 행렬,
ε · Δ 와 표에 없는 문자(k T A 등), sin(x) 처럼 함수 안에 문자가 든 식, 한글.
