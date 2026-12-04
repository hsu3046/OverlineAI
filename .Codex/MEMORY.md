
## 작업 기준 — iPhone 실기기 설치

- 사용자 요청(2026-09-25): iOS 앱 코드를 변경한 작업은 빌드와 검사 후 연결된 iPhone 실기기에 설치·실행까지 수행한다. 설치 또는 실행이 불가능하면 그 이유와 마지막으로 확인한 단계를 명확히 보고한다.

## 2026-09-15 — 한국어·일본어 현지화 우선

- 사용자 결정: 한국어·일본어가 우선이며 영어는 마지막.
- 선행 OCR/도서 조사: docs/JA_LOCALIZATION_VALIDATION.md 참조.
- macOS 합성 세로 샘플에서 Vision revision 3 결과 0줄. iPhone 실사진 결과로 일반화 금지.
- Rakuten 인증값 미확인, Google Books 무키 요청 HTTP 429로 실응답 품질 비교 미완료.
- 앱 현지화/공급자/OCR 프로덕션 수정은 아직 적용하지 않음.

### 후속: 촬영 세로 OCR 수정

- 사용자 ‘모두 수정’ 승인으로 iOS 26+ RecognizeDocumentsRequest를 촬영/사진/실시간 OCR에 적용. 이전 ‘OCR 프로덕션 미적용’ 기록을 대체한다. 전체 번역/공급자 변경은 여전히 미적용.
- 같은 스크린샷에서 세로줄 13개/413자, 합성 세로 3열 정답 일치. iPhone 실촬영·터치 검증은 미수행.
- Vision 세로줄 꼭짓점은 글줄 기준이다. raw topLeft가 화면 topRight에 해당하므로 화면 기준으로 순환 변환한다. 가로줄 방향 추정기로 다시 보정하지 않는다.
- 회귀 실행: Tests/OCRDocumentRecognition/run.sh. 상세: docs/JA_LOCALIZATION_VALIDATION.md.

### 후속: 세로 긋기 제스처 진입 수정

- 사용자 실기기 확인: 전체·사각형 인식 정상, 세로 긋기 불가.
- 원인: CaptureView가 세로 이동을 조기 거부하고 선 완료 유효성도 가로 폭만 검사. 방향 독립 시작/완료 조건으로 수정하고 캔버스 drag 우선순위를 상위 스크롤보다 높임.
- OCR 결과/선택 점수뿐 아니라 제스처 시작·완료 경로도 검증할 것. 상하좌우 회귀 테스트 추가. 수정 후 실기기 재확인은 대기.

### 후속: 한 번 긋기로 문장 하나 선택

- 사용자가 세로 긋기 정상 작동을 확인. 한국어/일본어 인접 문장 혼입을 지적했고, 문장 단위 B안을 승인했다.
- 기존 줄 긋기의 최대 8개 후보 선택을 문장 선택기로 대체. 글자 좌표와 원본 Character 범위를 보존해 한 문장의 표시·저장 스냅샷을 공유한다.
- 정확한 스냅샷에는 기존 32% 문장 확장/경계 trimming을 다시 적용하지 않는다. 영역/전체 경로는 유지한다.
- 관련: docs/SENTENCE_HIGHLIGHT_SELECTION.md, Tests/OCRDocumentRecognition/run.sh. 실기기 재검증 대기.

### 후속: 밑줄 여백의 과도한 선택 거부

- 사용자: 줄 긋기가 전혀 선택되지 않고 ‘문장을 하나로 정하기 어려워요’ 표시.
- 중앙선/중간선 기준이 줄 간격의 실제 밑줄을 동점으로 거부하는 사례 재현. 글자 직접 긋기 우선, 아래 여백은 위쪽 줄/오른쪽 여백은 왼쪽 열에 배정하도록 수정.
- 기존 테스트가 글자 중앙을 긋는 경우에 치우쳤음. 여백 전 구간과 다음 글자 영역 진입 회귀 테스트 추가. 실제 사용자 터치 좌표는 미수집, 실기기 재확인 필요.

## 2026-09-25 — 한국어·일본어·영어 로케일 구현

- 기존 “앱 현지화/공급자 미적용” 메모를 대체한다. 앱·위젯의 `ko/ja/en` 문자열 카탈로그와 권한 안내·단축어 번역을 추가했다. 카탈로그의 한국어 항목 554개 모두 ja/en 번역이 있다. 동적 문자열은 `String(localized:)`로 명시적으로 연결해야 하며, 일부 진단/운영 문구는 계속 별도 점검 대상이다.
- `AppLocale`가 앱별 언어를 도서·장소 API 및 음성 메모에 전달하고, OCR의 세 언어 인식 우선순위를 정한다. 캡처 본문 언어 자체와 UI 언어는 별개다.
- 일본어 도서 검색은 선택적 Rakuten Books → Google Books → Open Library 순서로 확장했다. `knowai-space`의 라쿠텐 연동은 Oracle VM에서 AI 인기 도서 20권만 동기화하므로 임의 검색용으로 재사용하지 않았다. 개발 Mac에서 기존 Rakuten 키로 단일 검색 시 HTTP 403을 확인했다. 운영 Rakuten 연동에는 허용 IP/Referer를 충족하는 서버 경로가 필요하다.
- 한국어 도서/장소는 Aladin·Kakao 유지. 일본어·영어 도서는 Google Books 키가 있으면 우선, 없거나 실패하면 Open Library. 주변 장소는 서버 `GOOGLE_PLACES_API_KEY`가 있을 때 Google Places (New), 결과는 Google Maps URL. 키가 없으면 앱에서 Google Maps 검색을 직접 열 수 있다. 관련 글/인기 도서는 한국 출처임을 표시한다.
- 시뮬레이터 일본어·영어 책장 첫 화면 확인, OCR 회귀 검사 및 CommunityAPI 테스트 통과. Open Library 일본어·영어 실응답 확인. Google Places 인증된 실응답과 실기기 촬영은 미검증. 상세: `docs/LOCALIZATION.md`.

### 후속: 앱 안에서 언어 선택

- 인사이트 → 설정 → 언어에 기기 설정/한국어/日本語/English 선택을 추가했다. 첫 구현의 `AppleLanguages` 쓰기는 iPhone에서 `ja`가 저장돼도 번역·API 언어가 바뀌지 않았다. `Bundle.main.preferredLocalizations`가 앱의 내부 선택값을 읽지 않는 것이 원인이다.
- 독립된 `overline.appLanguage` 설정으로 옮기고 기존 `AppleLanguages` 값을 첫 실행 시 이관한다. SwiftUI 환경 locale과 동적 문자열의 `LocalizedStringResource.locale`, 도서·장소·OCR의 `AppLocale.languageCode`가 같은 값을 읽는다. `String(localized:…, locale:)`의 locale은 번역 조회가 아닌 보간 형식에만 쓰인다.
- BZOGAK CommunityAPI 운영 배포는 16일 전 버전이며 `KNOWAI_RAKUTEN_SEARCH_URL`·`KNOWAI_RANKING_CACHE_URL` 운영 환경변수가 아직 없다. 따라서 앱 언어만 수정해도 라쿠텐 캐시·한국어 순위 캐시는 작동하지 않는다. KnowAI/CommunityAPI bridge 배포와 VM 검색 cron은 별도 전환 절차가 필요하다.
- 수정본을 iPhone 16 Pro Max 실기기에 설치·실행한 뒤 앱 설정이 `ja`로 이관되고 `AppleLanguages`가 제거된 것을 확인했다. 실기기 캡처 화면의 촬영 버튼·하단 탭이 일본어로 표시됐다. 사용자 도서 제목은 원문 그대로 유지됐다.

### 후속: 도서 캐시·지도 운영 전환

- 2026-09-25 KnowAI bridge와 BZOGAK CommunityAPI를 Vercel Production에 CLI로 배포했다. CommunityAPI의 `KNOWAI_RANKING_CACHE_URL`·`KNOWAI_RAKUTEN_SEARCH_URL`을 등록했다. Oracle VM의 기존 SSH 키는 `~/Downloads/ssh-key-2026-04-21.key`; Cloud Shell 임시 연결은 필요 없었다.
- Oracle VM의 일본어 검색 스크립트는 로컬 원본과 체크섬이 같고 타입 검사·수동 실행을 통과했다. 로그 파일 생성 후 기존 두 cron을 보존하며 1분 검색 cron을 추가했다.
- 운영 실응답: 한국어 베스트셀러 YES24, 대출 순위 5페이지 Data4Library, 한국어 도서 검색 YES24 10권, 일본어 Places 도쿄역 서점 20곳. 일본어 `ノルウェイの森`은 최초 Open Library 4권 후 VM cron이 처리하고 Rakuten Books 20권으로 전환됐다.
- 일본어 ISBN `9784062748681`도 라쿠텐 1권으로 전환되고 정확히 일치했다. 제목 검색 결과 일부 묶음 상품은 `isbn`에 `2100014641898` 같은 비표준 상품 코드를 담는다. 현재 검색 UI가 이를 ISBN으로 취급하므로 서지 저장 품질을 별도 개선할 것.
- KnowAI 첫 운영 배포는 기존 `Noto_Serif_JP`의 Turbopack 웹폰트 처리에서 실패했으며, 캐시를 제외한 재빌드가 성공했다. 실패 배포는 운영 별칭을 받지 않았다. CLI 직접 배포라 이후 Git 기반 배포 시 변경이 덮일 수 있으며 push/PR은 실행하지 않았다.

### 후속: 일본어 라쿠텐 판매순 연결 (운영 전환 대기)

- 이전 ‘일본어 인기 도서는 한국 출처’ 결정은 요구사항 누락이었다. 일본어 커뮤니티 판매순은 Rakuten Books Book Search API `sort=sales`를 사용하고, 한국 대출 순위는 일본어에서 숨긴다. API는 공식 주간 순위가 아니므로 UI에 판매순·출처를 명시한다.
- KnowAI VM에서 Books Genre Search API로 `001`, `001004`, `001004003`, `001008`, `001006`, `001006009`, `001003`을 검증했다. 신설 `sync-ja-rankings.ts --dry-run`에서 7개 분야 모두 100권 확보·타입 검사 통과. 기존 `books_rakuten` AI 관련 자체 순위는 사용하지 않는다.
- 한국 순위 테이블 변경 대신 새 `bzogak_rakuten_ranking_snapshots` 테이블을 만든다. SQL은 `knowai-space/docs/migrations/v6.77_bzogak_rakuten_ranking_snapshots.sql`, 사용자 직접 실행 대기. 새 VM 파일은 업로드·읽기 전용 검증 완료. DB 쓰기·cron 추가·서버 재배포·실기기 재설치는 SQL 이후 진행한다.
- CommunityAPI 테스트 39개·KnowAI 대상 테스트 9개·서버 타입 검사·iOS 시뮬레이터 Debug 빌드 통과. 일본어 스냅샷이 없을 때 한국 책으로 돌아가지 않고 503을 보낸다. 언어별 앱 캐시 키도 분리했다.
- 사용자 SQL 적용 후 VM에서 7개 분야 각 100권을 신규 테이블에 저장하고 기존 3개 cron을 보존한 채 일본어 일일 cron을 추가했다. KnowAI/CommunityAPI production 배포가 각각 `dpl_3J1jj4LhsRC9zvRHLjKpNKHtRnqQ`, `dpl_BciufuYR6T5MpoAehtNjQ6qZVq42` READY. Chrome에서 일본어 전체 1페이지·소설 5페이지 Rakuten, 한국어 전체 1페이지 YES24를 확인했다.
- iPhone 16 Pro Max 물리 기기에 새 앱을 설치·실행했고 스크린샷에서 일본어 탭을 확인했다. 커뮤니티 탭의 물리 화면 수동 확인은 사용자에게 남겨 둔다. git push/PR은 하지 않았다. CLI 직접 배포라 이후 Git 기반 배포 시 코드가 덮일 수 있다.
- KnowAI 직접 배포 중 `.claude` 작업 복제본 15GB가 CLI 압축에 포함되어 업로드가 끊겼다. `.vercelignore`에 `.claude`·로컬 산출물을 추가해 85MB로 줄였다. 기존 로컬 전용 SEO 관리자 함수가 `data/hf-prompts` 약 249MB를 잘못 추적해 250MB 한도를 넘은 문제는 `next.config.ts`의 해당 함수 `outputFileTracingExcludes`에 `data/**`를 추가해 해결했다.

## 2026-09-26 — 로컬 OCR 교정 개선

- 사용자 옵션 1 승인: OCR만 개선. 태그·인사이트·PCC 연결은 미변경.
- 본문 언어별 ko/ja/en 지시문. 1,800바이트 전체 건너뛰기를 최대 24,000바이트 입력의 문장/줄 경계 분할로 대체. 요청당 1,800바이트·캡처당 최대 16회, 초과/실패 조각은 원문 유지. 원본 공백/줄 경계를 재결합 시 보존.
- 기존 숫자·편집 거리 검증과 저장 시 snapshot/contentRevision 검사를 유지. 사용 불가 사유 및 생성 오류 분류 로그는 본문을 기록하지 않음.
- Tests/LocalOCRCorrection 및 저장 충돌 방지 9개 시나리오 통과. 기존 LibraryContentRevision의 AppLocale 테스트 fixture 누락 보완. iPhone용 Debug 빌드 성공. 모델의 실제 한·일 교정 품질은 책 촬영으로 확인 필요.
- 상세: docs/LOCAL_OCR_CORRECTION.md.

## 2026-09-26 — Apple AI 태그·짧은 요약 및 PCC 준비

- 사용자 옵션 2 승인. 설정 Apple AI에서 태그·요약 처리 경로를 별도 선택. 기본값은 기존 외부 AI로 유지해 기존 동의·모델 선택을 변경하지 않음.
- 기기 내 모델은 API 키 없이 촬영 자동 태그·편집 태그 재생성·인사이트 요약 preset 처리. 다른 인사이트/추가 질문/독서 초안/수동 OCR은 기존 경로. 로컬 실패 시 외부 API 자동 전환 금지.
- 입력 4,000바이트(클라우드 준비24,000), 초과는 거부하고 자동 절단하지 않음. 요약 저장 전 library revision과 선택 원문을 재검사.
- PCC는 Info.plist BZOGAKPCCEnabled 미설정으로 비활성. entitlement 추가/프로비저닝/운영 활성화는 미수행. 승인 후 서명 및 개인정보 안내 갱신 필요. iOS27 가용성·언어·사용량 경고·한도/네트워크 오류 처리 코드 준비.
- AppleAI 라우팅/실패 시 외부 호출 없음/승인 전 PCC 차단 테스트 통과. credential cleanup3개 및 현지화582개 통과. Mac 실모델은 modelNotReady로 ko/ja/en 품질 검증 생략. 아이폰용 Debug 빌드 통과.
- 상세 docs/APPLE_AI_TASKS.md. 아직 실제 생성 품질 통과로 표현하면 안 됨.
