# 결제 · 문자 준비하기

서버의 `DATA_DIR/billing-keys/` 폴더에 아래 파일을 넣고 서버를 다시 켠다. 저장소, 채팅, 이슈에는 올리지 않는다.
무엇이 빠졌는지는 운영 화면(`/admin/business/`)의 "준비 상태"에 나온다. 키가 없는 스토어의 결제는 닫혀 있고, 가입 쿠폰은 키 없이도 된다.

| 파일 | 내용 |
|---|---|
| `server-secret.txt` | 서버가 처음 켤 때 스스로 만든다. **`billing.json` 과 함께 백업한다.** 잃으면 휴대폰 "한 번만" 기록과 결제 주인 확인이 어긋나므로 서버는 새로 만들지 않고 결제와 인증을 닫아 둔다 |
| `google-service-account.json` | 구글 클라우드에서 받은 서비스 계정 키 파일 그대로 |
| `google.json` | `{ "packageName": "", "rtdnAudience": "", "rtdnServiceAccount": "" }` |
| `apple.p8` | App Store Connect 의 앱 내 구입 키 파일 그대로 |
| `apple.json` | `{ "keyId": "", "issuerId": "", "bundleId": "", "appAppleId": "" }` |
| `sms.json` | `{ "provider": "", … }` 업체를 정하면 `server/billing/sms.js` 에 연결 코드를 넣는다 |

## 구글
1. Play Console 에 앱과 판매자 계정을 만들고 상품을 등록한다: 월 구독 2개(기본 요금제는 월 자동 갱신), 한 학기권은 구독이 아닌 일회성 상품 1개.
2. 구글 클라우드 프로젝트에서 Google Play Android Developer API 를 켜고 서비스 계정과 키(JSON)를 만든다.
3. Play Console → 사용자 및 권한에서 그 서비스 계정에 재무 데이터 보기와 주문·구독 관리 권한을 준다. 이 권한이 없으면 실제로 낸 돈을 확인하지 못해 초대권을 주지 않는다.
4. 실시간 개발자 알림: Pub/Sub 주제를 만들고 `google-play-developer-notifications@system.gserviceaccount.com` 에 게시 권한을 준 뒤 Play Console 에 주제 이름을 적는다.
   푸시 구독 주소는 `https://<서버>/api/billing/google/rtdn`, 인증을 켜고 고른 서비스 계정을 `rtdnServiceAccount`, 대상(audience)을 `rtdnAudience` 에 적는다.
5. 라이선스 테스터를 등록해 시험 결제를 해 본다. 시험 결제는 이용은 되지만 숫자·초대권·보상에는 들어가지 않는다.

## 애플
1. App Store Connect 에 앱을 만들고 유료 앱 계약을 맺은 뒤 상품을 등록한다: 자동 갱신 구독 2개(같은 구독 그룹), 한 학기권은 비갱신 구독 1개.
2. 사용자 및 액세스 → 통합 → 앱 내 구입에서 키를 만들어 `.p8` 파일(한 번만 받을 수 있다)과 키 ID, Issuer ID 를 적는다. `appAppleId` 는 앱 정보의 숫자 Apple ID.
3. 앱 정보의 App Store 서버 알림(버전 2) 주소에 운영·시험 모두 `https://<서버>/api/billing/apple/notifications` 를 적는다.

## 인터넷에 열 때 (Tailscale Funnel 또는 Cloudflare Tunnel)
서버는 `HOST=127.0.0.1` 로 켜서 통로로만 들어오게 하고, 환경변수 `TRUST_PROXY` 에 쓰는 통로를 적는다: `tailscale` 또는 `cloudflare`.
빠뜨리거나 다르게 적으면 모든 접속자를 한 사람으로 세어 횟수 제한에 함께 걸린다. 그때는 서버 로그와 운영 화면 준비 상태에 알림이 나온다.
접속자 주소는 이 컴퓨터에서 온 접속일 때만 그 통로의 머리말(`X-Forwarded-For`, `CF-Connecting-IP`)에서 읽는다.
Tailscale: `tailscale funnel --bg --https=8443 http://127.0.0.1:<포트>` (쓸 수 있는 번호는 443, 8443, 10000). 닫을 때는 `tailscale funnel --https=8443 off`.

## 백업과 되살리기
`DATA_DIR` 폴더를 통째로 백업한다. 요금제에 필요한 것은 네 가지이고 **같은 때의 것끼리** 되살린다.

| 파일 | 내용 |
|---|---|
| `billing.json` | 지금 상태(결제, 쿠폰, 초대권, 설정). 이용 권한은 이것으로 정한다 |
| `billing.json.bak` | 직전 정상본. 저장할 때마다 서버가 남긴다 |
| `billing-ledger.jsonl` | 왜 바뀌었는지 적는 원장. 뒤에 붙이기만 한다. 운영 화면의 숫자는 여기서 나온다 |
| `billing-keys/server-secret.txt` | 서버 비밀값 |

- 파일이 깨졌으면 서버가 `.bak` 으로 되살리고 깨진 파일은 `.broken-<시각>` 으로 남긴다. `.bak` 도 못 쓰면 켜지지 않는다. `accounts.json` 등 다른 자료도 같다.
- 다른 프로그램이 파일을 잡고 있으면 몇 초 기다려 보고, 그래도 안 되면 켜지지 않는다. 잡고 있는 프로그램을 닫고 다시 켠다.
- `billing.json` 과 `.bak` 이 둘 다 없는데 `server-secret.txt` 나 `billing-ledger.jsonl` 이 있으면 켜지지 않는다. 기록을 잃은 채 새로 시작하면 쿠폰이 다시 나가고 결제가 사라지기 때문이다.
- 상태와 원장이 어긋나면 상태를 기준으로 맞춘다. 원장에 빠진 줄은 붙이고, `.bak` 으로 되살려 원장이 앞서 있으면 그 구간을 `rollback` 줄로 적어 숫자에서 뺀다. 원장을 잃었으면 `gap` 줄을 적고 계속한다.
- 저장이 막히면(디스크 가득 참 등) 이미 받은 변경은 저장될 때까지 다시 시도하고, 그동안 새 변경은 503 `save_failed` 로 거절한다. 읽기는 된다.

**일부러 새로 시작하려면** 서버를 끄고 `billing.json`, `billing.json.bak`, `billing-ledger.jsonl`, `billing-keys/server-secret.txt` 를 다른 폴더로 옮긴 뒤 켠다. 모든 결제·쿠폰·초대권 기록이 없어지고 학생마다 쿠폰이 다시 나간다.

## 막지 못하는 것
- 초대장은 휴대폰 인증을 한 사람끼리만 주고받고, 같은 번호면 보상하지 않는다. 하지만 **결제만 하고 휴대폰 인증을 하지 않은 사람**이 새 계정을 만들어 처음으로 번호를 인증하면, 서버는 예전에 구독한 사람인지 알 수 없다. 번호를 두 개 가진 사람도 막지 못한다.
- 가입 쿠폰은 계정마다 한 장이다. 한 사람이 여러 계정으로 받는 것을 막으려면 운영 화면에서 쿠폰에 휴대폰 인증을 요구한다(문자 업체 연결이 먼저 필요하다).

## 마지막으로
운영 화면의 설정에 상품 id 와 앱 받는 주소, 초대 링크 주소(https), 개강일과 시험 날짜를 넣는다. 가격은 스토어가 정한 것만 쓰므로 서버에 적지 않아도 된다.
