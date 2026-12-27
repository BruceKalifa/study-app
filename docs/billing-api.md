# 요금제 · 친구 초대권 · 관리자 설정 API

서버: `server/billing.js`(와 그 아래 모듈). 앱과 관리자 화면은 이 문서의 모양만 믿는다.
모든 시각은 epoch ms, 날짜는 서버 시간대(한국) `YYYY-MM-DD`. 오류는 `{ "error": "한국어 메시지", "code": "영문_코드" }`.
**가격과 스토어 상품 id 는 코드에 적지 않는다.** 화면에 보이는 가격은 스토어가 준 값만 쓴다. 서버 설정의 `refPrice` 는 관리자 참고용이다.

## 규칙
- 요금제 id: `single_monthly`(한 과목·월), `all_monthly`(전 과목·월), `all_semester`(전 과목·한 학기, 비갱신 1회 결제).
- **전체 무료(`freeForAll`)가 켜져 있으면** 모든 로그인 학생이 전 과목을 쓴다. 그동안 새 결제와 초대권 사용은 받지 않는다(돈이나 1회뿐인 무료 이용을 헛되이 쓰지 않게). 기본값은 **꺼짐**(가입 쿠폰이 이 자리를 대신한다). 급할 때 모두에게 열어 주는 스위치로만 남긴다.
- **가입 쿠폰(첫 한 달 무료)**: 모든 학생에게 계정당 평생 한 장. 새로 가입하면 저절로 들어오고, 이미 가입한 학생에게도 준다. 학생이 "쿠폰 쓰기"를 누른 때부터 `months` 개월(달력 기준) 전 과목을 쓴다. 누르기 전에는 기간이 줄지 않는다. 끝나도 결제하지 않고 구독 안내만 보여 준다.
  - 받을 수 있는 기간(`from`~`to`)과 쓸 수 있는 마지막 날(`useBy`)은 관리자 화면에서 정한다. 비어 있으면 제한 없음. 이미 쓴 쿠폰은 설정이 바뀌어도 그대로다.
  - 초대권의 무료 이용과는 별개다. 쿠폰을 써도 초대권을 쓸 수 있고, "이미 구독했던 사람"으로 치지 않는다. 쿠폰·초대권·구독이 겹치면 쿠폰이나 초대 이용권을 쓰기 전에 지금 이용 중임을 알리고 막는다(`already_active`). 기간을 헛되이 쓰지 않게 하려는 것이다.
  - `requirePhone` 이 켜져 있으면 휴대폰 인증을 해야 쓸 수 있고, 번호 하나에 한 번만 된다. 문자 업체가 준비되기 전이라 기본은 꺼짐.
- 과목 = 교재 묶음의 과목 id(`courses[].subjectId`). 과목 목록은 서버에 올라온 공개 교재에서 저절로 만든다. 앱이나 서버 코드에 과목을 적지 않는다.
- 한 과목 요금제: 처음에 과목을 고른다. 바꾸면 다음 결제일부터 적용한다.
- 초대권: `all_monthly` 는 결제(갱신 포함)가 확인될 때마다 `ticketsPerMonthlyPayment` 장, `all_semester` 는 살 때 `ticketsPerSemesterPurchase` 장, `single_monthly` 는 없음. 같은 결제를 두 번 알려도 한 번만 준다. 환불된 결제로 받은 초대권 중 아직 보내지 않은 것은 거둔다.
- 초대권 보낼 수 있는 기간: `semesterStart` 0시부터 `examDate` 의 `stopWeeksBefore` 주 전 날 끝까지. 날짜가 비어 있으면 닫힘. 이미 보낸 링크의 사용 기한도 같은 날까지.
- 무료 이용권: `passMonths` 개월, 과목 하나. 서버가 권한을 준다(스토어 무료 체험 아님). 끝나면 아무것도 결제하지 않고 앱이 구독 안내만 보여 준다.
- 무료 이용은 한 사람당 평생 한 번: 인증한 휴대폰 번호(원문은 저장하지 않고 서버 비밀값으로 만든 HMAC 만)와 계정 둘 다로 막는다. 초대한 본인(계정·번호)과 한 번이라도 결제했던 사람(계정·번호)은 못 쓴다.
- 보상: 초대받은 친구가 실제로 결제하면(시험 결제 제외) 초대한 사람에게 `rewardMonths` 개월. 친구 한 명당 한 번.
  - 월 구독자: 스토어 결제일 연장을 먼저 시도(`store_extend`). 안 되면 이용권으로 쌓는다(`credit`).
  - 한 학기권: 끝나는 날을 늘린다(`semester_extend`). 둘 다 아니면 `credit`.
  - `credit` 은 다른 권한이 모두 끝난 뒤 저절로 이어서 쓰인다(전 과목).
  - 친구가 환불하면 보상을 취소한다. 이미 미뤄진 스토어 결제일은 되돌릴 수 없으므로 빚으로 적어 두고 다음 보상에서 뺀다.
- 결제는 서버가 스토어에 직접 확인한 것만 인정한다. 결제에는 앱 계정 표시(`accountTag`)를 붙이고, 다른 계정의 결제는 거절한다.
- 선생님 계정, 그리고 선생님이 콕 집어 준(`students`) 교재는 요금제와 상관없이 지금처럼 본다.

## 학생 앱
### `GET /api/entitlement`
```json
{ "now": 0,
  "freeForAll": { "active": true, "until": null },
  "access": { "all": true, "subjects": [], "until": null, "offlineUntil": 0,
              "source": "free|subscription|semester|coupon|pass|credit|none" },
  "subscription": { "plan": "single_monthly", "status": "active|grace|canceled|expired", "autoRenew": true,
                    "endsAt": 0, "store": "google|apple", "subjectId": "calc2", "nextSubjectId": null, "needsSubject": false },
  "coupon": { "id": "", "status": "available|active|ended|expired", "months": 1, "useBy": null, "startedAt": 0, "endsAt": 0, "needsPhone": false },
  "pass": { "status": "active|ended", "subjectId": "calc2", "startedAt": 0, "endsAt": 0 },
  "credits": { "months": 0 },
  "phone": { "verified": false, "available": false },
  "canUseInvite": false, "canUseInviteReason": "free_for_all|used|subscribed|null",
  "subjects": [ { "id": "calc2", "name": "미분적분학2" } ] }
```
`subscription`, `coupon`, `pass` 는 없으면 `null`. `offlineUntil`: 인터넷 없이도 이 시각까지는 열어 둔다.

### 결제
- `GET /api/billing/plans` → `{ "open": false, "closedReason": "free_for_all|not_ready|null", "accountTag": "…", "plans": [ { "id": "all_monthly", "autoRenew": true, "allSubjects": true, "months": 1, "google": { "productId": "", "basePlanId": "" }, "apple": { "productId": "" } } ] }` (상품 id 가 빈 요금제는 뺀다)
- `POST /api/billing/purchase` `{ "store": "google|apple", "productId", "token", "subjectId?" }` → `GET /api/entitlement` 와 같은 모양. `token` 은 구글 purchaseToken / 애플 서명된 거래(JWS). 같은 결제를 다시 보내도 된다(구매 복원도 이것을 쓴다).
- `POST /api/billing/subject` `{ "subjectId" }` → entitlement
- 스토어 알림: `POST /api/billing/google/rtdn`, `POST /api/billing/apple/notifications` (환불·갱신·해지). 알림이 안 와도 되도록 서버가 끝날 때가 된 결제를 스스로 다시 확인한다.

### 쿠폰
- `POST /api/coupon/use` → `GET /api/entitlement` 와 같은 모양. 두 번 눌러도 한 번만 쓰인다. 거절 코드: `free_for_all`, `already_active`, `none`, `used`, `expired`, `phone_needed`.

### 휴대폰 인증
- `POST /api/phone/request` `{ "phone", "consent": true }` → `{ "ok": true, "ttlSec": 180 }`
- `POST /api/phone/verify` `{ "phone", "code" }` → `{ "verified": true }`
- 문자 업체가 설정돼 있지 않으면 503 `sms_off`. 번호·시간당 횟수를 제한한다.

### 초대권
- `GET /api/invites` →
```json
{ "window": { "open": true, "from": "2027-03-02", "to": "2027-03-23", "reason": "null|not_set|before|after|off" },
  "tickets": { "left": 2, "total": 3 },
  "invites": [ { "id": "", "code": "", "url": "", "status": "sent|using|ended|paid|refunded|expired", "sentAt": 0, "friend": "홍*동", "passEndsAt": 0 } ],
  "rewards": [ { "id": "", "kind": "store_extend|semester_extend|credit", "months": 1, "status": "pending|granted|revoked", "at": 0 } ],
  "shareText": "…" }
```
- `POST /api/invites` → `{ "invite": {…}, "tickets": {…} }` 초대권 한 장을 써서 링크를 만든다. `DELETE /api/invites/:id` 는 아직 안 쓰인 링크를 취소하고 초대권을 돌려준다.
- `GET /api/invites/code/:code` (로그인 불필요) → `{ "valid": true, "reason": null, "from": "홍*동", "months": 1 }`
- `POST /api/invites/redeem` `{ "code", "subjectId" }` → entitlement. 거절 코드: `free_for_all`, `phone_needed`, `used`, `subscribed`, `self`, `invalid`, `expired`.
- 초대 코드는 학생 가입 추천코드 칸에도 쓸 수 있다(대학생 과정). 가입에 쓴 것만으로는 소모되지 않는다.
- 링크 화면: `GET /i/:code` → `server/public/invite/index.html`. 앱 열기 주소는 `solvit://invite/<code>`.

## 교재
`GET /api/books` 는 권한이 없는 공개 교재도 `"locked": true` 로 알려 주고, 모든 교재에 `"subjects": [{id,name}]` 를 붙인다. 잠긴 교재의 파일 받기는 402 `subscription_needed`.

## 관리자
**선생님 로그인(Bearer)과 관리자 키(`X-Admin-Key`) 둘 다** 있어야 한다.
- `GET /api/admin/billing/config` → `{ "config": {…}, "updatedAt": 0 }`, `PUT` 은 바꿀 부분만 보내도 된다. 잘못된 값은 400 과 어느 칸인지(`field`).
```json
{ "freeForAll": { "enabled": false, "until": null },
  "signupCoupon": { "enabled": true, "months": 1, "from": null, "to": null, "useBy": null, "requirePhone": false },
  "invite": { "enabled": true, "ticketsPerMonthlyPayment": 1, "ticketsPerSemesterPurchase": 3, "passMonths": 1,
              "rewardMonths": 1, "semesterStart": null, "examDate": null, "stopWeeksBefore": 4, "shareText": "" },
  "semesterMonths": 4, "offlineGraceDays": 3,
  "products": { "single_monthly": { "googleProductId": "", "googleBasePlanId": "", "appleProductId": "", "refPrice": null },
                "all_monthly": {}, "all_semester": {} },
  "links": { "publicBase": "", "androidApp": "", "iosApp": "" } }
```
`freeForAll.until` 은 날짜(그날 끝까지). 바뀐 값은 앱 업데이트 없이 바로 적용되고, 누가 언제 무엇을 바꿨는지 기록한다. 이미 준 초대권·무료 이용권·보상은 바뀌지 않는다.
- `GET /api/admin/billing/metrics?month=2027-03` →
```json
{ "month": "2027-03", "now": 0,
  "subscribers": { "single_monthly": 0, "all_monthly": 0, "all_semester": 0, "total": 0 },
  "churn": { "activeAtStart": 0, "ended": 0, "rate": null, "byPlan": { "single_monthly": { "activeAtStart": 0, "ended": 0, "rate": null } } },
  "invites": { "sent": 0, "used": 0, "rate": null },
  "coupons": { "issued": 0, "used": 0, "paid": 0, "useRate": null, "paidRate": null },
  "passes": { "users": 0, "paid": 0, "rate": null },
  "months": [ { "month": "2027-02", "total": 0, "churn": null, "inviteRate": null, "paidRate": null } ] }
```
`passes` 는 초대권으로 무료 이용한 사람, `coupons` 는 가입 쿠폰(`useRate`=쓴 장수/받은 장수, `paidRate`=쿠폰을 쓴 사람 중 결제한 비율). 해지율 = 그 달 1일 0시에 이용 중이던 월 구독자 가운데 그 달에 끊긴 사람. 갱신이 없는 한 학기권은 해지율에서 뺀다. 나눌 수가 0이면 `null`(화면에는 "-"). 시험 결제는 숫자에 넣지 않는다.
- `GET /api/admin/billing/status` → `{ "google": { "ready": false, "missing": ["…"] }, "apple": {…}, "sms": {…} }` (비밀값은 절대 보내지 않는다)

## 비밀값
구글 서비스 계정 키, 애플 `.p8`, 문자 업체 키는 `DATA_DIR/billing-keys/` 에만 둔다. 저장소, 로그, 응답에 나오면 안 된다.

## 세부 확정 (서버 구현 기준)
위 내용과 다르면 이 절이 맞다.
- 설정 `PUT`: `updatedAt` 을 맨 바깥에 함께 보내면 비교하고, 다르면 409 `conflict` 와 지금 `config`·`updatedAt` 을 준다. 잘못된 값은 400 `bad_config`, `field` 는 `invite.passMonths` 같은 점 경로.
- 쿠폰: 개월 수는 받은 때 값으로 고정된다. 쿠폰을 끄면 새로 주는 것만 멈춘다. `useBy` 와 `requirePhone` 은 쓰는 때의 설정을 따른다.
- `GET /api/invites/code/:code`: `links: { androidApp, iosApp }` 를 함께 준다. 못 쓰는 코드의 `reason`: `invalid` `expired` `used` `canceled` `free_for_all` `off` `before` `not_set`. 기간이 지난 것은 `expired`.
- 보낸 링크의 사용 기한은 지금 설정의 마지막 날을 따른다. 무료 개월 수와 보상은 보낼 때 값 그대로.
- 거절 코드
  - 초대권 쓰기: `free_for_all` `phone_needed` `used` `subscribed` `self` `invalid` `expired` `already_active` `bad_subject`
  - 초대권 만들기: `window_closed` `no_tickets` `free_for_all`
  - 결제: `not_ready` `store_unavailable`(503) `other_account` `pending`(409) `unknown_product` `invalid_purchase`(400) `too_many`(429)
  - 휴대폰: `sms_off`(503) `consent_needed` `bad_phone` `bad_code` `code_expired` `too_many` `sms_failed`
  - 과목 고르기: `no_subscription` `bad_subject`
- 지표 비율은 모두 0~1 또는 `null`. `months[]` 에 `couponUseRate`, `couponPaidRate` 도 있다. 초대권·쿠폰은 그 달에 보낸(받은) 것 기준, `passes` 는 그 달에 시작한 사람 기준.
- 전체 무료 중에도 스토어가 확인한 이미 낸 결제는 버리지 않고 기록한다.
- 스토어에서 결제가 밀렸거나(hold) 일시 정지한 구독은 `expired` 로 보인다.
- 과목이 여러 개 섞인 교재는 그 과목이 모두 열려야 받는다. 과목을 모르는 교재는 전 과목 이용자만 받는다.
- 초대권을 보내는 사람도 한 번은 휴대폰 인증을 한다. `POST /api/invites` 는 `phone_needed`(403)를 줄 수 있다. 만들기와 취소가 잦으면 `too_many`(429).
- 초대장 하나로 가입할 수 있는 계정은 3개까지. 넘으면 가입과 코드 확인 모두 403 `invite_full`.
- `GET /api/admin/billing/status` 는 `warnings: ["…"]` 를 함께 준다 (프록시 설정 누락 등).
- 저장이 막히면 GET 말고 모든 요청이 503 `save_failed` 가 될 수 있다. 결제 확인도 그러니 앱은 거래를 끝내지 말고 다시 보낸다.
- 스토어가 답하지 않으면 자동 갱신 구독은 사흘까지 열어 둔다.
