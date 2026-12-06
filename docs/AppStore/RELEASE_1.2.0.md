# 1.2.0 (8) 배포

기준일: 2026-12-06. 소스: main `1f7a4e6` + 버전 올림(`release/1.2.0`). 공개 방식: 승인 후 자동 공개(AFTER_APPROVAL, 1.1.0과 동일) — 사용자 확인 대기.

## 범위

- 1.1.0 (7) 이후 main의 변경 전부:
  - 이미 표시한 형광펜·밑줄·옆줄 자동 제안(#29, #30, 후속 수정)
  - 같은 책 글조각의 쪽 번호 정렬(#31)
  - 직접 줄 긋기의 문장 범위를 글 덩어리 안으로 제한(#31)
- 스토어 설명·키워드·스크린샷은 바꾸지 않는다. 새로운 기능(whatsNew)만 3개 언어로 교체한다.
- 자동 제안은 iOS 26 이상에서만 동작한다(앱 최소 iOS 17).

## 새로운 기능 (whatsNew)

### ko

```text
# 기능 추가
• 형광펜이나 밑줄을 친 책 페이지를 찍으면 표시한 부분을 찾아 제안합니다. "표시한 글 저장"을 누르면 한 번에 저장됩니다 (iOS 26 이상, 인사이트 → 설정 → 이미 표시한 부분 찾기에서 끌 수 있음)
• 같은 책의 글조각을 쪽 번호가 큰 순서로 정렬합니다 (쪽 번호가 없는 글조각은 맨 위)

# 버그 수정 및 개선
• 줄을 그어 문장을 고를 때 도표 제목·라벨이나 옆 페이지 글이 함께 선택되던 문제 수정
```

### ja

```text
# 新機能
• 蛍光ペンや下線を引いた本のページを撮影すると、マークした箇所を見つけて提案します。「マークを保存」でまとめて保存できます（iOS 26以降。インサイト → 設定 → マーク済みの箇所を探す でオフにできます）
• 同じ本の引用をページ番号の大きい順に並べます（ページ番号のない引用は一番上）

# 不具合修正と改善
• 線を引いて文を選ぶとき、図のタイトル・ラベルや隣のページの文まで選ばれる問題を修正
```

### en-US

```text
New
• Photograph a page you have already highlighted or underlined, and the app finds your marks and suggests them. Tap "Save marks" to save them at once (iOS 26 or later; turn off in Insights → Settings → Find existing marks)
• Quotes from the same book are sorted by page number, highest first (quotes without a page number stay on top)

Fixes and improvements
• Fixed figure titles, labels or text from the facing page being selected along with the sentence you underline
```

## 제출 기록

(제출 후 채움)
