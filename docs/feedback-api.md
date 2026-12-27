# 버그·불편 신고 API

학생·선생님이 앱에서 불편한 점을 보내고 답장을 받는다. 서버는 `server/feedback.js`, 앱은 `lib/services/feedback.dart`(보관·보내기)·`lib/services/error_log.dart`(오류 기록)·`lib/screens/feedback_screen.dart`(화면), 관리 화면은 `/admin/feedback/`.
모든 요청에 `Authorization: Bearer <token>` 이 필요하다. 오류는 `{ "error": "한국어 메시지", "code": "…" }`.

## 앱에서 저절로 붙는 것

| 이름 | 무엇 |
|---|---|
| `info.version` · `build` | 앱 버전 |
| `info.device` | 안드로이드 버전 글(`Platform.operatingSystemVersion`). 기기 모델 이름은 새 패키지 없이는 얻을 수 없다 |
| `info.size` | 화면 크기와 배율 |
| `info.where` · `problemId` | 보던 화면, 문제 번호 |
| `errors` | 이 기기의 이 프로필에서 2주 안에 난 오류 (새것부터 10개). 보내기 전에 뺄 수 있다 |
| `at` | 쓴 시각 |

필기·답·이름·전화번호는 붙이지 않는다. 화면 사진은 켠 사람만 붙이고, 사진에는 보이는 것이 그대로 나온다고 화면에 적는다.
무엇을 더 보내게 되면 `FeedbackInfo` 의 `lines`(화면에 보이는 목록)와 `toJson` 을 함께 고친다.

오류 글은 **안전하다고 아는 종류만** 남긴다. 형식 오류·인자 오류·서버 오류처럼 쓰던 글이 섞이는 것은 종류 이름만 적고, 나머지도 따옴표 안의 글, 숫자, 한글, 주소, 메일, 전화번호, 긴 번호, 계정의 이름·아이디를 지운다. 스택은 `package:`·`dart:` 자리만 열두 줄. 기기에는 30개까지 둔다.

## `POST /api/feedback`

```json
{ "id": "r_mb3k…", "kind": "broken", "text": "…", "at": 1798300000000,
  "photo": "<PNG/JPEG base64>",
  "info": { "version": "0.1 (빌드 120)", "build": 120, "device": "안드로이드 …", "size": "369×905, 2.6배", "where": "문제 풀기", "problemId": "…" },
  "errors": [ { "id": "e_…", "message": "…", "stack": "#0 …\n#1 …", "where": "홈", "version": "…", "build": 120, "n": 3, "at": 1798300000000 } ] }
```

- `id` 는 앱이 정한다(영문·숫자·`_-` 8~60자). 같은 사람이 같은 id 로 다시 보내면 새로 만들지 않고 `again: true` 와 전에 받은 것을 돌려준다. 디스크에 적은 뒤에만 200 을 준다.
- `kind`: `broken` 안 돼요 · `annoying` 불편해요 · `wish` 이랬으면 좋겠어요 · `book` 교재 내용이 틀려요
- 답: `{ "ok": true, "report": { "id", "kind", "text", "status", "at", "updatedAt", "photo", "replies": [ { "text", "at" } ] } }`. 사진 자리가 없으면 글만 받고 `photoDropped: true`.

| 제한 | 값 |
|---|---|
| 글 | 2000자 |
| 사진 | 2.5MB, PNG·JPEG (앞부분 바이트로 확인) |
| 한 사람 | 한 시간 20건, 모두 200건, 사진 30MB |
| 전체 | 5000건, 사진 500MB (`FEEDBACK_MAX_MB`) |
| 오류 | 신고 하나에 20개, 서로 다른 오류 1000가지 |

건수가 차면 `done` 가운데 오래된 것부터 비우고, 그런 것이 없으면 429 `full`.
400(내용이 잘못됨)과 413(너무 큼)은 다시 보내도 안 된다. 앱은 그 밖의 실패(401·429 `too_many`·503·끊김)만 두었다가 다시 보낸다.

## `GET /api/feedback`

내가 보낸 신고 전부, 새것부터: `{ "reports": [ … ] }`. `status`: `open` 접수 · `fixing` 고치는 중 · `done` 고쳤어요.

## `POST /api/feedback/errors`

`{ "info": …, "errors": [ … 40개까지 ] }` → `{ "ok": true, "stored": 2 }`. 한 시간 30번.
앱은 설정의 "오류 기록 자동으로 보내기"(**기본 꺼짐**)를 켠 사람의, 켠 뒤에 난 오류만 보낸다.

`n` 은 그 기기에서 지금까지 난 횟수다. 서버는 늘어난 만큼만 세므로 다시 보내도 두 번 세지 않는다.
숫자를 뺀 글과 맨 위 세 자리(줄 번호 제외)가 같으면 한 묶음이다. `done` 으로 표시한 뒤 더 새 빌드에서 또 나면 `open` 으로 돌아가고 `again` 이 붙는다.

## 관리자

선생님 로그인 + 관리자 키(`x-admin-key`). **키 없이 선생님 로그인만 하면 두 목록 읽기만** 되고, 보낸 사람 이름과 사진은 오지 않는다(같은 사람인지 보는 짧은 표 `who` 만).

| 요청 | 무엇 |
|---|---|
| `GET /api/admin/feedback?status=&kind=&version=&where=&q=&sort=new\|many&skip=&limit=` | 신고. `many` 는 같은 화면·같은 종류가 많은 것부터 |
| `GET /api/admin/feedback/errors?status=&version=&where=&q=&sort=many\|new&skip=&limit=` | 오류 묶음: 횟수, 사람 수, 처음·마지막, 버전, 화면 |
| `GET /api/admin/feedback/:id/photo` | 사진 |
| `POST /api/admin/feedback/:id` `{ status?, reply? }` | 상태 바꾸기, 답장 |
| `POST /api/admin/feedback/errors/:key` `{ status }` | 오류 상태 |
| `DELETE /api/admin/feedback/:id` · `/errors/:key` | 지우기 (되돌릴 수 없다) |

사용자가 쓴 글은 관리 화면에서 `textContent` 로만 넣고, CSP 로 글 속의 스크립트도 막는다.

## 저장

`DATA_DIR/feedback/feedback.json`(+ `.bak`), 사진은 `feedback/photos/`. 이름은 저장하지 않고 볼 때 계정에서 찾는다.
계정을 지우는 기능을 만들 때 `feedbackApi.removeUser(userId)` 를 부르면 그 사람의 신고·사진·오류 표시가 지워진다.

시험: `npm run test:feedback`, 화면은 `node tools/test-feedback-web.mjs`(크롬 필요), 앱은 `flutter test test/feedback_test.dart`.
