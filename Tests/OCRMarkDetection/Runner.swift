import AppKit
import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum TestFailure: Error { case assertion(String) }

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestFailure.assertion(message) }
}

/// Regression tests for reader-made marks: selection rules (pure) and the detector on synthetic pages
/// recognized by the real Vision document engine. Marks are drawn from Vision's own glyph boxes, like a reader would.
@main
struct Runner {
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        try selectionRules()
        guard #available(macOS 26.0, *) else { throw TestFailure.assertion("Requires macOS 26 or newer") }
        try await syntheticPages()
        if CommandLine.arguments.count > 2 {
            try await privatePhoto(path: CommandLine.arguments[2])
        }
    }

    // MARK: - Pure selection rules

    static func selectionRules() throws {
        func select(_ texts: [String], marked: [String: String]) -> String {
            // `marked` maps a line index to the exact substring a reader marked on that line.
            let lines = texts.enumerated().map { OCRMarkSelectionLine(id: String($0.offset), text: $0.element) }
            var flags: [String: [Bool]] = [:]
            for (id, phrase) in marked {
                let text = texts[Int(id)!]
                var line = Array(repeating: false, count: text.count)
                let range = text.range(of: phrase)!
                let lower = text.distance(from: text.startIndex, to: range.lowerBound)
                for index in lower..<(lower + phrase.count) { line[index] = true }
                flags[id] = line
            }
            let passages = OCRMarkSelection.passages(lines: lines, marks: flags)
            return OCRElision.joined(passages.map { passage in
                OCRLineJoiner.joined(passage.slices.map { slice in
                    String(Array(lines.first { $0.id == slice.lineID }!.text)[slice.range])
                })
            })
        }

        // Korean line wraps join without a space, as everywhere else in capture (`OCRLineJoiner`).
        let page = ["오늘은 도서관에서 오래된 책을 읽었다. 창가에 앉아", "마음에 남는 문장을 천천히 옮겨 적었다."]
        try require(select(page, marked: ["1": "마음에 남는 문장을 천천히 옮겨 적었다"]) ==
            "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다.", "≥70% of a sentence must expand to the whole sentence")
        try require(select(page, marked: ["0": "오늘은 도서관"]) == "오늘은 도서관에서",
                    "a partly marked word is completed; < 70% of the sentence stays a phrase")
        try require(select(page, marked: ["0": "은 도서관에서"]) == "도서관에서",
                    "a word touched by one glyph is dropped")
        try require(select(page, marked: ["0": "오늘은 도서관에서", "1": "옮겨 적었다."]) ==
            "오늘은 도서관에서 (중략) 옮겨 적었다.", "separate passages join with the Korean elision marker")
        try require(select(page, marked: ["0": "창가에 앉아", "1": "마음에 남는"]) == "창가에 앉아마음에 남는",
                    "a mark continuing on the next line is one passage")
        try require(select(page, marked: ["0": "오"]) == "", "a single marked glyph is noise")
        // A reader who lifts the pen inside one sentence still marked most of it: coverage counts every run together.
        // "마음에 남는 문장을" (8/17) and "옮겨 적었다." (6/17) are each < 70%, together 82%.
        let liftedLine = "마음에 남는 문장을 천천히 옮겨 적었다."
        var liftedFlags = Array(repeating: false, count: liftedLine.count)
        for phrase in ["마음에 남는 문장을", "옮겨 적었다."] {
            let range = liftedLine.range(of: phrase)!
            let lower = liftedLine.distance(from: liftedLine.startIndex, to: range.lowerBound)
            for index in lower..<(lower + phrase.count) { liftedFlags[index] = true }
        }
        let lifted = OCRMarkSelection.passages(lines: [OCRMarkSelectionLine(id: "0", text: liftedLine)], marks: ["0": liftedFlags])
        try require(lifted.count == 1 && lifted[0].slices.map { String(Array(liftedLine)[$0.range]) } == [liftedLine],
                    "runs that together cover ≥70% of one sentence save the whole sentence without an elision: \(lifted)")
        try require(select(["生産性の飛躍はそれ自体では私たちを自由にしない。", "それが教訓だ。"],
                           marked: ["0": "生産性の飛躍はそれ自体では私たちを自由に"]) == "生産性の飛躍はそれ自体では私たちを自由にしない。",
                    "Japanese sentence expansion")
        try require(select(["I wrote down a sentence to remember. Then I left."], marked: ["0": "rote down a sente"]) ==
            "wrote down a sentence", "English word snapping")
        try require(OCRElision.joined(["今日は本を読む", "明日も読む"]) == "今日は本を読む （中略） 明日も読む", "Japanese marker")
        try require(OCRElision.joined(["Read this", "and this"]) == "Read this […] and this", "English marker")
        try require(OCRElision.joined(["하나뿐"]) == "하나뿐", "single passage has no marker")

        var gap: [Bool] = [true, true, false, true, true, false, false, true]
        OCRMarkDetector.fillSmallGaps(&gap, characters: Array("ab cdefg"))
        try require(gap == [true, true, true, true, true, false, false, true], "one skipped glyph joins; two do not")
        print("PASS selection rules: word snap, 70% sentence expansion, line continuation, elision markers")
    }

    // MARK: - Synthetic pages

    struct Page {
        let image: CGImage
        let lines: [OCRDocumentLine]
    }

    static func render(_ texts: [String], paper: NSColor = .white, ink: NSColor = .black,
                       size: CGSize = CGSize(width: 1400, height: 520), fontSize: CGFloat = 40, lineSpacing: CGFloat = 1.9,
                       extra: ((CGContext) -> Void)? = nil) -> CGImage {
        let image = NSImage(size: size)
        image.lockFocus()
        paper.setFill()
        NSRect(origin: .zero, size: size).fill()
        for (index, text) in texts.enumerated() {
            (text as NSString).draw(at: NSPoint(x: 60, y: size.height - 110 - CGFloat(index) * fontSize * lineSpacing), withAttributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: ink
            ])
        }
        if let extra, let context = NSGraphicsContext.current?.cgContext { extra(context) }
        image.unlockFocus()
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    @available(macOS 26.0, *)
    static func recognize(_ image: CGImage) async throws -> Page {
        Page(image: image, lines: try await OCRDocumentRecognizer.recognize(in: image))
    }

    /// Draws marks in pixel space (origin bottom-left, like Vision's normalized boxes) onto a copy of the page.
    static func marked(_ page: Page, draw: (CGContext, (String, String) -> [CGRect]) -> Void) -> CGImage {
        let width = page.image.width, height = page.image.height
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(page.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func boxes(_ lineText: String, _ phrase: String) -> [CGRect] {
            guard let line = page.lines.first(where: { $0.text.contains(lineText) }),
                  let range = line.text.range(of: phrase) else { return [] }
            let lower = line.text.distance(from: line.text.startIndex, to: range.lowerBound)
            return line.characterBoxes[lower..<(lower + phrase.count)].compactMap { $0 }.map {
                CGRect(x: $0.minX * CGFloat(width), y: $0.minY * CGFloat(height),
                       width: $0.width * CGFloat(width), height: $0.height * CGFloat(height))
            }
        }
        draw(context, boxes)
        return context.makeImage()!
    }

    /// A page the reader marked before drawing the text: highlighter bands behind "창가에 앉아" and the next
    /// sentence, and a slightly slanted blue pen line under the last line.
    static func highlighterAndPenPage(_ lines: [String]) -> CGImage {
        let size = CGSize(width: 1400, height: 1000)
        let font = NSFont.systemFont(ofSize: 40)
        func origin(_ index: Int) -> NSPoint { NSPoint(x: 60, y: size.height - 200 - CGFloat(index) * 76) }
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedRed: 0.98, green: 0.97, blue: 0.94, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor(calibratedRed: 1, green: 0.93, blue: 0.3, alpha: 0.75).setFill()
        let head = "오늘은 도서관에서 오래된 책을 읽었다. "
        NSRect(x: origin(0).x + width(head), y: origin(0).y + 4, width: width(lines[0]) - width(head), height: 44).fill()
        NSRect(x: origin(1).x, y: origin(1).y + 4, width: width("마음에 남는 문장을 천천히 옮겨 적었다."), height: 44).fill()
        for (index, text) in lines.enumerated() {
            (text as NSString).draw(at: origin(index), withAttributes: [.font: font, .foregroundColor: NSColor.black])
        }
        let pen = NSBezierPath()
        pen.lineWidth = 4
        pen.lineCapStyle = .round
        pen.move(to: NSPoint(x: origin(3).x, y: origin(3).y + 2))
        pen.line(to: NSPoint(x: origin(3).x + width(lines[3]), y: origin(3).y - 3))
        NSColor(calibratedRed: 0.15, green: 0.3, blue: 0.85, alpha: 1).setStroke()
        pen.stroke()
        image.unlockFocus()
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    /// Mirrors CameraTextScanner.prepareImportedPhoto: a 1440×2560 white frame with the photo fitted into
    /// the visible stage (width / 0.76) and centred.
    static func importedPhotoFrame(_ photo: CGImage) -> CGImage {
        let size = CGSize(width: 1440, height: 2560)
        let scale = min(size.width / CGFloat(photo.width), (size.width / 0.76) / CGFloat(photo.height))
        let drawn = CGSize(width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        context.draw(photo, in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                       width: drawn.width, height: drawn.height))
        return context.makeImage()!
    }

    static func union(_ boxes: [CGRect], _ label: String = #function, line: Int = #line) -> CGRect {
        guard let first = boxes.first else {
            print("FAIL no glyph boxes for the phrase to mark (Runner.swift:\(line))")
            exit(1)
        }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    @available(macOS 26.0, *)
    /// `padding` scales every character box's height about its centre, the way Vision pads them on some photos
    /// (2026-12-06 device photo: 81px boxes around ~30px glyphs).
    static func quote(_ image: CGImage, padding: CGFloat = 1) async throws -> (text: String, detections: [OCRMarkDetection]) {
        let lines = try await OCRDocumentRecognizer.recognize(in: image)
        let markLines = lines.enumerated().map {
            OCRMarkLine(id: String($0.offset), text: $0.element.text, isVertical: $0.element.isVertical,
                        characterBoxes: $0.element.characterBoxes.map { box in
                            box.map { $0.insetBy(dx: 0, dy: -$0.height * (padding - 1) / 2) }
                        })
        }
        let detections = OCRMarkDetector.detect(in: image, lines: markLines)
        let passages = OCRMarkSelection.passages(
            lines: markLines.map { OCRMarkSelectionLine(id: $0.id, text: $0.text) },
            marks: Dictionary(uniqueKeysWithValues: detections.map { ($0.lineID, $0.marked) })
        )
        let text = OCRElision.joined(passages.map { passage in
            OCRLineJoiner.joined(passage.slices.map { slice in
                String(Array(markLines.first { $0.id == slice.lineID }!.text)[slice.range])
            })
        })
        return (text, detections)
    }

    @available(macOS 26.0, *)
    static func syntheticPages() async throws {
        let korean = [
            "오늘은 도서관에서 오래된 책을 읽었다. 창가에 앉아",
            "마음에 남는 문장을 천천히 옮겨 적었다. 바람이",
            "불어와 책장이 넘어갔다. 나는 처음으로 돌아가",
            "마지막 문장을 한 번 더 읽었다."
        ]
        let plain = try await recognize(render(korean))
        try require(OCRLineJoiner.joined(plain.lines.map(\.text)) == OCRLineJoiner.joined(korean),
                    "synthetic Korean page not recognized exactly: \(plain.lines.map(\.text))")

        // Negatives first: unmarked pages must not produce any suggestion.
        for (name, image) in [
            ("plain", plain.image),
            ("warm tinted paper", render(korean, paper: NSColor(calibratedRed: 0.97, green: 0.9, blue: 0.76, alpha: 1))),
            ("blue print", render(korean, ink: NSColor(calibratedRed: 0.1, green: 0.25, blue: 0.65, alpha: 1))),
            ("page number ornament", render(korean, extra: { context in
                ("12" as NSString).draw(at: NSPoint(x: 680, y: 22), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
                context.setStrokeColor(NSColor.black.cgColor)
                context.setLineWidth(2)
                context.strokeEllipse(in: CGRect(x: 664, y: 14, width: 56, height: 38))
            })),
            ("cropped facing page under a finger", render(korean, extra: { context in
                for (index, sliver) in ["인간은", "증기기", "엔진을", "로 인간"].enumerated() {
                    (sliver as NSString).draw(at: NSPoint(x: 1230, y: 410 - CGFloat(index) * 76), withAttributes: [
                        .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black
                    ])
                }
                context.setFillColor(CGColor(red: 0.93, green: 0.72, blue: 0.6, alpha: 0.9))
                context.fillEllipse(in: CGRect(x: 1270, y: 150, width: 200, height: 160))
            }))
        ] {
            let result = try await quote(image)
            try require(result.detections.isEmpty && result.text.isEmpty, "\(name): false marks \(result.detections)")
        }
        print("PASS no false marks: plain, warm tinted paper, coloured print, page-number ornament, facing-page sliver under a finger")

        // Printed layout is not a reader's mark (2026-12-06 device photos: every box border right under a diagram label
        // and the box top under a heading read as underlines). Black print is rejected by colour; a box or rule printed
        // in colour only by its shape: it runs on past the text or turns a corner.
        let printBlue = CGColor(red: 0.15, green: 0.3, blue: 0.75, alpha: 1)
        func printedBox(_ colour: CGColor) -> CGImage {
            marked(plain) { context, boxes in
                let text = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다."))
                context.setStrokeColor(colour)
                context.setLineWidth(2)
                context.stroke(CGRect(x: text.minX - text.height * 0.8, y: text.minY - text.height * 0.3,
                                      width: text.width + text.height * 1.6, height: text.height * 1.6))
            }
        }
        func printedRule(_ colour: CGColor) -> CGImage {
            marked(plain) { context, boxes in
                let text = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다."))
                context.setStrokeColor(colour)
                context.setLineWidth(3)
                context.move(to: CGPoint(x: 20, y: text.minY - text.height * 0.25))
                context.addLine(to: CGPoint(x: CGFloat(plain.image.width) - 20, y: text.minY - text.height * 0.25))
                context.strokePath()
            }
        }
        for (name, image) in [
            ("black box border", printedBox(CGColor(gray: 0.1, alpha: 1))),
            ("box border printed in colour", printedBox(printBlue)),
            ("black rule across the page", printedRule(CGColor(gray: 0.1, alpha: 1))),
            ("rule printed in colour across the page", printedRule(printBlue))
        ] {
            let result = try await quote(image)
            try require(result.detections.isEmpty && result.text.isEmpty, "\(name): false marks \(result.detections)")
        }
        print("PASS printed layout is not a mark: box borders and page-wide rules, black and in colour")

        // A diagram page: many short labels sit in the body block's column, and a pen-marked facing-page sliver at the
        // edge. The labels used to drag the body block's typical line length down to the sliver's, so the sliver was
        // kept and its mark suggested (2026-12-06 device photo).
        let diagramSize = CGSize(width: 1400, height: 1000)
        let diagram = render(korean, size: diagramSize, extra: { context in
            for (index, label) in ["기억", "문장", "기록", "독서", "생각", "습관", "메모", "공책"].enumerated() {
                (label as NSString).draw(at: NSPoint(x: 120 + CGFloat(index % 3) * 300, y: 560 - CGFloat(index) * 60),
                                         withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            }
            for (index, sliver) in ["인간은", "증기기", "엔진을", "로 인간"].enumerated() {
                (sliver as NSString).draw(at: NSPoint(x: 1240, y: diagramSize.height - 110 - CGFloat(index) * 76), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black
                ])
            }
            context.setBlendMode(.multiply)
            context.setStrokeColor(CGColor(red: 0.15, green: 0.3, blue: 0.85, alpha: 1))
            context.setLineWidth(3)
            context.setLineCap(.round)
            let y = diagramSize.height - 110 - 2 * 76 + 6
            context.move(to: CGPoint(x: 1236, y: y + 1))
            context.addLine(to: CGPoint(x: 1360, y: y - 1))
            context.strokePath()
        })
        let diagramQuote = try await quote(diagram)
        try require(diagramQuote.detections.isEmpty && diagramQuote.text.isEmpty,
                    "facing-page sliver beside diagram labels: false marks \(diagramQuote.detections)")
        print("PASS a pen-marked facing-page sliver is dropped even when diagram labels shorten the body block's lines")

        // Yellow highlighter over most of one sentence → the whole sentence.
        let highlighted = marked(plain) { context, boxes in
            let band = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다"))
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.25, alpha: 0.85))
            context.fill(band.insetBy(dx: -4, dy: band.height * 0.05))
        }
        let highlight = try await quote(highlighted)
        try require(highlight.text == "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다.", "yellow highlighter: \(highlight.text)")
        try require(highlight.detections.contains { $0.highlighterCount > 0 }, "highlighter not classified")
        print("PASS yellow highlighter → whole sentence: \(highlight.text)")

        // A slanted blue pen line through glyph bottoms on a phrase, plus a pencil line in the gap under the
        // last sentence. Pencil and black pen are out of scope (2026-12-06 user decision: on a photo they cannot be
        // told from printed rules), so only the pen phrase is suggested.
        let underlined = marked(plain) { context, boxes in
            let pen = union(boxes("오늘은 도서관에서", "오늘은 도서관에서"))
            context.setStrokeColor(CGColor(red: 0.12, green: 0.27, blue: 0.62, alpha: 1))
            context.setLineWidth(3)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: pen.minX - 4, y: pen.minY + pen.height * 0.12))
            context.addLine(to: CGPoint(x: pen.maxX + 6, y: pen.minY - pen.height * 0.18))
            context.strokePath()
            let pencil = union(boxes("마지막 문장을", "마지막 문장을 한 번 더 읽었다."))
            context.setStrokeColor(CGColor(gray: 0.5, alpha: 1))
            context.setLineWidth(2)
            context.move(to: CGPoint(x: pencil.minX - 2, y: pencil.minY - pencil.height * 0.15))
            context.addLine(to: CGPoint(x: pencil.maxX + 2, y: pencil.minY - pencil.height * 0.2))
            context.strokePath()
        }
        let underline = try await quote(underlined)
        try require(underline.text == "오늘은 도서관에서", "pen + pencil underline: \(underline.text)")
        print("PASS slanted coloured pen through glyphs is found; a pencil line is not: \(underline.text)")

        // An imported photo: highlighter bands that sit below their own glyphs and spill into the line gaps,
        // plus a blue pen line under the last sentence, letterboxed exactly like the capture screen does.
        // The spill must not read as an underline of the line above (2026-12-05 simulator regression: the false
        // underline share tripped the ruled-paper guard and the real pen line was dropped with it).
        let mixedQuote = try await quote(importedPhotoFrame(highlighterAndPenPage(korean)))
        try require(mixedQuote.text == "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다. (중략) 마지막 문장을 한 번 더 읽었다.",
                    "highlighter spill + pen: \(mixedQuote.text)")
        print("PASS highlighter spilling into the line gap is not an underline; the pen line survives: \(mixedQuote.text)")

        // A hand line that starts in the gap and drifts up into the glyph bottoms, where each black stroke hides it
        // (multiply: blue under black print stays black). 2026-12-06 device photo: the line broke at every stroke
        // and its end ("…시작했다,") was lost.
        let drifting = marked(plain) { context, boxes in
            let line = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다."))
            context.setBlendMode(.multiply)
            context.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.75, alpha: 1))
            context.setLineWidth(3)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: line.minX - 4, y: line.minY - line.height * 0.12))
            context.addLine(to: CGPoint(x: line.maxX + 4, y: line.minY + line.height * 0.3))
            context.strokePath()
        }
        let driftQuote = try await quote(drifting)
        try require(driftQuote.text == "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다.", "pen line hidden under print strokes: \(driftQuote.text)")
        print("PASS pen line drifting into the glyphs is bridged under black strokes: \(driftQuote.text)")

        // Vision pads character boxes far above and below the glyphs on some photos. A pen line low in the gap then sits
        // inside the next line's padded box, and that box top used to cut the band off above it (2026-12-06 device
        // photo: "다 빨리 넘어간다." was missed). The band now stops at the next line's printed glyph top instead.
        let lowInGap = marked(plain) { context, boxes in
            let line = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다."))
            let next = union(boxes("불어와", "불어와 책장이"))
            let y = next.maxY + (line.minY - next.maxY) * 0.3
            context.setBlendMode(.multiply)
            context.setStrokeColor(CGColor(red: 0.15, green: 0.3, blue: 0.85, alpha: 1))
            context.setLineWidth(3)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: line.minX - 4, y: y + 1))
            context.addLine(to: CGPoint(x: line.maxX + 4, y: y - 1))
            context.strokePath()
        }
        let lowQuote = try await quote(lowInGap, padding: 2.4)
        try require(lowQuote.text == "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다.", "pen line inside the next line's padded box: \(lowQuote.text)")

        // A pen line that climbs from the gap past the middle of its own glyphs, with padded boxes: the band used to
        // start halfway up the padded box and lost the line's upper half (2026-12-06 device photo at 1080 px: half of
        // the first underline). The band now reaches up to the line's own printed glyph top.
        let climbing = marked(plain) { context, boxes in
            let line = union(boxes("마음에 남는", "마음에 남는 문장을 천천히 옮겨 적었다."))
            context.setBlendMode(.multiply)
            context.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.75, alpha: 1))
            context.setLineWidth(3)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: line.minX - 4, y: line.minY - line.height * 0.12))
            context.addLine(to: CGPoint(x: line.maxX + 4, y: line.minY + line.height * 0.75))
            context.strokePath()
        }
        let climbQuote = try await quote(climbing, padding: 2.4)
        try require(climbQuote.text == "창가에 앉아마음에 남는 문장을 천천히 옮겨 적었다.", "pen line climbing into the glyphs: \(climbQuote.text)")
        print("PASS padded Vision boxes: a pen line low in the gap and one climbing into the glyphs are both found")

        // The phone's shadow over the right of the page: dimmer and warmer paper is not a highlighter, while a real
        // highlighter inside the shadow still is. 2026-12-06 device photo: plain lines in the shadow read as highlighted.
        // Measured on that photo: the line ends sat at half the lit paper's brightness, slightly yellow (0.52, 0.52, 0.48).
        func shadowed(_ context: CGContext, _ boxes: (String, String) -> [CGRect]) {
            let text = union(boxes("오늘은 도서관에서", "오늘은 도서관에서 오래된 책을 읽었다. 창가에 앉아"))
            let gradient = CGGradient(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colorComponents: [
                1, 1, 1, 1,
                0.52, 0.51, 0.46, 1
            ], locations: [0, 1], count: 2)!
            context.setBlendMode(.multiply)
            context.drawLinearGradient(gradient, start: CGPoint(x: text.minX + text.width * 0.3, y: 0),
                                       end: CGPoint(x: text.maxX, y: 0), options: [.drawsAfterEndLocation])
        }
        let shadow = marked(plain) { context, boxes in shadowed(context, boxes) }
        let shadowQuote = try await quote(shadow)
        try require(shadowQuote.detections.isEmpty && shadowQuote.text.isEmpty, "phone shadow: false marks \(shadowQuote.detections)")
        let shadowHighlight = marked(plain) { context, boxes in
            let band = union(boxes("나는 처음으로", "나는 처음으로 돌아가"))
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.25, alpha: 0.85))
            context.fill(band.insetBy(dx: -4, dy: band.height * 0.05))
            shadowed(context, boxes)
        }
        let shadowHighlightQuote = try await quote(shadowHighlight)
        try require(shadowHighlightQuote.text == "나는 처음으로 돌아가", "highlighter inside the shadow: \(shadowHighlightQuote.text)")
        print("PASS phone shadow is not a highlighter; a highlighter inside it still is: \(shadowHighlightQuote.text)")

        // A pale highlighter over several neighbouring lines on lit paper must not be taken for the lighting
        // (PR #30 Codex review: the local white point absorbed a (255, 245, 220) fill and erased it).
        // Tightly set lines (Codex's case: 30px glyphs on 36px spacing) under a broad marker leave no bare paper
        // between the highlighted lines.
        // Sixteen lines with five consecutive ones highlighted whole: the fill fills the ±4-line-height
        // neighbourhood of the middle lines, while the page stays two-thirds plain paper (page-wide white point
        // and the 60% coloured-paper guard unaffected).
        let longPage = [
            "오늘은 도서관에서 오래된 책을 읽었다. 창가에 앉아", "마음에 남는 문장을 천천히 옮겨 적었다. 바람이",
            "불어와 책장이 넘어갔다. 나는 처음으로 돌아가", "마지막 문장을 한 번 더 읽었다. 해가 지고",
            "거리에는 사람들이 바쁘게 지나갔다. 나는", "가방을 챙겨 조용히 집으로 걸어갔다. 저녁",
            "바람이 차가웠지만 마음은 따뜻했다. 오늘", "읽은 문장들이 오래 남을 것 같았다. 집에",
            "돌아와 차를 한 잔 마시고 책을 다시", "펼쳐 마지막 장을 천천히 읽었다. 밤이",
            "깊어지자 창밖이 조용해졌다. 나는 등을", "켜고 공책에 오늘의 생각을 적었다. 작은",
            "글씨로 빼곡하게 쓴 문장들이 보였다. 내일은", "다른 책을 빌려 와야겠다고 생각했다. 그리고",
            "불을 끄고 침대에 누웠다. 잠이 오기", "전까지 읽은 문장을 떠올렸다."
        ]
        let tight = try await recognize(render(longPage, size: CGSize(width: 1400, height: 940), lineSpacing: 1.2))
        try require(OCRLineJoiner.joined(tight.lines.map(\.text)) == OCRLineJoiner.joined(longPage),
                    "tight Korean page not recognized exactly: \(tight.lines.map(\.text))")
        let palePhrases = longPage[5...9].map { ($0, $0) }
        let paleHighlight = marked(tight) { context, boxes in
            context.setFillColor(CGColor(red: 1, green: 245 / 255, blue: 220 / 255, alpha: 1))
            for (line, phrase) in palePhrases {
                let band = union(boxes(line, phrase))
                context.setBlendMode(.multiply)
                context.fill(CGRect(x: band.minX - 4, y: band.minY - band.height * 0.12, width: band.width + 8, height: band.height * 1.24))
            }
        }
        let paleGlyphs = palePhrases.reduce(0) { $0 + $1.1.filter { !$0.isWhitespace }.count }
        let paleFound = try await quote(paleHighlight).detections.reduce(0) { $0 + $1.highlighterCount }
        try require(Double(paleFound) >= Double(paleGlyphs) * 0.9, "pale highlighter on lit paper: \(paleFound)/\(paleGlyphs) glyphs")
        print("PASS pale highlighter across neighbouring lines survives the local white point: \(paleFound)/\(paleGlyphs) glyphs")

        // English: pink highlighter on part of a sentence stays a phrase, snapped to words.
        let englishLines = ["Today we read an old book at the library.", "Then we wrote down a sentence to remember."]
        let english = try await recognize(render(englishLines))
        try require(english.lines.map(\.text) == englishLines, "English page not recognized exactly: \(english.lines.map(\.text))")
        let pink = marked(english) { context, boxes in
            let band = union(boxes("we wrote down", "rote down a sente"))
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 1, green: 0.55, blue: 0.78, alpha: 0.8))
            context.fill(band.insetBy(dx: 0, dy: band.height * 0.05))
        }
        let englishQuote = try await quote(pink)
        try require(englishQuote.text == "wrote down a sentence", "English pink highlighter: \(englishQuote.text)")
        print("PASS English pink highlighter → word-snapped phrase: \(englishQuote.text)")

        // Japanese vertical: a red side line to the right of one column.
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let verticalImage = NSImage(contentsOf: root.appendingPathComponent("docs/validation/ocr-locale-2026-09-15/ja-vertical.png"))!
            .cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let vertical = try await recognize(verticalImage)
        try require(vertical.lines.count == 3 && vertical.lines.allSatisfy(\.isVertical), "vertical fixture changed")
        let target = vertical.lines[1].text
        let sideLined = marked(vertical) { context, boxes in
            let column = union(boxes(target, target))
            context.setStrokeColor(CGColor(red: 0.8, green: 0.15, blue: 0.15, alpha: 1))
            context.setLineWidth(3)
            context.move(to: CGPoint(x: column.maxX + column.width * 0.2, y: column.maxY))
            context.addLine(to: CGPoint(x: column.maxX + column.width * 0.25, y: column.minY))
            context.strokePath()
        }
        let verticalQuote = try await quote(sideLined)
        try require(verticalQuote.text == target, "Japanese vertical side line: \(verticalQuote.text) (expected \(target))")
        print("PASS Japanese vertical side line → that column: \(verticalQuote.text)")
    }

    /// Optional local photo check. Prints only counts and timing so private book text is not recorded.
    @available(macOS 26.0, *)
    static func privatePhoto(path: String) async throws {
        let image = NSImage(contentsOfFile: path)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let start = Date()
        let result = try await quote(image)
        let passages = result.text.isEmpty ? 0 : result.text.components(separatedBy: OCRElision.marker(for: result.text)).count
        print("PRIVATE photo: \(passages) passage(s), \(result.text.count) characters, \(result.detections.count) marked line(s), \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
    }
}
