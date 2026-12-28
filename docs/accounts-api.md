# 계정 · 선생님-학생 연결 · 풀이 기록 · 1:1 질문 API

선생님 서버(`server/`)가 제공한다 (`server/accounts.js`, `server/questions.js`). 앱은 콘텐츠·커뮤니티 API와 같은 주소를 쓴다.
모든 응답은 JSON, 오류는 `{ "error": "한국어 메시지" }` + 400/401/403/404/409/413/429.

## 인증

가입·로그인 응답의 `token` 을 이후 요청에 `Authorization: Bearer <token>` 으로 보낸다.
토큰은 180일 동안 쓰이지 않으면 만료된다. 서버에는 토큰의 sha256 해시만, 비밀번호는 scrypt 해시(+salt)만 저장한다.

| 요청 | 본문 | 응답 |
|---|---|---|
| `POST /api/auth/signup` | `{ role: "student"\|"teacher", loginId, password, name, grades?, studentCode?, teacherCode?(선생님은 꼭), agreed? }` | `{ token, user, communityKey, counts, inviteCode? \| teachers? }` |
| `POST /api/auth/login` | `{ loginId, password }` | 위와 같음 |
| `POST /api/auth/logout` | – | `{ ok }` (이 토큰만 끊김) |
| `GET /api/me` | – | `{ user, communityKey, counts, inviteCode?, studentCount? \| teachers? }` |
| `POST /api/me` | `{ name?, grade? }` | `GET /api/me` 와 같음 |
| `POST /api/me/password` | `{ current, next }` | `{ ok }` (다른 기기의 로그인은 모두 끊김) |
| `POST /api/me/delete` | `{ password }` | `{ ok }`. 계정과 자료를 모두 바로 지운다 ([계정 삭제](#계정-삭제)) |
| `POST /api/me/learning` (학생) | `{ on, version }` | `GET /api/me` 와 같음. "AI 학습에 활용" 선택 동의 켜기·끄기 ([learning-api.md](learning-api.md)) |

> **선생님 가입은 승인제.** 서버 환경변수 `TEACHER_SIGNUP_CODE` 와 같은 `teacherCode` 를 내야 선생님 계정을 만들 수 있다 (틀리면 403, 환경변수를 안 정했으면 선생님 가입은 닫힘). 학생은 추천코드(`studentCode`) 없이도 학교나 과정을 고르면 가입된다 (맨 아래 [학생 가입 추천코드](#학생-가입-추천코드)). Render 대시보드 → Environment 에서 값을 넣는다.

- `loginId`: 영문 소문자·숫자로 시작하는 4~20자 (영문·숫자·`.`·`_`·`-`). 대소문자는 구분하지 않는다(소문자로 저장). 이미 있으면 409.
- `password`: 6~100자. `name`: 1~20자. `grades`(학생만): 위 값 중 여러 개를 함께 고를 수 있는 배열 (예: `["한양대","편입"]`, 첫 번째가 대표). 옛 앱은 `grade` 하나만 보내도 된다. 값: `대학생`, 학교 이름(`한양대`, `인하대` … — `server/http-util.js` 의 `UNIVERSITIES`), `취준`(인적성), `편입`, 예전 가입자용 `고1 고2 고3 N수`, 또는 빈 값. 응답의 `user.grade` 는 대표 학년, `user.grades` 는 전체다. 선생님 화면에는 `한양대 · 편입` 처럼 이어서 보인다.
- 로그인을 8번 틀리면 그 아이디는 10분 잠긴다(429). 가입은 IP 당 1시간 30번까지.
- `user`: `{ id, role, loginId, name, grade?(학생), createdAt }`
- `communityKey`: 커뮤니티·순위 API 의 `userId` 로 쓰는 본인 전용 키 (다른 사람에게는 보이지 않는다).
- `learning`(학생만): `{ on, version, at }` — "AI 학습에 활용" 선택 동의. 가입할 때 `learning: { on: true, version }` 을 보내면 켜진 채로 가입하고, 안 보내면 꺼져 있다. 이 필드가 없으면 옛 서버다: 앱은 스위치를 숨기고 아무것도 모으지 않는다.
- `agreed`: 가입할 때 동의한 이용약관·개인정보처리방침의 판(정수). 서버가 `{ version, at }` 으로 적어 둔다. 앱의 값은 `lib/services/legal.dart` 의 `kLegalVersion`.
- `counts`: `{ unreadQuestions, openQuestions }` — 학생은 "선생님이 답한 안 읽은 질문", 선생님은 "답을 기다리는 질문".
- 선생님: `inviteCode`(6자리, 0/O·1/I 없음), `studentCount`. 학생: `teachers: [{ id, name }]`.

## 선생님 ⇄ 학생 연결

학생이 선생님의 **초대 코드**를 입력해 연결한다. 한 학생이 여러 선생님(학원·과외)과 연결될 수 있다(최대 10명).
선생님은 **자기에게 연결된 학생의 기록만** 볼 수 있다.

| 요청 | 누가 | 응답 |
|---|---|---|
| `POST /api/student/teachers` `{ code }` | 학생 | `{ teacher: { id, name } }` (틀린 코드 404, 공백·하이픈·소문자 허용) |
| `DELETE /api/student/teachers/:teacherId` | 학생 | `{ ok }` |
| `POST /api/teacher/invite` | 선생님 | `{ inviteCode }` 새 코드 (예전 코드는 더 이상 안 됨, 이미 연결된 학생은 그대로) |
| `DELETE /api/teacher/students/:id` | 선생님 | `{ ok }` |

## 풀이 기록 (학생 → 서버)

`POST /api/student/sync` (학생) — 모두 선택 (여러 기기에서 합치는 필드는 [아래](#여러-기기에서-합치기)):

```json
{
  "attempts": [ { "id": "앱의 풀이 id", "pid": "emath1-ode-005~v12", "base": "emath1-ode-005", "sub": "emath1",
                  "unit": "1계 상미분방정식", "topic": "변수분리형", "ans": "2", "exp": "4", "ok": false, "ms": 41000,
                  "at": 1791100000000, "mode": "practice" } ],
  "learner": { "grade": "한양대", "goal": "학점 올리기", "workbooks": ["wb-emath1-01"], "examName": "중간고사", "examDate": 0, … },
  "wrongNote": ["emath1-ode-005"]
}
```

→ `{ ok, stored, total, syncedAt }`

- `attempts` 는 앱의 `Attempt.toJson()` 모양 그대로. 같은 `id` 는 한 번만 저장(다시 보내도 됨). 한 번에 2000개, 학생당 최근 30000개 보관.
  `at` 이 서버 시각보다 앞서면 지금으로 당긴다. `"v": 2` 는 공부시간을 저절로 재고 "복습할 날에 맞혀야 한 단계" 규칙을 쓰는 앱에서 푼 것이다.
- `learner`: 앱 학습 설정 전체(64KB 까지) — 새 기기에서 되살릴 때 쓴다. `grade` 가 있으면 계정 학년도 바뀐다.
- `wrongNote`: 지금 오답노트에 남아 있는 원래 문제 id 목록(복습으로 졸업한 것은 빠짐).

`GET /api/student/records` (학생) → `{ attempts, learner, wrongNote, syncedAt }` + 아래 `changes` 의 나머지 필드 — 새 기기에서 로그인했을 때 되살리기.

### 여러 기기에서 합치기

서버는 `server/record-sync.js`, 앱은 `lib/app/record_sync.dart`. 모두 `POST /api/student/sync` 의 선택 필드다.
`since` 를 보내지 않으면(옛 앱) 답은 위와 똑같다. 답에 `changes` 가 없으면(옛 서버) 앱은 풀이만 올리고, 나머지는 서버가 바뀔 때까지 기기에 남겨 둔다.

```json
{
  "since": 41, "era": "9f…",
  "reset": 1791100000000,
  "marks": [ { "id": "emath1-ode-005", "review": [0, 1791100000000, 1791100000000, 0, 0], "bm": [1, 1791100000000], "memo": ["부호 조심", 1791100000000] } ],
  "study": { "since": 1791000000000, "spans": [ [1791100000000, 1791103600000, "emath1", 1] ], "more": true }
}
```

→ 위의 답 + `changes`: 번호 `since` 뒤에 바뀐 것 (방금 보낸 것은 빼고)

```json
{ "changes": { "era": "9f…", "rev": 42, "reset": 0, "attempts": [ … ], "marks": [ … ],
               "study": { "since": 1791000000000, "spans": [ … ], "folded": 0, "days": { "2025-10-05": { "t": 3600000, "a": 1800000, "s": { "emath1": 5400000 } } } } } }
```

- **번호**: 바뀐 것마다 번호가 붙는다. 다음에는 `since=rev` 로 보낸다. `era`(기록 창고 이름표)가 다르거나 `since` 가 서버의 번호보다 크면
  `full: true` 와 함께 전부를 준다. 그러면 앱도 가진 것을 전부 다시 보낸다.
- **풀이**: `id` 로 합친다. 오답노트는 앱이 합친 기록에서 다시 셈하고, 그 결과를 `wrongNote` 로 보낸다.
- **`marks`**: 문제마다 손으로 정한 것. 저마다 나중 것이 이긴다.
  `review` = `[오답노트에 있나, 틀린 때 또는 졸업한 때, 여기까지의 풀이가 들어 있음, 복습 단계, 다음 복습]`. 이보다 나중 풀이는 앱이 이어서 센다.
  예전 앱이 저장해 둔 상태도 이 모양으로 한 번 올라온다. `bm` = `[켬, 때]`, `memo` = `[글, 때]`.
- **`study.spans`**: `[시작, 끝, 과목, 종류]`, 종류는 0 읽기 · 1 풀기 · 2 순공 타이머. 끝난 구간만 보낸다.
  시작·과목·종류가 같으면 같은 구간이고 긴 쪽이 남는다. 겹친 시간은 셈할 때 한 번만 센다.
  끝이 10분 넘게 미래인 것, 24시간 넘는 것, 거꾸로 된 것은 버린다. 나눠 보낼 때는 마지막 것만 빼고 `more: true`.
- **`study.since`**: 저절로 재기 시작한 때. 기기 가운데 가장 이른 때로 맞춘다. 그 전의 날은 예전 셈(타이머 + 문제에 적힌 시간)을 쓴다.
- **오래된 구간**: 366일 지난 날(또는 20,000개를 넘으면 오래된 날부터)은 `days` 의 합계로 줄이고 구간은 지운다.
  `t` 타이머, `a` 타이머와 겹치지 않은 앱 시간, `s` 과목별. `folded` 이전이 줄인 날이고, 줄인 날에 뒤늦게 온 구간은 더하지 않는다.
- **`reset`**: 기록 초기화. 그때까지의 풀이·`marks`·푼 시간(종류 1)·오답 목록을 서버에서 지우고, 다른 기기도 받아서 지운다.
  지운 것을 뒤늦게 올려도 받지 않는다. 읽은 시간과 순공 타이머, 학습 설정은 남는다. 선생님 화면에서도 지워진다.
- **한도**: 한 번에 `marks` 1000개 · `spans` 5000개(넘으면 400), 학생마다 문제 20,000개, 메모 2000자.
- 앱은 풀이·오답노트·공부 구간이 바뀌고 4초 뒤, 앱으로 돌아올 때, 켜 둔 동안 90초마다 맞춘다. 받아 가기만 하면 서버는 파일을 다시 쓰지 않는다.

## 선생님 화면

### `GET /api/teacher/students`

```json
{ "inviteCode": "K7Q2MX",
  "students": [ { "id": "u_…", "name": "오예진", "grade": "한양대", "joinedAt": 0, "syncedAt": 0, "lastActiveAt": 0,
                  "solved": 120, "correct": 88,
                  "today": { "solved": 12, "correct": 9, "timeMs": 900000 },
                  "week":  { "solved": 60, "correct": 41, "timeMs": 5400000 },
                  "wrongOpen": 7 } ] }
```

최근에 푼 학생이 위. `wrongOpen` = 오답노트에 남은 문제 수. 날짜는 한국 시간(`TZ_OFFSET_MIN`, 기본 540) 기준.

### `GET /api/teacher/students/:id`

```json
{ "student": { …위 요약… },
  "learner": { "grade", "goal", "workbooks": [], "examName", "examDate" },
  "wrong": [ { "baseId", "problemId": "마지막으로 틀린 문제(변형이면 변형 id)", "subjectId", "unit", "topic",
               "answer": "학생이 쓴 답", "expected": "정답", "wrongAt", "lastAt", "lastCorrect",
               "tries", "correct", "wrongs", "open": true } ],
  "bySubject": [ { "subjectId", "solved", "correct", "timeMs" } ],
  "byDay": [ { "day": "2026-10-05", "solved", "correct", "timeMs" } ],   // 최근 14일
  "recent": [ …최근 풀이 150개 (최신이 앞), attempts 와 같은 모양… ] }
```

`wrong` 은 한 번이라도 틀린 문제(변형·쌍둥이는 원래 문제로 묶음). 오답노트에 남은 것(`open`) 먼저, 최근에 틀린 순.
학생이 `wrongNote` 를 보낸 적 없으면 "마지막 풀이가 오답"이면 `open`.

## 1:1 질문

학생이 연결된 선생님에게 문제·풀이 사진과 함께 질문하고, 선생님이 글이나 **필기 그림**으로 답한다.

| 요청 | 누가 | 응답 |
|---|---|---|
| `POST /api/questions` `{ teacherId, problemId?, title?, body, image? }` | 학생 | `{ question }` |
| `GET /api/questions?status=open\|answered\|resolved\|all&student=` | 둘 다 | `{ questions: [요약] }` (최근 바뀐 순, 300개) |
| `GET /api/questions/:id` | 참여자 | `{ question }` + 읽음 표시 |
| `POST /api/questions/:id/messages` `{ body?, image? }` | 참여자 | `{ question }` |
| `POST /api/questions/:id/resolve` | 참여자 | `{ ok }` |
| `GET /api/questions/:id/images/:imageId` | 참여자 | 그림 (PNG/JPEG) |

- `image`: `data:image/png;base64,…` 또는 base64 (PNG·JPEG, 2.5MB 까지). 파일은 `DATA_DIR/question-images/` 에 저장.
- `body` 3000자까지, `title` 80자(없으면 "질문"). 내용과 그림이 둘 다 없으면 400. 연결 안 된 선생님에게 질문하면 403.
- 상태: 학생이 쓰면 `open`, 선생님이 답하면 `answered`, `resolve` 하면 `resolved`. 해결 뒤에도 메시지를 쓰면 다시 열린다.
- 연결을 끊어도 이미 주고받은 질문은 두 사람이 계속 볼 수 있다. 다른 사람에게는 404.
- 요약: `{ id, student: { id, name, grade }, teacher: { id, name }, problemId, title, preview, hasImage, status, createdAt, updatedAt, messageCount, lastFrom, unread }`
- `question` = 요약 + `messages: [ { id, from: "student"|"teacher", name, body, image: "/api/questions/…/images/…"|null, at, mine } ]`

## 교재 창고

선생님이 올린 교재(`.pulinote`, `tools/tex_book.py` 로 만든 파일)를 학생이 앱에서 받아 간다. **"모두에게 열기"(`open`)를 켠 교재는 로그인한 학생 누구나**(선생님과 연결 안 돼 있어도), 끈 교재는 지정한 연결 학생만.
교재 내용은 공개 저장소에 두지 않고 서버의 `DATA_DIR/books/` 에만 둔다. 로그인 없이는 목록도 파일도 받을 수 없다.

| 요청 | 누가 | 응답 |
|---|---|---|
| `POST /api/books?title=&open=1` (본문 = 파일 그대로) | 선생님 | `{ book, replaced }` |
| `GET /api/books` | 둘 다 | `{ books: [요약] }` (최근 올린 순) |
| `GET /api/books/:id` | 받을 수 있는 사람 | `{ book }` |
| `GET /api/books/:id/file` | 받을 수 있는 사람 | 올린 파일 그대로 (`application/gzip`) |
| `POST /api/books/:id` `{ title?, open?, students?[] }` | 올린 선생님 | `{ book }` |
| `DELETE /api/books/:id` | 올린 선생님 | `{ ok }` |

- 본문은 `.pulinote` 파일 그대로(`Content-Type: application/octet-stream`). 한 파일 40MB, 선생님 한 명당 400MB·200권까지.
- 올릴 때 서버가 파일을 풀어 `pulinote-bundle`/`pulinote-collection` 인지, 문항이 있는지 확인한다(아니면 400).
  같은 교재(안에 든 교재 id 묶음이 같은 것)를 다시 올리면 새로 만들지 않고 바꿔 끼운다(`replaced: true`).
- 누가 받을 수 있나: 올린 선생님 본인, 그리고 `open: true` 인 교재는 **로그인한 모든 학생**(연결 여부와 상관없이).
  `open: false` 인 교재는 그 선생님과 **연결된 학생** 중 `students` 에 지정된 학생만. 그 밖에는 목록에서 빠지고 파일도 404(있는지조차 알려주지 않는다).
- **요금제**(docs/billing-api.md): 공개한 교재는 학생에게 그 과목이 열려 있어야 파일을 받는다. 닫혀 있으면 목록에 `locked: true` 로 보이고 파일은 402 `subscription_needed`.
  과목(`subjects`)은 올릴 때 파일의 `courses[].subjectId`(없으면 `id`)에서 읽는다. 예전에 올린 교재는 서버를 켤 때 한 번 채운다.
  과목이 여러 개 섞인 교재는 **그 과목이 모두** 열려 있어야 하고, 과목을 알 수 없는 교재는 전 과목 이용자만 받는다. 한 과목 이용자에게 팔 교재는 과목마다 따로 올린다.
  선생님이 `students` 로 지정한 학생은 요금제와 상관없이 받는다.
- 요약: `{ id, title, titles: [묶음 안 교재 제목], bookIds, problems, subjects: [{ id, name }], locked, bytes, sha, at, teacher: { id, name } }`.
  `sha` 는 올린 파일의 지문 — 앱은 받아 둔 지문과 다를 때만 다시 받는다(선생님이 답안표를 고치면 바뀐다).
  올린 선생님에게만 `open`, `students`, `mine: true` 가 함께 온다.
- `students` 는 나와 연결된 학생만 남는다(남의 학생 id 는 조용히 버린다).
- **웹으로 올린다**: 서버의 `/books/` (교재 창고) 에 선생님 아이디로 들어가 `.pulinote` 를 끌어다 놓으면
  올라가고, 권마다 "모두에게 열기"를 끄고 받을 학생을 고를 수 있다. 앱은 올리지 않고 받기만 한다.
  브라우저로 눌러 보는 시험: `node tools/test-books-web.mjs <서버주소> <선생님아이디> <비밀번호> <학생아이디> <학생비밀번호> <교재1> <교재2>`.
- 앱은 **받기만 한다**(`AppState.syncBooks`). 로그인한 뒤·앱을 켤 때 서버에 있는 교재 중 이 기기에 없거나
  지문(`sha`)이 바뀐 것을 받는다. 선생님 태블릿도 똑같이 받기만 한다 — 올리는 곳은 웹 교재 창고(`/books/`)다.
  받은 파일은 `.pulinote` 가져오기와 똑같이 기기에 저장되고, 학생은 내 교재에 자동으로 담긴다.
  앱으로 돌아올 때도 다시 확인한다. 설정에는 교재 카드가 따로 없다 — 받는 건 전부 저절로 된다.
  서버 주소는 묻지 않는다 (`kDefaultServer`, lib/app/theme.dart).
- 하나 있는 예외: 선생님이 **답안표에서 정답을 고치면** 그 교재 한 권만 서버에 다시 올린다
  (`AppState._pushAnswers`). 서버 창고에 없던 교재는 올리지 않는다.

## 저장

`DATA_DIR/accounts.json`(계정·세션), `study.json`(학생별 기록), `questions.json`, `question-images/`.
`books.json` + `books/<id>.pulinote`(올린 교재 파일).
모두 임시 파일에 쓴 뒤 이름 바꾸기(원자적). 점검: `npm run test:accounts`, `npm run test:records`, `npm run test:books`.

## 계정 삭제

`POST /api/me/delete { password }` (로그인한 학생·선생님). 앱은 설정의 계정 아래, 앱이 없는 사람은 웹 `/delete-account` 를 쓴다(구글 플레이가 요구하는 주소).

- 비밀번호가 틀리면 403 `wrong_password`, 8번 틀리면 10분 429. 지우다 실패하면 503 `delete_failed` 이고 계정은 남는다 — 다시 부르면 이어서 지운다.
- 지우는 것: 필기, 풀이 기록, 학습용 답칸 손글씨, 1:1 질문과 그림, 커뮤니티 글·댓글·응원·신고·첨부, 순위, 버그 신고, 쓰지 않은 쿠폰, 선생님 연결, 모든 로그인.
- 올린 교재가 있는 선생님은 409 `has_books`. 교재를 먼저 지워야 한다.
- 남는 것: 결제 기록(이름·아이디 없이, 전자상거래법 5년), 쿠폰이나 무료 이용을 쓴 휴대폰 번호의 해시(1년), 백업을 정리하는 데 쓰는 `accounts.json` 의 `gone: [{ id, at }]`(90일).
- 새 저장소를 만들면 `accounts.addEraser` 에 지우는 함수를 꼭 등록하고 `tools/test-delete.js` 에 자료를 남기는 줄을 더한다. 이 시험이 저장 폴더 전체를 뒤져 흔적을 찾는다.

## 약관과 개인정보처리방침

`server/legal.js`. 웹 `/privacy` · `/terms` · `/support` · `/delete-account`, 앱용 `GET /api/legal/privacy|terms` → `{ title, text }`.

- 글은 `server/legal/*.txt`. 앱에도 같은 글이 `assets/legal/` 에 있다(인터넷이 없을 때). 고치면 둘 다 고친다 — `test/legal_test.dart` 가 확인한다. 뜻이 바뀌면 `kLegalVersion` 을 올린다.
- 운영자 이름·개인정보 보호책임자·연락처는 저장소에 적지 않는다. `DATA_DIR/legal.json` 에 `{ "operator", "officer", "contact", "publicBase" }`. 비어 있으면 서버가 로그로 알린다.
- **모으는 정보나 보관 기간을 바꾸면 처리방침도 함께 고친다.**

## 나중에 (실서비스)

- 클라우드 서버 + HTTPS (Render, `render.yaml`).
- 소셜 로그인(카카오·구글·애플), 비밀번호 찾기(휴대폰·이메일 인증), 선생님 계정 인증.

## 학생 가입 추천코드

추천코드는 **선택**이다. 비우면 고른 학교·과정으로 부류를 정한다(아무것도 안 고르면 400, 닫힌 과정이 섞이면 403). 코드를 적었으면 맞아야 하고, 코드는 한 부류의 학생만 가입시킨다 — 대학생(`univ`: 모든 학교), 한양대생(`hyu`), 취준생(`job`), 편입생(`transfer`).
고등학생(`high`)·N수생(`nsu`) 부류도 남아 있지만 **지금은 새 가입을 받지 않는다**(403). 이미 가입한 학생은 그대로 쓴다. 바꾸려면 환경변수 `CLOSED_COHORTS`(기본 `high,nsu`).
고른 학년·과정이 코드의 부류 밖이면 403. 받는 과정이 하나뿐인 코드(한양대·취준·편입)는 과정을 안 써도 자동으로 채운다. 대학생 코드는 학교를 골라야 한다.

- 처음 켤 때 대학생·한양대생·취준생·편입생 코드를 무작위로 만든다 (`UNIV-XXXXXX` · `HYU-XXXXXX` · `JOB-XXXXXX` · `TRANS-XXXXXX`, 서버 로그에도 한 번 찍힌다). `DATA_DIR/accounts.json` 에 저장.
- 고정하고 싶으면 환경변수 `STUDENT_SIGNUP_CODES="코드1:univ,코드2:hyu,코드3:job"` (코드:부류, 콤마로 여러 개). 시작할 때 목록에 넣고 켜 둔다.
- `POST /api/auth/signup` 에 `studentCode` 를 함께 보낸다. 대소문자·공백은 무시. 틀리면 403, 10분에 10번 넘게 틀리면 429.
- `POST /api/auth/signup-code {code}` — 맞는 코드인지 + 받는 부류 (`{cohort,label,grades}`). 가입 화면이 학년 칸을 좁히는 데 쓴다.
- 선생님: `GET /api/teacher/signup-codes` (목록·쓴 횟수) · `POST /api/teacher/signup-codes {cohort, code?}` (새 코드) · `POST …/:code {active}` (끄기·켜기) · `DELETE …/:code`. 웹 교재 창고(`/books/`) 맨 위에서 볼 수 있다.
- 가입한 학생 계정에는 쓴 코드(`signupCode`)와 부류(`cohort`)가 남는다. 코드를 지우거나 꺼도 이미 가입한 학생은 그대로다.
- 친구 초대 코드(docs/billing-api.md)도 이 칸에 쓸 수 있다. 대학생 과정으로 가입되고, 가입만으로는 초대 코드가 소모되지 않는다.
  초대장 하나로는 계정 3개까지만 가입한다. 넘으면 가입과 코드 확인 모두 403 `invite_full` "이미 여러 번 쓰인 초대장이에요".
- 선생님 가입은 예전처럼 `TEACHER_SIGNUP_CODE`.
