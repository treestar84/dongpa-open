# v1.0.0 검증 기록

아래 표는 2026년 12월 24일 한국 시각 기준 **태그 `v1.0.0`의 기록**입니다. 이후 변경된 주문 검토와 백테스트는 [설계 및 검증 시나리오](operating-review.md)와 아래의 재현 절차를 참고하세요. 공개 소스에 들어가는 파일만 별도 폴더에 풀어 검증했습니다. 증권사 인증 정보와 실제 주문은 사용하지 않았습니다.

| 검증 | 결과 |
|---|---|
| 의존성 | `flutter pub get --offline` 성공, `pubspec.lock` 동일 |
| 정적 분석 | `dart analyze`와 `flutter analyze --no-pub` 모두 지적 없음 |
| Flutter 단위·위젯·저장소 테스트 | **2,282개 통과, 실패 0개, 선택형 FRED 실조회 1개 건너뜀** |
| Android | ARM64 디버그 APK 빌드, API 36 에뮬레이터에서 별도 오프라인 앱 실행 |
| 화면 검증 | 시장 해석·차트·히트맵·사전 검토·승인·실행 감사·설정·초보자 안내·보유량 조정. 글자 크기 1.6배로 주요 흐름 재확인 |
| DB 복구 | 두 차례 강제 종료 후 SQLite 무결성 `ok`, 주문 의도와 원금 예약 보존, 중복 주문·취소 차단, 미완료 쓰기 및 정책 변경 롤백 |
| 재현성 | 합성 시세 생성 결과가 서울·뉴욕·로스앤젤레스·파리·UTC에서 동일. 2024~2028년 거래일을 실전·V2·백테스트 달력 간 대조 |

테스트에 사용한 도구는 macOS ARM64, Flutter `3.52.0-0.2.pre`, Dart `3.12.0-273.0.dev`, JDK 21, Gradle 8.14입니다. 안정판 전체 조합과 실제 휴대폰에서의 검증은 별도입니다. 이번 배포 범위는 소스 코드입니다. 스토어용 서명과 배포 APK를 포함하지 않습니다.

## 소스 검증 재현

처음 설치할 때는 `flutter pub get`으로 의존성을 받아야 합니다. 이미 캐시된 환경에서는 `--offline`을 사용할 수 있습니다. 아래는 macOS·Linux 셸 기준입니다.

```sh
flutter pub get
git diff --exit-code -- pubspec.lock
dart tool/generate_market_fixtures.dart --check
dart analyze
flutter analyze --no-pub
for zone in Asia/Seoul America/New_York; do
  TZ="$zone" RUN_FRED_LIVE_QA=false flutter test --no-pub --reporter expanded --concurrency 5 || exit 1
done
flutter build apk --debug --target-platform android-arm64 --no-pub
```

[시세 생성기](../tool/generate_market_fixtures.dart)는 날짜, 가격, 분배금을 네트워크 없이 만듭니다. `--check`는 저장된 자료와 비교만 합니다. 합성 회귀 테스트와 별개로 [연구용 자산](../assets/research/portfolio-review-2026-11.json)에는 과거 가격에 가상 원금과 수수료를 적용한 모의 결과의 집계가 있습니다. 실제 계좌 성과로 해석하지 마세요.

빌드에 쓰는 두 파일의 공개 SHA-256 체크섬을 [Gradle 8.14 공식 목록](https://gradle.org/release-checksums/)과 대조했습니다. 이 값은 파일 내용이 일치하는지 확인하는 용도입니다. 계좌나 API에 접근할 수 있는 권한은 없습니다.

- [래퍼 설정](../android/gradle/wrapper/gradle-wrapper.properties)의 `distributionSha256Sum`은 다운로드할 `gradle-8.14-all.zip`에 적용됩니다.
- 저장소에 포함된 `android/gradle/wrapper/gradle-wrapper.jar`의 SHA-256은 `7d3a4ac4de1c32b59bc6a4eb8ecb8e612ccd0cf1ae1e99f66902da64df296172`입니다. ZIP과 JAR은 서로 다른 파일이므로 각각에 해당하는 값을 비교하세요.

## 증권사와 시세 점검

| 항목 | 동작과 근거 |
|---|---|
| KIS 미체결 | [미체결내역 명세](https://apiportal.koreainvestment.com/apiservice-apiservice?/uapi/overseas-stock/v1/trading/inquire-nccs)에서 `TTTS3018R`은 실전 전용입니다. 실전은 `NASD`로 미국 전체를 조회합니다. 모의는 [주문체결내역](https://apiportal.koreainvestment.com/apiservice-apiservice?/uapi/overseas-stock/v1/trading/inquire-ccnl) `VTTS3035R`을 이용합니다. 미국 동부 날짜 기준 당일 포함 30일 동안의 전체 페이지에서 NASD·NYSE·AMEX의 `nccs_qty`를 확인합니다. |
| KIS 모의 매도 | [해외주식 주문 명세](https://apiportal.koreainvestment.com/apiservice-apiservice?/uapi/overseas-stock/v1/trading/order)의 모의 TR 필드와 헤더 표에 따라 `VTTT1001U`를 사용합니다. 같은 문서의 주문구분 설명과 [공식 예제](https://github.com/koreainvestment/open-trading-api/blob/f098dc73cd418042d74f3c09c8dc6b80ee50f6a0/examples_llm/overseas_stock/order/order.py)의 접두어 치환은 `VTTT1006U`를 가리킵니다. 서버 응답 검증이 남아 있습니다. 오류가 나도 다른 코드로 재주문하지 않습니다. |
| KIS 가격·환율 | 모의는 지정가만 전송하고 MOC는 차단합니다. 실전 MOC 매도는 단가 `0`을 사용합니다. [현재가상세](https://apiportal.koreainvestment.com/apiservice-apiservice?/uapi/overseas-price/v1/quotations/price-detail)는 모의투자를 지원하지 않아 모의 연결 시 [체결기준현재잔고](https://apiportal.koreainvestment.com/apiservice-apiservice?/uapi/overseas-stock/v1/trading/inquire-present-balance)의 USD 고시환율을 우선합니다. |
| 키움 | 허용 목록의 조회 POST만 401에서 토큰을 다시 발급받아 한 번 더 호출합니다. 주문·취소에는 적용하지 않습니다. 앱 키와 시크릿을 모든 요청의 기본 헤더에 넣지 않습니다. [실전 주문 잠금](../lib/data/kiwoom/kiwoom_endpoints.dart)은 유지합니다. |
| 요청 간격 | 앱의 같은 Dart 실행 단위에서 증권사·환경별 FIFO 대기열을 공유합니다. 최소 간격은 KIS 모의 520ms·실전 65ms, 키움 모의 1,050ms·실전 350ms입니다. 키움 환율 요청끼리는 최소 1,050ms를 둡니다. 앱 내부 설정값이며 다른 앱이나 기기에서의 호출량은 제어하지 못합니다. [키움 이용 안내](https://openapi.kiwoom.com/intro) |
| 주문 실패 | 확정 거절에는 조치 안내를 표시합니다. 응답 지연, HTTP 408·499·5xx, 근거 없는 409, HTTP 상태와 본문이 모순되는 경우는 접수 여부를 대조합니다. [오류 분류](../lib/data/broker/broker_http_error.dart)와 [재시도 원칙](https://www.rfc-editor.org/rfc/rfc9110.html#name-idempotent-methods)을 참고하세요. |
| 일봉·시장 자료 | Yahoo 일봉의 종목·통화·시간대와 가격을 확인하고 미국 동부 거래일로 맞춥니다. [Cboe 일별 통계](https://www.cboe.com/markets/us/options/market-statistics/daily/)는 관측일과 비율을 같은 응답에서 읽습니다. 공개 페이지를 확인했을 때 2026-12-22와 0.89가 함께 추출됐습니다. 날짜를 확인하지 못하면 조회일로 채우지 않습니다. |
| 달력 | [NYSE 공식 거래시간](https://www.nyse.com/trade/hours-calendars)에 맞춰 2027-12-31은 거래일로 처리합니다. 서머타임을 지날 때 하루를 24시간으로 가정하지 않습니다. 실전 달력은 2028년까지입니다. |

증권사 부분은 공개 명세와 가짜 HTTP 응답을 사용한 요청·응답 계약 검사입니다. 증권사 서버의 실제 접수, 거래소 전송, 환전, 체결, 실시간 호가는 확인하지 않았습니다. [KIS·키움 통신 테스트](../test/broker_query_pagination_test.dart)와 [거래일 테스트](../test/us_civil_calendar_test.dart)에서 경계 조건을 확인할 수 있습니다.

## 격리된 Android 시험

테스트 전용 에뮬레이터에서 비행기 모드를 켜고 Wi-Fi를 끕니다. 화면 잠금을 해제하고 `adb`, Android Build Tools의 `aapt`, Python 3, Flutter를 준비합니다. 앱 식별자는 일반 실행 `com.dongpa.open`과 시험용 `com.dongpa.open.offlineqa`로 나뉩니다. 복구 스크립트는 **시험용 앱 데이터를 지우고 강제로 종료한 뒤 제거**하므로 검증 전용 장치에서만 실행합니다.

```sh
adb devices
device=emulator-5554  # 위 목록에 표시된 검증 전용 장치로 지정
python3 integration_test/verify_offline_recovery.py --device "$device"
python3 integration_test/verify_offline_recovery.py --device "$device" --ui
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames --market
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames --ticket
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames --backtest
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames --guide
python3 integration_test/capture_operating_ux.py --device "$device" --output build/frames --holding-adjustment
```

기본 흐름과 `--market`, `--ticket`, `--backtest`는 에뮬레이터의 글자 크기를 1.5배 이상으로 설정한 뒤 `--large-text`를 추가해 반복할 수 있습니다. [시장 화면 테스트](../test/market_reading_ux_test.dart)와 [전략 설정 테스트](../test/operations_tab_test.dart)는 너비 320 논리 픽셀에서 2배 글자도 검사합니다.

[복구 앱](../integration_test/offline_recovery_app.dart)은 HTTP 클라이언트를 만들려는 시도를 세고 차단합니다. 결과는 `build/offline-recovery-report.json`에 기록됩니다. 이번 시험에서 `intent_committed`, `transaction_open`, `passed` 모두 `httpClientAttempts=0`이었으며 자동 실행 횟수도 0이었습니다. 이 수치는 해당 앱의 Dart HTTP 클라이언트 생성 시도만 측정합니다.

12월 28일 작업 브랜치에서는 같은 시험용 DB에 가상 연습도 저장합니다. 첫 종료 직전에는 접수를 마친 가상 주문이 있습니다. 다시 시작하면 실행 권한이 해제돼야 합니다. 한 단계를 명시적으로 실행해 첫날만 정산하고, 두 번째 재시작 뒤에도 접수 건수와 정산 일수가 같은지 확인합니다. 보고서의 `rehearsal` 값은 `accepted → resumed_once → paused` 순서입니다. 이 검사는 위의 태그 기록과 구분합니다.

오늘 화면에서 연습으로 들어가고 나오는 과정은 같은 격리 장치에서 다음 명령으로 검사할 수 있습니다. [상세 검증 기록](improvements/01-today.md)에 계좌 전환과 마감 경계 조건도 정리했습니다.

```sh
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/rehearsal_journey_test.dart
```

[운용 가이드](../integration_test/operating_guide_test.dart)는 오늘 화면의 첫 조회를 잠시 보류하고, 조회 실패와 [계산 완료](../integration_test/operating_guide_ready_test.dart) 두 경우를 별도로 실행합니다. 거래일의 점검표가 포함되도록 미국 동부 시각을 2026년 12월 28일 오전 10시로 고정합니다. 성과 기록 보류와 저장 실패는 각각 의도적으로 주입한 상태입니다.

두 시험 모두 접근성 정보를 유지한 채 화면을 스크롤합니다. `GUIDE_QA` 로그에서 다음 두 결과를 확인합니다.

- `loading=ok status=ok checklist=ok`가 나오면 첫 로딩을 확인했고, 성과 기록 상태와 ‘오늘 체크리스트’ 제목이 모두 가림 없이 터치 가능한 영역에 표시된 것입니다.
- `saved=true HTTP=0`이 나오면 모든 안내 대상에 진입한 뒤 복귀했고, 저장된 진도를 다시 읽었으며 자동 실행이 꺼진 상태입니다. 주문 원장·실행 정책·예약금 표가 비어 있고 외부 HTTP 클라이언트 생성 시도가 없었습니다.

```sh
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/operating_guide_test.dart
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/operating_guide_ready_test.dart
```

[계좌 대사 시나리오](../integration_test/account_review_test.dart)는 임시 SQLite에 두 계좌의 합성 주문을 저장하고 대사 → 단일 실행 감사 → 전체 원장 검색, 보유 비중, 체결 합계와 만료 시 취소 확인창을 점검합니다. HTTP 클라이언트 생성과 취소 호출이 없어야 하며 주문 원장과 취소 기록은 그대로 남아야 합니다.

```sh
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/account_review_test.dart
```

[백테스트 랩 시나리오](../integration_test/backtest_lab_test.dart)는 합성 일봉과 임시 이력 파일을 사용합니다. 잘못된 날짜가 든 자료로 실행하면 결과나 파일을 만들지 않고, 올바른 자료로 바꿔 다시 실행할 수 있어야 합니다. V1의 낙폭 저점과 거래 상세, 추가 비용 네 조건을 확인합니다. 비용 비교 전후에 기준 실행과 파일 내용이 보존되는지 대조합니다. 손상된 이력의 삭제 차단과 복구, V2 입출금, 서로 다른 전략 세 개의 비교 경고도 검사합니다. 마지막 출력에서 `LAB_QA three strategies separated, HTTP=0`과 시험 통과 여부를 확인하세요.

```sh
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/backtest_lab_test.dart
```

[시장 시세 시나리오](../integration_test/market_quotes_test.dart)는 동일 티커의 두 거래소가 섞이지 않는지 세 종목 비교와 검색, 별표, 현재가에서 확인합니다. 합성 호가와 체결을 공급해 최근 200건의 합계, 일시 정지와 재연결을 확인합니다. 차트에서는 날짜 탐색과 동시 새로고침을 확인합니다. 마지막 출력에서 `MARKET_QA daily=44 panels=2 refresh=1 http=0`과 시험 통과 여부를 확인하세요. 이 시나리오는 실제 증권사 체결·호가 서비스를 검사하지 않습니다.

```sh
ORG_GRADLE_PROJECT_offlineQa=true flutter test --no-pub -d "$device" integration_test/market_quotes_test.dart
```

## 공개본 점검

- 소스, 테스트, 문서, 이미지와 빌드 도구만 포함합니다. 개인 환경 설정, 계좌 백업, 서명 키, 기기 원장, 원본 시세 응답은 배포하지 않습니다.
- 코드와 커밋에 대해 Gitleaks 검사와 문자열·파일 형식 검사를 병행하고 README의 계좌 화면은 눈으로 확인했습니다. 자동 검사는 모든 정보 유출 가능성의 부재를 보증하지 않습니다.
- 문제가 재현되면 가상 입력과 최소 재현 절차를 사용해 주세요. 실제 주문표, 앱 키, 토큰, 계좌번호, 원장과 백업 파일의 공개 게시를 피하세요.

[화면 설계](market-ux.md) · [주문·백테스트 설계](operating-review.md) · [처음으로](../README.md)
