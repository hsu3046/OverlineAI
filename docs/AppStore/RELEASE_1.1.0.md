# 1.1.0 (7) 배포

기준일: 2026-12-04. 소스 `6d885c1` (main `d4cafce` + 버전 올림·테스트 스크립트 수정). 공개 방식: 승인 후 자동 공개(AFTER_APPROVAL). 아래 스토어 문구는 사용자 확인 후 그대로 API로 반영·제출했다.

## 범위

- 1.0.2 (6) 이후 main의 변경 전부: 한국어·일본어·영어 화면(#25), 일본어 세로쓰기 OCR, 언어별 도서·주변 검색, 일본어 라쿠텐 판매순 인기 도서, 위젯 언어 분리, Apple 기기 내 AI 태그·짧은 요약과 iOS 27 자동 교정 복구(#27).
- PCC는 이 빌드에서 꺼져 있다(`BZOGAKPCCEnabled` 없음 확인).
- 스토어 페이지: 기존 한국어에 일본어(ja)·영어(en-US) 추가. 스크린샷은 한국어 화면을 그대로 쓴다(언어별 스크린샷 없음 → 기본 언어 스크린샷 사용).

## 새로운 기능 (whatsNew)

### ko

```text
# 기능 추가
• 일본어·영어 화면 지원 (인사이트 → 설정 → 언어)
• 일본어 세로쓰기 책 페이지 인식과 문장 선택
• 일본어 인기 도서(라쿠텐 판매순)와 언어에 맞춘 도서·주변 서점 검색
• Apple 기기 내 AI로 태그와 짧은 요약 만들기 (Apple Intelligence 지원 기기)

# 버그 수정 및 개선
• iOS 27에서 기기 내 AI 자동 교정이 적용되지 않던 문제 수정
• Apple AI 모델을 준비하는 동안 오류 대신 안내 표시
• 여러 단어로 된 AI 태그가 저장할 때 나뉘던 문제 수정
• 위젯 언어와 인기 도서 표지 로딩 개선
```

### ja

```text
# 新機能
• 日本語・英語の画面に対応（インサイト → 設定 → 言語）
• 縦書きの本のページの認識と文の選択に対応
• 日本語の人気書籍（楽天ブックス売上順）と、言語に合わせた書籍・近くの書店検索
• Appleのデバイス上のAIでタグと短い要約を作成（Apple Intelligence対応機種）

# 不具合修正と改善
• iOS 27でデバイス上のAIによる自動校正が反映されない問題を修正
• Apple AIモデルの準備中はエラーではなく案内を表示
• 複数の単語からなるAIタグが保存時に分かれる問題を修正
• ウィジェットの言語と人気書籍の表紙読み込みを改善
```

### en-US

```text
New
• Japanese and English interface (Insights → Settings → Language)
• Recognition and sentence selection for vertical Japanese pages
• Japanese popular books (Rakuten Books sales ranking) and language-aware book and nearby-bookstore search
• Tags and short summaries with Apple on-device AI (Apple Intelligence devices)

Fixes and improvements
• Fixed on-device AI auto-correction not applying on iOS 27
• Shows guidance instead of an error while the Apple AI model is getting ready
• Fixed multi-word AI tags being split when saved
• Improved widget language and popular-book cover loading
```

## 앱 정보 (ja·en-US 신규)

| | ja | en-US |
|---|---|---|
| 이름 | 引用の引き出し | Quote Drawer |
| 부제 | 紙の本で出会った言葉を集める読書アプリ | Save lines from paper books |
| 개인정보 처리방침 URL | https://bzogak.aib.vote/privacy | https://bzogak.aib.vote/privacy |
| 지원 URL / 마케팅 URL | ko와 동일 | ko와 동일 |

키워드 (100자 이내)

- ja: `読書,紙の本,引用,名言,読書記録,読書ノート,OCR,文字認識,縦書き,読み上げ,書店,図書館,感想文,本棚,ハイライト,メモ`
- en-US: `reading,books,quotes,highlights,ocr,book notes,reading log,journal,library,bookstore,read aloud`

## 설명

### ko 변경

기존 설명은 유지하고 개인정보 단락에 한 줄만 추가한다.

```text
• Apple 기기 내 AI를 선택하면 태그와 짧은 요약을 iPhone 안에서 처리합니다.
```

(“AI는 사용자가 직접 제공자와 보낼 내용을 선택한 경우에만 이용합니다.” 다음 줄)

### ja

```text
本を読んでいて、ずっと残しておきたい言葉に出会いましたか？
「引用の引き出し」は、紙の本で出会った美しい言葉を集めて、自分だけの引き出しをつくる読書記録アプリです。

1. 心に残った文を保存
本のページを撮影し、残したい文に指で線を引くだけで引用として保存できます。縦書きのページにも対応しています。

2. 紙の本を音声で聴く
撮影したページを自然な読み上げで聴けます。音声の変換と再生はiPhoneの中で行われ、バックグラウンド再生にも対応しています。

3. 読書記録と感想
本と引用をひとつにまとめ、読書日、進み具合、自分だけの評価や感想を記録できます。書き出しに迷ったら、集めた引用をもとにAIに下書きを頼むこともできます。

4. AIで新しい気づきを
集めた引用をもとに、AIと一緒に自分だけの気づきを見つけましょう。本について質問したり、別々の引用をつなげたり、要約したりできます。

5. 本とつながる
人気の本（楽天ブックス売上順）をチェックし、近くの書店や図書館を探せます。


「引用の引き出し」はあなたの記録を大切にします
• 本、引用、メモ、読書記録は基本的にお使いのデバイスにのみ保存されます。
• 撮影した本の写真と音声メモの録音は、処理後に保存しません。
• AIは、ユーザーが提供元と送る内容を自分で選んだ場合にのみ利用します。
• Appleのデバイス上のAIを選ぶと、タグと短い要約はiPhoneの中で処理されます。
• 広告のためのユーザー追跡は行いません。
• 一部のAI機能には、ユーザー自身が入力するAPIキーが必要です。
```

### en-US

```text
Found a line in a book you want to keep?
Quote Drawer is a reading journal that collects the lines you meet in paper books into a drawer of your own.

1. Save the lines that stay with you
Capture a book page and draw a line under the sentence you want with your finger to save it as a quote.

2. Listen to paper books
Capture a page and listen to it with natural narration. Speech is generated and played on your iPhone, and background playback is supported.

3. Reading log and reviews
Keep books and quotes together, and record reading dates, progress, your own rating, and reviews. If starting a review is hard, ask AI to draft one from your saved quotes.

4. Discover insights with AI
Find your own insights from saved quotes with AI. Ask about a book, connect different quotes, or summarize them.

5. Find books around you
Browse popular books and find nearby bookstores and libraries.


Quote Drawer takes care of your records
• Books, quotes, notes, and reading logs are stored only on your device by default.
• Captured page photos and voice-memo recordings are not kept after processing.
• AI is used only when you choose the provider and the content to send.
• With Apple on-device AI, tags and short summaries are processed on your iPhone.
• No tracking for advertising.
• Some AI features need an API key that you enter yourself.
```

## App Review Notes

```text
Version 1.1.0 adds Japanese and English interfaces, vertical Japanese page recognition, language-aware book and place search, a Japanese popular-books list based on Rakuten Books sales order, and optional Apple on-device AI for tags and short summaries. No account creation, login, or in-app purchase is required.

To change the app language: Insights tab → Settings → Language (Device, Korean, Japanese, English). It applies immediately without restarting.

To try Apple on-device AI: on an Apple Intelligence device with iOS 26 or later, open Insights → Settings → Apple AI → "Tags and short summaries" and choose "Apple on-device AI". Captured excerpts then get up to five tags generated on the device, and the Insights "Summary" preset produces a short summary of the selected excerpts. Text is not sent to a server for these tasks. If the Apple model is still downloading or updating, the app saves the excerpt and shows guidance instead of an error. Private Cloud Compute is disabled in this build. If Apple AI fails, the app never falls back to an external AI provider automatically.

To try capture: register a book from the Books tab, return to the first tab, then capture a page or use the photo icon to import an image. Draw an underline or rectangle to recognize and save the selected text automatically, or use the save-all control. Vertical Japanese pages can be selected with a vertical stroke.

Widgets, external AI (user's own API key with content-transfer consent), and the existing local data handling are unchanged from 1.0.2.
```

## 확인 필요 (API로 처리하지 않는 항목)

- App Privacy: 새 수집 항목은 없다(Apple 기기 내 AI는 서버 전송 없음, PCC 비활성). 기존 답변 유지.
- 공개 개인정보 처리방침 페이지(https://bzogak.aib.vote/privacy)에는 Apple 기기 내 AI 단락이 아직 없다. 서버 전송이 없는 처리라 심사 차단 사유는 아니지만 웹 배포 때 맞춘다.

## 제출 기록

| 항목 | 값 |
|---|---|
| 소스 | `release/1.1.0` `6d885c1` (push 안 함) |
| 버전(빌드) | 1.1.0 (7), 앱·위젯 동일, 최소 iOS 17.0 |
| 업로드 | 2026-12-04 21:04 KST, `xcodebuild -exportArchive` (destination=upload) |
| Build ID | `0425bc8a-81da-40a5-b519-3fc3ca2af769`, 21:06 KST `VALID` |
| appStoreVersion | `5a4b5042-a631-4ecb-9986-83ef2f5b74e8`, releaseType `AFTER_APPROVAL` |
| reviewSubmission | `80eadb69-2ebc-4be9-9ee5-eb82874cafa1`, 2026-12-04 21:09 KST 제출, `WAITING_FOR_REVIEW` |
| 스토어 언어 | ko(설명 1줄 추가·새 기능 교체), ja·en-US 신규(이름·부제·설명·키워드·새 기능) |

검증: 테스트 9묶음(AppleAI, CommunityRankings, LegacyCredentialCleanup, LibraryBackupCodec, LibraryContentRevision, LocalOCRCorrection, OCRDocumentRecognition, Widgets, Localization 583항목) 통과. 서명 Archive의 번들 버전·팀·App Group·PCC 플래그 부재 확인. iPhone 16 Pro Max(iOS 27.2.1)에서 일본어·한국어 촬영의 기기 내 AI 교정·태그는 같은 소스의 Debug 빌드로 확인했다(이 Release 빌드 자체의 실기기 설치는 하지 않음).

미검증: `CommunityAPI` 서버 테스트(이번 배포에서 서버 변경 없음), Mac의 `--live` 모델 회귀(모델 업데이트 중).

경고: `onnxruntime.framework` dSYM 누락으로 심볼 업로드 경고(이전 배포와 동일).

배포 중 문제: 첫 export가 `Copy failed`. Xcode가 `/usr/bin/rsync -8aPhhE` 를 실행하는데 수신 측이 PATH 앞의 MacPorts `rsync` 3.4.1(`/opt/local/bin`)로 떠서 `-E`(확장 속성)를 거부했다. `PATH=/usr/bin:/bin:...` 로 재실행해 해결. 실패 시도는 업로드 전 단계라 원격 빌드가 생기지 않았음을 API로 확인했다.

승인 후 자동 공개되므로 `READY_FOR_SALE` 전환은 Apple 심사 결과에 달려 있다.
