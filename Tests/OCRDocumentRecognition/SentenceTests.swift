import Foundation

enum SentenceTests {
    static func run() throws {
        func line(_ id: String, _ text: String, _ x: CGFloat, _ y: CGFloat, vertical: Bool = false) -> OCRSentenceSelectionLine {
            let boxes = Array(text).enumerated().map { offset, _ -> CGRect? in
                CGRect(x: x + (vertical ? 0 : CGFloat(offset) * 10),
                       y: y + (vertical ? CGFloat(offset) * 10 : 0), width: 10, height: 10)
            }
            return OCRSentenceSelectionLine(id: id, text: text,
                rect: CGRect(x: x, y: y, width: vertical ? 10 : CGFloat(text.count) * 10,
                             height: vertical ? CGFloat(text.count) * 10 : 10),
                isVertical: vertical, characterBoxes: boxes)
        }
        func selected(_ lines: [OCRSentenceSelectionLine], _ points: [CGPoint]) -> String {
            OCRSentenceSelector.select(lines: lines, points: points).map { slice in
                let source = lines.first { $0.id == slice.lineID }!
                return String(Array(source.text)[slice.range])
            }.joined()
        }
        let korean = line("ko", "첫 문장입니다. 다음 문장입니다.", 0, 40)
        let above = line("above", "위쪽 문장입니다.", 0, 20)
        let below = line("below", "아래 문장입니다.", 0, 60)
        let page = [above, korean, below]
        try Runner.require(selected(page, [CGPoint(x: 5, y: 47), CGPoint(x: 65, y: 47)]) == "첫 문장입니다.", "Korean neighbor or second sentence leaked")
        try Runner.require(selected(page, [CGPoint(x: 100, y: 45), CGPoint(x: 165, y: 45)]) == "다음 문장입니다.", "second sentence could not be targeted")
        try Runner.require(selected(page, [CGPoint(x: 5, y: 35), CGPoint(x: 65, y: 35)]) == "위쪽 문장입니다.", "underline in line gap should select the preceding line")
        for y: CGFloat in [50, 52, 54, 55, 57, 59] {
            try Runner.require(selected(page, [CGPoint(x: 5, y: y), CGPoint(x: 65, y: y)]) == "첫 문장입니다.", "underline rejected or selected next row at y=\(y)")
        }
        try Runner.require(selected(page, [CGPoint(x: 5, y: 62), CGPoint(x: 65, y: 62)]) == "아래 문장입니다.", "stroke on next row ink should select that row")
        let ja = line("ja", "本を読みます。次の文です。", 80, 0, vertical: true)
        let neighbor = line("ja-neighbor", "隣の文章です。", 60, 0, vertical: true)
        try Runner.require(selected([ja, neighbor], [CGPoint(x: 84, y: 5), CGPoint(x: 84, y: 60)]) == "本を読みます。", "Japanese neighboring column leaked")
        try Runner.require(selected([ja, neighbor], [CGPoint(x: 84, y: 120), CGPoint(x: 84, y: 80)]) == "次の文です。", "upward Japanese second sentence failed")
        try Runner.require(selected([ja, neighbor], [CGPoint(x: 75, y: 5), CGPoint(x: 75, y: 55)]) == "隣の文章です。", "vertical margin stroke should select preceding column")
        let continuation = [line("first", "これは長い", 80, 0, vertical: true), line("second", "一つの文です。別の文です。", 60, 0, vertical: true)]
        try Runner.require(selected(continuation, [CGPoint(x: 85, y: 0), CGPoint(x: 85, y: 45)]) == "これは長い一つの文です。", "cross-column sentence expansion failed")
        // A page whose last paragraph runs on to the next page (no full stop), followed by
        // a figure title and labels that have no full stops either, plus the facing page.
        let figurePage = [
            line("body-1", "첫 문장입니다. 둘째 문장은 이렇게", 0, 0),
            line("body-2", "다음 쪽으로 계속 이어지는 중이고", 0, 20),
            line("body-3", "마침표 없이 이 쪽이 끝난다", 0, 40),
            line("facing-1", "옆쪽 본문", 400, 20),
            line("facing-2", "옆쪽 둘째 줄", 400, 40),
            line("figure-title", "그림 3 마음이 움직이는 순서", 0, 80),
            line("label-1", "입력", 10, 105),
            line("label-2", "처리 단계", 60, 105),
            line("label-3", "결과 요약", 10, 120)
        ]
        let figureSlices = OCRSentenceSelector.select(lines: figurePage, points: [CGPoint(x: 5, y: 47), CGPoint(x: 120, y: 47)])
        try Runner.require(figureSlices.map(\.lineID) == ["body-1", "body-2", "body-3"],
                           "unterminated paragraph leaked into figure or facing page: \(figureSlices.map(\.lineID))")
        try Runner.require(selected(figurePage, [CGPoint(x: 5, y: 47), CGPoint(x: 120, y: 47)])
                           == "둘째 문장은 이렇게다음 쪽으로 계속 이어지는 중이고마침표 없이 이 쪽이 끝난다",
                           "unterminated paragraph sentence was cut inside its block")
        // An indented first line and a short last line share no horizontal extent, but they
        // are one paragraph whichever of the two the stroke lands on.
        let indented = [line("indent-1", "들여 쓴 첫 줄이 길게 이어지며 다음 줄로 넘어가", 20, 0), line("indent-2", "끝.", 0, 20)]
        for points in [[CGPoint(x: 30, y: 7), CGPoint(x: 200, y: 7)], [CGPoint(x: 0, y: 27), CGPoint(x: 28, y: 27)]] {
            let ids = OCRSentenceSelector.select(lines: indented, points: points).map(\.lineID)
            try Runner.require(ids == ["indent-1", "indent-2"], "indented paragraph split from its short last line: \(ids)")
        }
        let decimal = line("decimal", "값은 3.14입니다. 다음 문장입니다.", 0, 0)
        try Runner.require(selected([decimal], [CGPoint(x: 5, y: 5), CGPoint(x: 90, y: 5)]) == "값은 3.14입니다.", "decimal split sentence")
        let quote = line("quote", "「本を読む。」次の文です。", 0, 0)
        try Runner.require(selected([quote], [CGPoint(x: 5, y: 5), CGPoint(x: 55, y: 5)]) == "「本を読む。」", "closing quote dropped")
        let noGeometry = OCRSentenceSelectionLine(id: korean.id, text: korean.text, rect: korean.rect, isVertical: false, characterBoxes: [])
        try Runner.require(selected([noGeometry], [CGPoint(x: 5, y: 45), CGPoint(x: 65, y: 45)]).isEmpty, "missing glyph geometry should not guess")
        try Runner.require(selected([korean], [CGPoint(x: 0, y: 45), CGPoint(x: 180, y: 45)]).isEmpty, "two equally touched sentences should not be saved together")
        let slices = OCRSentenceSelector.select(lines: [korean], points: [CGPoint(x: 100, y: 45), CGPoint(x: 165, y: 45)])
        guard let slice = slices.first, let fragment = OCRSentenceSelector.fragment(text: korean.text, characterBoxes: korean.characterBoxes, lineRect: korean.rect, range: slice.range) else {
            throw TestFailure.assertion("selected sentence could not form snapshot")
        }
        try Runner.require(fragment.text == "다음 문장입니다." && fragment.rect.minX == CGFloat(slice.range.lowerBound) * 10,
                           "stored text and highlight source range differ")
        try Runner.require(fragment.rect.width == CGFloat(slice.range.count) * 10, "highlight extends past sentence")
        try Runner.require(OCRSentenceSelector.fragment(text: korean.text, characterBoxes: [], lineRect: korean.rect, range: slice.range) == nil,
                           "missing geometry produced a misleading highlight")
        print("PASS sentence targeting: Korean/Japanese, neighbors, cross-column, text block, indent, quotes, decimals, ambiguity")
    }
}
