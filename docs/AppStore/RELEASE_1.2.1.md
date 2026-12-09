# 1.2.1 (9) 배포

기준일: 2026-12-09. 소스: main `78f6e7d` + 버전 올림(`release/1.2.1` `298494e`). 아래 새 기능 문구는 사용자 확인 후 그대로 API로 반영·제출했다. 공개 방식: 승인 후 자동 공개(AFTER_APPROVAL, 1.2.0과 동일).

## 범위

- 1.2.0 (8) 이후 main의 앱 변경 전부:
  - 박스 선택에서 잘린 앞뒤 문장 제외, 쪽 번호 옆 머리글·꼬리글 제외(#34)
  - 사진 한 장에서 여러 곳 하이라이트, 지우개로 하나씩 되돌리기, 핀치 확대, 좁은 네모 인식, 옆 페이지 쪽 번호 오인 수정(#35)
- #33은 공개 웹사이트 문서라 앱과 무관하다.
- 스토어 설명·키워드·스크린샷은 바꾸지 않는다. 새로운 기능(whatsNew)만 3개 언어로 교체한다.

## 새로운 기능 (whatsNew)

### ko

```text
# 기능 추가
• 찍은 사진 한 장에서 여러 곳을 그어 한 번에 저장합니다. 떨어진 곳 사이에는 (중략)이 들어갑니다
• 지우개를 누르면 마지막에 그은 곳부터 하나씩 지웁니다
• 두 손가락으로 사진을 확대해 작은 글씨도 정확히 그을 수 있습니다 (두 번 탭하면 원래 크기)

# 버그 수정 및 개선
• 한 줄에 딱 붙여 그린 네모를 밑줄로 인식하던 문제 수정
• 네모에 일부만 걸친 앞뒤 문장이 함께 저장되던 문제 수정
• 쪽 번호 옆 머리글·책 제목이 글조각에 섞이거나 옆 페이지 쪽 번호를 잘못 읽던 문제 수정
```

### ja

```text
# 新機能
• 撮影した1枚の写真で複数の箇所に線を引き、まとめて保存できます。離れた箇所の間には（中略）が入ります
• 消しゴムを押すと、最後に引いた箇所から1つずつ消せます
• 2本指で写真を拡大して、小さな文字にも正確に線を引けます（ダブルタップで元のサイズ）

# 不具合修正と改善
• 1行にぴったり沿って描いた四角が下線として認識される問題を修正
• 四角に一部だけかかった前後の文まで保存される問題を修正
• ページ番号の横の柱・書名が引用に混ざったり、隣のページのページ番号を読み取ったりする問題を修正
```

### en-US

```text
New
• Highlight several places on one photo and save them together. "[…]" marks the text skipped between them
• The eraser now removes your highlights one at a time, starting with the last one
• Pinch to zoom into the photo to mark small text precisely (double-tap to reset)

Fixes and improvements
• A box drawn tightly around one line is no longer mistaken for an underline
• Sentences only partly inside a box are no longer saved with it
• Running heads and book titles next to the page number are no longer mixed into quotes, and the facing page's number is no longer read as this page's
```

## 제출 기록

- 검증: `Tests/*/run.sh` 12묶음 + `Tests/Localization/check.py`(588항목) 통과. Release Archive: 앱·위젯 1.2.1 (9), 최소 iOS 17.0, 팀 9BF5ZBVYYF, App Group `group.vote.aib.bzogak`, `BZOGAKPCCEnabled` 없음.
- 업로드 2026-12-09 22:47 KST → `VALID`. build `260976d9-fef7-4e7f-b6a3-49778b3eeef7`.
- 버전 `95c6ecd4-4f12-4285-a9b4-144ecb2e1d5a` 생성(build 연결 + `releaseType=AFTER_APPROVAL`). ko·ja·en-US 새 기능 교체 후 다시 읽어 일치 확인. 설명·키워드·심사 메모는 1.2.0에서 복사된 그대로.
- reviewSubmission `008e2351-5d89-447c-aad8-6790c0a30dab` 제출 2026-12-09 13:51 UTC → `WAITING_FOR_REVIEW`.
- 미검증: 실제 책을 실기기 카메라로 찍어 여러 곳 저장·좁은 네모·머리글 제외를 확인하지는 못했다(합성 페이지로 시뮬레이터·실기기 설치 확인까지).
