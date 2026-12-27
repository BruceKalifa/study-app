# 답칸 필기 모델 만들기

`assets/answer_model/model.bin` 을 만드는 코드. 앱은 이 폴더를 쓰지 않는다. 자료와 중간 파일은 저장소 밖 작업 폴더에 둔다.

```bash
# 파이썬: numpy, torch (그림 확인용 pillow)
python -I prepare.py --hwrt data.tar --pendigits p.zip --uji u.zip --out work/symbols.jsonl   # 받은 자료 → 기호별 획 (쓴 사람으로 나눔)
python sheet.py work/symbols.jsonl work/sheet.png                                             # 합성한 답을 눈으로 확인
python gen.py --symbols work/symbols.jsonl --split val   --out work/val   --shards 1  --answers 2500 --seed 77
python gen.py --symbols work/symbols.jsonl --split train --out work/train --shards 10 --answers 9000
python train.py --data work --out work/model.pt
python export.py --model work/model.pt --out ../../assets/answer_model/model.bin --parity ../../test/fixtures/answer_model_parity.json
python dump.py work/symbols.jsonl val 3000 work/val.jsonl
python evaluate.py work/model.pt work/val0                                                      # 기호 하나씩의 정확도
cd ../.. && dart run tools/answer_model/read_ink.dart work/val.jsonl                          # 앱과 같은 코드로 읽어 맞는 비율
```

- 규칙과 문턱은 `val` 로만 고친다. `test` 는 마지막에 한 번만 잰다.
- 그림 만드는 법은 `features.py` 와 `lib/services/answer_reader.dart` 의 `_Page` 가 같아야 한다 (`test/answer_reader_test.dart` 가 비교).
- 합성한 답의 성적은 실제 필기 성적이 아니다. 실제 필기는 `read_ink.dart` 에 앱의 획 JSON 과 정답을 넣어 잰다 (파일 앞머리의 설명).

자료 출처와 이용 조건: `assets/answer_model/README.md`
