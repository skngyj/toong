# 퉁 (Toong)

친구들과 쓴 비용을 각자의 메뉴에 맞게 나누고, 여러 결제자의 금액을 상계하는 Flutter 앱입니다. 1~4주차 목표(수동 입력 정산, 방 코드·링크 입장, 방 보관 규칙, 영수증 인식, 잔돈 추첨, 개인 가계부와 월 예산 알림, 송금 관리, 계좌 복사·송금 앱 열기, 정기 구독 정산)를 구현했고, 5주차에는 실기기 피드백을 반영하고 있습니다. 주차별 목표는 [기획서](docs/product-plan.md) 14장에 있습니다.

현재 포함된 흐름: 방 생성·코드 입장, 방 링크·QR 입장과 공유, 참여 중인 방 목록과 방 나가기, 메뉴와 비용 수동 입력, 항목 나누기(몇 인분), 항목별 부담자 선택, 잔돈 부담자 지정·추첨·골든벨, 최종 송금 안내, 참여자의 정산 복제, 방 자동 삭제(30일)와 삭제 전 알림·얼리기(입력 잠금), 정산 완료와 기기 저장 기록, 방장의 방 삭제와 인원 추가·빼기, 같은 이름 이어받기, 송금 완료 체크, 계좌 등록과 송금 앱 열기, 정산 영수증 이미지 저장, 정산 기록·송금 안내 공유, 영수증 사진 인식(Gemini), 개인 가계부와 월 예산 알림, 정기 구독 정산. 앱 내 송금 기능은 없습니다.

## 방 보관 규칙

서버 저장은 최소로 합니다. 방은 정산이 진행되는 동안만 서버에 있고, 완료된 정산 기록은 각자의 기기에만 남습니다. 자세한 정책은 [기획서](docs/product-plan.md) 6.1·6.8절을 따릅니다.

| 기능 | 내용 |
| --- | --- |
| 자동 삭제 | 정산을 완료하지 않은 방은 마지막 입력 후 30일 동안 입력이 없으면 삭제. 열어 보기만 하는 것은 입력이 아님 |
| 삭제 전 알림 | 지워지기 3일 전과 하루 전에 기기 알림(서버·Firebase 없이 기기에서 예약). 밤에는 울리지 않게 9시~21시로 옮김. 알림을 누르면 그 방이 열림. 입력이 생기면 시각을 다시 맞추고, 완료·삭제·나간 방은 알림을 지움. 알림이 꺼져 있으면 처음 방을 열 때 한 번 설명하고 권한을 물음. 거절하면 방 화면에 `알림 켜기`가 남음 |
| 방 얼리기 | 방장이 얼리면 녹일 때까지 누구도 지출을 넣거나 고칠 수 없고 새 참여자도 못 들어옴. 정산 결과와 송금 완료 표시는 그대로 볼 수 있음. 얼리기·녹이기도 입력으로 쳐서 30일을 다시 셈. 얼릴 수 있는 방 수 제한 없음 |
| 정산 완료 | 방장이 완료하면 수정이 막히고 12시간 뒤 방 삭제. 다른 참여자 화면에도 3초 안에 영수증이 나오고, 정산 기록과 내 부담액(가계부)이 각자 기기에 저장 |
| 방 코드 | 만든 뒤 1시간 동안만 새 참여자가 쓸 수 있음. 방장이 새 코드를 만들면 이전 코드는 바로 막힘 |
| 방 공유 | 방 화면의 `공유`로 카톡 등에 방 이름·코드·웹 링크(`https://skngyj.github.io/toong/?c=방코드`)가 든 초대 글을 보냄. 입장 QR도 같은 링크 |
| 웹 링크 | 링크를 누르면 초대 페이지(`site/`, GitHub Pages)가 열림. `퉁 앱에서 열기`로 앱(`toong://join/방코드`)을 열어 닉네임만 입력해 입장. 앱이 없으면 방 코드와 Android APK 받기 안내를 보여줌 |
| 같은 이름 이어받기 | 방장이 앱 없이 추가한 사람과 같은 이름으로 들어오면 `이어받기 / 새로 참여`를 물음. 이어받으면 지출·송금 표시·계좌가 그대로 이어짐 |
| 방 나가기 | 참여자는 방 목록·방 화면에서 나갈 수 있음(방장은 방 삭제). 지출에 들어간 사람은 정산이 깨지지 않게 이름이 남고, 같은 이름으로 다시 들어오면 이어받을 수 있음 |

## 웹 시연판

발표 시연에서 두 번째 참여자로 쓰는 브라우저용 퉁입니다. 정식 앱은 Android이고, 웹은 시연용입니다.

| 기능 | 내용 |
| --- | --- |
| 주소 | 초대 페이지 옆의 `/app/` (예: `https://skngyj.github.io/toong/app/`). 초대 페이지의 `웹에서 참여하기 (시연판)` 또는 `/app/?c=방코드`로 바로 입장 화면이 열림 |
| 되는 것 | 방 만들기·입장, 지출 입력(영수증 사진 고르기 포함), 정산 결과, 송금 완료 체크, 정산 완료와 영수증. 웹에서 한 일도 휴대폰에 푸시 알림이 감 |
| 안 되는 것 | 알림 받기(푸시·삭제 전 알림·구독 알림), 영수증 이미지 저장, QR 스캔(방 코드를 직접 입력) |
| 여러 명 | 같은 브라우저의 탭은 같은 사람. 다른 사람으로 들어가려면 시크릿 창을 씀 |
| 화면 | 넓은 화면에서도 휴대폰 폭으로 가운데에 보임 |

웹 링크 페이지와 웹 시연판은 main에 `site/`·`web/`·`lib/`가 바뀌면 자동으로 올라갑니다(서버 정보는 APK와 같은 저장소 Secrets를 씀). 처음 한 번 저장소 Settings > Pages > Source를 `GitHub Actions`로 바꿔야 합니다.

## 정산 입력

| 기능 | 내용 |
| --- | --- |
| 지출 입력 | 결제자는 입력하는 사람으로 시작. 방장이 허용하면 참여자도 지출을 넣고 자기가 넣은 지출만 고침 |
| 항목 나누기 | 항목의 `나누기` → 전체 수량(이름의 ×7·7개·7인분에서 읽음)과 따로 나눌 수량 → "치킨 ×4", "치킨 ×3" 두 항목. 금액은 수량 비율(합 그대로), 먹은 사람은 항목마다 고름 |
| 영수증 인식 | 사진을 찍거나 고르면 메뉴·금액·할인을 채움. 총액을 못 읽으면 "결제 금액 총액이 ○원이 맞습니까?"를 물음 |
| 잔돈 | 나누어떨어지지 않는 잔돈은 방장이 부담자를 정하거나 돌림판으로 추첨. `골든벨`을 울리면 한 사람이 방의 모든 잔돈을 냄 |
| 지출 삭제 | 지출 화면 오른쪽 위 휴지통 → 확인하면 그 지출과 항목, 정해 둔 잔돈 부담자가 함께 지워짐. 방장은 모든 지출, 참여자는 자기가 넣은 지출만. 얼린 방·완료한 방에서는 못 지움 |
| 빈 칸 안내 | 저장할 때 빈 칸·잘못된 칸이 있으면 그 칸으로 화면을 옮기고 커서를 둠 |

## 부가 금전 기능

정산 뒤의 돈 관리까지 이어가는 기능입니다. 계좌를 빼면 모두 각자 기기에만 저장합니다. 자세한 내용은 [기획서](docs/product-plan.md) 6.9절에 있습니다.

| 기능 | 내용 | 상태 |
| --- | --- | --- |
| 개인 가계부 | 시작 화면의 `내 가계부`. 정산 완료 시 내 부담액을 지출 한 건당 한 줄로 자동 기록, 직접 기록, 월별·분류별 합계 | 3주차 완료 |
| 월 예산 알림 | 이번 달 사용액이 예산의 80%·100%를 넘으면 알림 | 3주차 완료 |
| 송금 관리 | 송금마다 `송금 완료` 체크. 보내는 사람·받는 사람·방장이 표시하고 모두에게 똑같이 보임 | 4주차 완료 |
| 계좌 복사·송금 앱 열기 | 받을 사람의 계좌(은행 가나다순, 증권사 10곳 따로)를 등록해 두면 보내는 사람이 계좌·금액을 복사하고 송금 앱을 바로 엶. 은행 로고 표시. 앱 안에서 송금하지는 않음 | 4주차 완료 |
| 정기 구독 정산 | 넷플릭스 같은 공유 구독을 등록. 사람마다 합류한 날과 마지막 달을 정하고, 받을 날·보낼 날 알림과 못 받은 돈 모아보기 | 4주차 완료 |
| 정산 공유 | 정산 결과 화면의 `송금 안내 공유`로 누가 누구에게 얼마, 받는 계좌를 글로 보냄. 완료 후 정산서·기록은 `공유`에서 이미지(영수증 그림) 또는 글로 보냄 | 5주차 완료 |
| 방 소식 알림 | 앱이 꺼져 있어도 오는 푸시 알림(FCM, Edge Function `push-notify`). 송금 완료 → 그 송금의 상대방, 새 지출 → 다른 참여자 모두(고칠 때는 안 보냄, 같은 방 알림은 하나로 묶임), 정산 완료 → 방장 외 모두, 방에 사람 들어옴 → 방장. 누르면 그 방이 열리고, 같은 일은 한 번만 알림 | 6주차 완료 |

## 실행

Flutter SDK가 설치되어 있다면:

```powershell
flutter pub get
flutter run
```

서버 정보 없이 실행하면 **체험 모드**입니다. 방과 지출은 실행 기기에만 저장되고, 같은 기기에서만 방 코드 입장이 가능합니다. 앱 삭제·데이터 초기화 시 저장 내용이 사라질 수 있습니다. 친구의 다른 기기와 연결하려면 아래 Supabase 설정이 필요합니다.

## 휴대폰에 설치하기 (Android)

`main`에 합칠 때마다 GitHub Actions([`android-apk.yml`](.github/workflows/android-apk.yml))가 테스트를 돌리고 APK를 만들어 [Releases](https://github.com/skngyj/toong/releases)에 올립니다.

1. 저장소 Settings → Secrets and variables → Actions → **New repository secret**에 `SUPABASE_URL`과 `SUPABASE_PUBLISHABLE_KEY`, 그리고 고정 서명 키 4개(`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`)를 넣습니다. 처음 한 번만 하면 됩니다. 서명 키가 없으면 빌드가 멈춥니다.
2. 휴대폰 브라우저에서 Releases의 최신 빌드를 열고 `toong.apk`를 받아 설치합니다. 처음이면 "출처를 알 수 없는 앱 설치"를 허용합니다.
3. 새 빌드는 이전 앱 위에 덮어써서 설치합니다. 빌드마다 같은 키로 서명하므로 기록·가계부가 그대로 남습니다. 앱 ID가 `com.example.toong`이던 build-19 이하가 깔려 있으면 한 번만 지우고 설치합니다.

서명 키 파일(`toong-release.jks`)과 비밀번호는 저장소에 올리지 않고 따로 보관합니다. 잃어버리면 다음 빌드부터 다시 지우고 설치해야 합니다. 앱 ID는 `kr.toong.app`이며 바꾸면 다른 앱이 됩니다.

Actions 탭의 **Android APK → Run workflow**로 직접 빌드할 수도 있습니다.

## 친구 기기와 연결하기

1. Supabase 프로젝트를 만들고 **Anonymous Sign-Ins**를 활성화합니다.
2. SQL Editor에서 [`supabase/migrations/202610020001_first_version.sql`](supabase/migrations/202610020001_first_version.sql), [`supabase/migrations/202611080001_room_expiry.sql`](supabase/migrations/202611080001_room_expiry.sql), [`supabase/migrations/202611110001_room_lifecycle.sql`](supabase/migrations/202611110001_room_lifecycle.sql), [`supabase/migrations/202611150001_receipt_scan.sql`](supabase/migrations/202611150001_receipt_scan.sql), [`supabase/migrations/202611190001_delete_room.sql`](supabase/migrations/202611190001_delete_room.sql), [`supabase/migrations/202611250001_owner_members.sql`](supabase/migrations/202611250001_owner_members.sql), [`supabase/migrations/202611260001_paid_transfers.sql`](supabase/migrations/202611260001_paid_transfers.sql), [`supabase/migrations/202611270001_accounts.sql`](supabase/migrations/202611270001_accounts.sql), [`supabase/migrations/202612020001_code_expiry.sql`](supabase/migrations/202612020001_code_expiry.sql), [`supabase/migrations/202612030001_member_expenses.sql`](supabase/migrations/202612030001_member_expenses.sql), [`supabase/migrations/202612040001_golden_bell.sql`](supabase/migrations/202612040001_golden_bell.sql), [`supabase/migrations/202612050001_leave_claim.sql`](supabase/migrations/202612050001_leave_claim.sql), [`supabase/migrations/202612060001_thirty_days.sql`](supabase/migrations/202612060001_thirty_days.sql), [`supabase/migrations/202612060002_securities.sql`](supabase/migrations/202612060002_securities.sql)을 순서대로 실행합니다. 두 번째 파일은 `pg_cron` 확장을 켜고 기한이 지난 방을 1시간마다 지우는 작업을 등록합니다. 세 번째 파일은 방 연장·얼리기·정산 완료 함수와, 방이 없는 익명 사용자를 하루 한 번 지우는 작업을 추가합니다. 네 번째 파일은 영수증 인식의 사용자별 하루 호출 횟수(20회)를 셉니다. 다섯 번째 파일은 방장이 방을 바로 삭제하는 함수를, 여섯 번째 파일은 방장이 정산 인원을 추가하거나 빼는 함수를, 일곱 번째 파일은 송금 완료 표시 함수를, 여덟 번째 파일은 송금받을 계좌 등록 함수를, 아홉 번째 파일은 방 코드 1시간 만료와 방장의 새 코드 만들기 함수를, 열 번째 파일은 방장이 허용하면 참여자도 지출을 추가하는 함수를 추가하고, 열한 번째 파일은 잔돈 골든벨을 위해 방 참여자 누구나 잔돈을 낼 수 있게 하며, 열두 번째 파일은 참여자의 방 나가기와 같은 이름으로 들어온 사람이 방장이 추가한 자리를 이어받는 함수를 추가합니다. 열세 번째 파일은 방 삭제 기한을 마지막 입력 후 30일로 늘리고, 얼리기를 녹일 때까지 입력을 막는 잠금으로 바꿉니다(개수 제한 없음). 열네 번째 파일은 계좌 등록에 증권사 10곳을 더합니다. 확장 생성 권한 오류가 나면 Dashboard > Database > Extensions에서 `pg_cron`을 먼저 켠 뒤 다시 실행합니다.
3. 프로젝트 URL과 **publishable key**를 아래처럼 빌드 인자로 넘깁니다.

```powershell
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

실제 키 값은 저장소에 기록하지 마세요. `service_role` 키나 secret key를 앱에 넣으면 안 됩니다. 방 코드로 다른 기기에서 참여하려면 양쪽 앱이 **같은 Supabase 프로젝트**에 연결되어 있어야 합니다. Supabase 설정을 하지 않은 체험 모드의 데이터는 서버로 자동 이전되지 않습니다.

서버에서는 익명 인증 사용자에게만 방 생성·참여 함수를 허용하고, 방 데이터 조회를 실제 참여자에게 제한합니다. 지출은 방장이 다루고(방장이 허용하면 참여자도 자기 지출을 넣고 고침) 잔돈 부담자는 방장만 정하며, 다른 참여자도 읽을 수 있는 원본 방을 복제해 새 방장이 될 수 있습니다. 복제본의 미연결 과거 참여자 금액은 유지됩니다.

## 영수증 인식 켜기 (Gemini)

영수증 인식은 Supabase Edge Function [`scan-receipt`](supabase/functions/scan-receipt/index.ts)가 Gemini API를 호출해 처리합니다. 앱에는 Gemini 키가 들어가지 않습니다. 체험 모드에서는 영수증 버튼이 보이지 않습니다.

1. [Google AI Studio](https://aistudio.google.com)에서 Gemini API 키를 만듭니다.
2. [Supabase CLI](https://supabase.com/docs/guides/cli)로 프로젝트에 연결한 뒤 키를 함수의 비밀 값으로 등록하고 함수를 배포합니다.

```bash
supabase link --project-ref YOUR_PROJECT_REF
```

```bash
supabase secrets set GEMINI_API_KEY=YOUR_GEMINI_API_KEY
```

```bash
supabase functions deploy scan-receipt
```

3. 위 네 번째 마이그레이션(`202611150001_receipt_scan.sql`)을 실행했는지 확인합니다. 하루 호출 횟수를 이 테이블에서 셉니다.

- 기본 모델은 `gemini-3.5-flash-lite`입니다. 메뉴판 인식은 휴대폰 시험에서 실패율이 높아 3주차에 제외했습니다. 바꾸려면 `supabase secrets set GEMINI_MODEL=모델이름`을 설정합니다.
- 함수는 JWT 검증을 켠 기본 설정으로 배포합니다. 앱의 익명 로그인 사용자만 호출할 수 있습니다.
- 사진과 인식 결과는 저장하지 않고, 사용자별 하루 호출 횟수만 저장합니다. 한 사람당 하루 20회까지입니다.
- Gemini가 일시적으로 붐비면(503) 함수가 1.5초 뒤 한 번 더 시도합니다.
- Gemini API 무료 등급은 하루 한도가 있고, 보낸 내용이 Google의 서비스 개선에 쓰일 수 있습니다. 실제 사용자 사진을 보내기 전에 Google AI Studio의 약관과 한도를 확인하세요.

## 확인

```powershell
dart analyze lib test
flutter test
```

영수증 인식 서버 함수의 순수 로직은 Node 22 이상으로 테스트합니다.

```bash
node --experimental-strip-types --test supabase/functions/scan-receipt/receipt.test.ts
```

Android 실행·APK 빌드에는 Android SDK가 필요합니다. 이 앱은 Android만 지원합니다. iOS 프로젝트 파일은 생성되어 있지만 macOS/Xcode 환경이 없어 빌드·검증하지 않았습니다.

Supabase 익명 인증은 로그인 화면 없이 사용자별 세션을 발급합니다. 게스트가 앱을 삭제하거나 기기를 바꾸면 이전 세션으로 다시 로그인할 수 없습니다. 앱은 방 생성·입장 전에 이 점을 안내합니다.
