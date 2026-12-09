import CoreGraphics
import Foundation

/// A box selects whole lines; sentences it cuts through and running heads in the margin must not be saved.
enum BoxSelectionTests {
    static func run() throws {
        // Horizontal page in Vision coordinates (y grows upward), one row every 0.04.
        func line(_ id: String, _ text: String, _ row: Int, x: CGFloat = 0.1, width: CGFloat = 0.8) -> CameraRecognizedTextLine {
            CameraRecognizedTextLine(id: id, text: text, boundingBox: CGRect(x: x, y: 0.85 - CGFloat(row) * 0.04, width: width, height: 0.025),
                                     readingIndex: row, isVertical: false)
        }
        let body = [
            line("0", "앞 문장은 위에서 시작해서 여러 줄로 길게", 0),
            line("1", "이어지다가 이 줄 앞에서 끝난다. 원하는 문장은", 1),
            line("2", "바로 여기서 시작해 두 줄에 걸쳐 이어지다", 2),
            line("3", "가 이 줄에서 깔끔하게 끝난다. 다음 문장은 짧다.", 3),
            line("4", "그 뒤 문장은 이 줄에서 시작해 아래로", 4),
            line("5", "계속 이어진다.", 5)
        ]
        func boxed(_ ids: [String], page: [CameraRecognizedTextLine] = body, trimming: OCRBoundaryTrimming = .all) -> String {
            OCRTextAssembler(pageLines: page, selectedLines: page.filter { ids.contains($0.id) }, boundaryTrimming: trimming)
                .assembledText()
        }
        try Runner.require(boxed(["1", "2", "3"]) == "원하는 문장은바로 여기서 시작해 두 줄에 걸쳐 이어지다가 이 줄에서 깔끔하게 끝난다. 다음 문장은 짧다.",
                           "box kept a sentence it cut at the top: \(boxed(["1", "2", "3"]))")
        try Runner.require(boxed(["3", "4"]) == "다음 문장은 짧다.",
                           "box pulled in sentences from lines outside it: \(boxed(["3", "4"]))")
        // Part of one long sentence is all there is: keep it rather than save nothing.
        try Runner.require(boxed(["2"]) == "원하는 문장은바로 여기서 시작해 두 줄에 걸쳐 이어지다가 이 줄에서 깔끔하게 끝난다.",
                           "box inside one sentence lost it: \(boxed(["2"]))")
        // Untrimmed assembly (page reading) keeps whole sentences as before.
        try Runner.require(boxed(["3", "4"], trimming: .none).hasPrefix("원하는 문장은"), "untrimmed assembly changed")
        try Runner.require(boxed(["4", "5"]) == "그 뒤 문장은 이 줄에서 시작해 아래로계속 이어진다.", "whole boxed sentence dropped")
        // A sentence running on to the next page is cut by the page, not the box: keep it for continuation.
        let openPage = Array(body.prefix(5))
        try Runner.require(boxed(["3", "4"], page: openPage, trimming: .leading) == "다음 문장은 짧다. 그 뒤 문장은 이 줄에서 시작해 아래로",
                           "first-page continuation lost the sentence running off the page: \(boxed(["3", "4"], page: openPage, trimming: .leading))")
        print("PASS box selection: cut sentences dropped, single sentence and page-end continuation kept")

        let pageBox = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        func margin(_ id: String, _ text: String, y: CGFloat, x: CGFloat, width: CGFloat) -> CameraRecognizedTextLine {
            CameraRecognizedTextLine(id: id, text: text, boundingBox: CGRect(x: x, y: y, width: width, height: 0.022), readingIndex: -1, isVertical: false)
        }
        func kept(_ extra: [CameraRecognizedTextLine]) -> [String] {
            let page = extra + body
            return OCRPageMarginMetadataFilter.bodyLines(from: page, referenceLines: page, pageBoundingBox: pageBox)
                .filter { line in extra.contains { $0.id == line.id } }
                .map(\.text)
        }
        // Far from the body: page number and title on one line, or a book title alone.
        try Runner.require(kept([margin("h", "42 마음의 구조", y: 0.93, x: 0.1, width: 0.3)]).isEmpty, "running head with page number kept")
        try Runner.require(kept([margin("b", "어떤 책 제목", y: 0.02, x: 0.6, width: 0.15)]).isEmpty, "detached book title kept")
        try Runner.require(kept([margin("s", "짧게 끝난다.", y: 0.02, x: 0.1, width: 0.15)]) == ["짧게 끝난다."], "sentence-ending margin line dropped")

        // Close under the body, where only the page number tells a foot from body text.
        let lowBody = (0..<8).map { row in
            CameraRecognizedTextLine(id: "low\(row)", text: "본문 줄 \(row)번은 아래로 이어지고", boundingBox: CGRect(x: 0.1, y: 0.40 - CGFloat(row) * 0.04, width: 0.8, height: 0.025),
                                     readingIndex: row, isVertical: false)
        }
        func keptLow(_ extra: [CameraRecognizedTextLine]) -> [String] {
            let page = lowBody + extra
            return OCRPageMarginMetadataFilter.bodyLines(from: page, referenceLines: page, pageBoundingBox: pageBox)
                .filter { line in extra.contains { $0.id == line.id } }
                .map(\.text)
        }
        try Runner.require(keptLow([margin("f", "마음의 구조 43", y: 0.08, x: 0.15, width: 0.25)]).isEmpty, "running foot with page number kept")
        // Read as separate lines on the page number's row; "3장" keeps 3 from reading as a page number.
        try Runner.require(keptLow([margin("n", "128", y: 0.08, x: 0.8, width: 0.04), margin("t", "3장 마음의 구조", y: 0.08, x: 0.15, width: 0.2)]).isEmpty,
                           "title on the page number's row kept")
        try Runner.require(keptLow([margin("t", "3장 마음의 구조", y: 0.08, x: 0.15, width: 0.2)]) == ["3장 마음의 구조"],
                           "short line close to the body dropped without a page number")
        try Runner.require(keptLow([margin("w", "본문처럼 긴 줄이 쪽 번호로 끝나면 42", y: 0.08, x: 0.1, width: 0.8)]) == ["본문처럼 긴 줄이 쪽 번호로 끝나면 42"],
                           "full-width body line dropped for a trailing number")
        // A paragraph starting after a blank line at the page foot and running on to the next page.
        try Runner.require(keptLow([margin("p", "새 문단의 첫 줄이 다음 쪽으로 이어지고", y: -0.01, x: 0.1, width: 0.8)]) == ["새 문단의 첫 줄이 다음 쪽으로 이어지고"],
                           "full-width line after a paragraph gap dropped as a running foot")
        // The running head no longer merges into the first sentence when the box starts at the page top.
        let headed = [margin("h", "42 마음의 구조", y: 0.93, x: 0.1, width: 0.3)] + body
        let headedBody = OCRPageMarginMetadataFilter.bodyLines(from: headed, referenceLines: headed, pageBoundingBox: pageBox)
        let selection = OCRPageMarginMetadataFilter.bodyLines(from: headed.filter { ["h", "0", "1"].contains($0.id) },
                                                              referenceLines: headed, pageBoundingBox: pageBox)
        let topBox = OCRTextAssembler(pageLines: headedBody, selectedLines: selection, boundaryTrimming: .all).assembledText()
        try Runner.require(!topBox.contains("마음의 구조"), "running head merged into the first sentence: \(topBox)")
        print("PASS running heads: page number lines, titles beside or apart from them, body at the edge kept")

        // A photo of one page that catches the facing page's edge: its cut number must not win.
        func ref(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat) -> PageReferenceLine {
            PageReferenceLine(text: text, boundingBox: CGRect(x: x, y: y, width: width, height: 0.017))
        }
        let pageBody = (0..<8).map { ref("본문 줄이 이어진다", x: 0.19, y: 0.85 - CGFloat($0) * 0.1, width: 0.6) }
        let facing = (0..<4).map { ref("옆쪽", x: 0.86, y: 0.85 - CGFloat($0) * 0.1, width: 0.14) }
        let photo = pageBody + facing + [ref("072", x: 0.23, y: 0.07, width: 0.04), ref("2", x: 0.98, y: 0.07, width: 0.02)]
        let inferred = PageReferenceInference.inferredPageReference(from: photo)
        try Runner.require(inferred == "p.72", "facing page's cut number chosen over the page's own: \(inferred ?? "nil")")
        // Only the facing page's number visible: no number beats a wrong one.
        let onlyFacing = pageBody + facing + [ref("25", x: 0.96, y: 0.07, width: 0.03)]
        try Runner.require(PageReferenceInference.inferredPageReference(from: onlyFacing) == nil, "facing page's number saved as this page's")
        // A number beside the body column (outer margin) is still this page's.
        let margin = pageBody + [ref("73", x: 0.81, y: 0.07, width: 0.03)]
        try Runner.require(PageReferenceInference.inferredPageReference(from: margin) == "p.73", "page number beside the body column dropped")
        print("PASS page reference: facing page numbers ignored, own number beside the body kept")
    }
}
