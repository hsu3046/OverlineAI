import Foundation
import NaturalLanguage

nonisolated struct OCRMarkSelectionLine {
    let id: String
    let text: String
}

/// One continuous marked passage. Separate passages on a page are joined with an elision marker.
nonisolated struct OCRMarkPassage: Equatable {
    let slices: [OCRSentenceSlice]
}

/// Turns per-character marks into quotable passages: whole words, and the whole sentence when most of it is marked.
/// 2026-12-05 user decision: a sentence ≥ 70% marked is saved whole; separate passages become one highlight
/// joined with an explicit elision marker.
nonisolated enum OCRMarkSelection {
    static let sentenceCoverage = 0.7

    static func passages(lines: [OCRMarkSelectionLine], marks: [String: [Bool]]) -> [OCRMarkPassage] {
        var document = ""
        var spans: [(id: String, range: Range<Int>)] = []
        var marked: [Bool] = []
        for line in lines {
            if !document.isEmpty {
                let separator = OCRLineJoiner.inlineSeparator(between: document, and: line.text)
                document += separator
                marked += Array(repeating: false, count: separator.count)
            }
            let start = document.count
            document += line.text
            spans.append((line.id, start..<document.count))
            let flags = marks[line.id] ?? []
            marked += flags.count == line.text.count ? flags : Array(repeating: false, count: line.text.count)
        }
        let characters = Array(document)
        guard characters.count == marked.count, marked.contains(true) else { return [] }

        func glyphCount(_ range: Range<Int>) -> Int {
            characters[range].filter { !$0.isWhitespace }.count
        }
        func crossesLine(_ range: Range<Int>) -> Bool {
            spans.contains { range.lowerBound <= $0.range.lowerBound && $0.range.lowerBound < range.upperBound } ||
                spans.contains { range.lowerBound < $0.range.upperBound && $0.range.upperBound <= range.upperBound }
        }

        // Raw runs, then join pen skips: one glyph inside a line, up to two glyphs across a line wrap.
        var runs: [Range<Int>] = []
        var index = 0
        while index < marked.count {
            guard marked[index] else { index += 1; continue }
            let start = index
            while index < marked.count, marked[index] { index += 1 }
            runs.append(start..<index)
        }
        runs = runs.reduce(into: []) { result, run in
            if let previous = result.last {
                let gap = previous.upperBound..<run.lowerBound
                let limit = crossesLine(gap) ? 2 : 1
                if glyphCount(gap) <= limit {
                    result[result.count - 1] = previous.lowerBound..<run.upperBound
                    return
                }
            }
            result.append(run)
        }
        runs = runs.filter { glyphCount($0) >= 2 }
        guard !runs.isEmpty else { return [] }

        // Tokenize words per line: CJK lines join without a space, which would fuse the last word of one
        // line with the first word of the next ("생산성의|도약은" → one token) and defeat word snapping.
        let words = zip(lines, spans).flatMap { line, span in
            tokens(in: line.text, unit: .word).map { ($0.lowerBound + span.range.lowerBound)..<($0.upperBound + span.range.lowerBound) }
        }
        let sentences = tokens(in: document, unit: .sentence).map { trimmed($0, in: characters) }.filter { !$0.isEmpty }

        // Coverage is always measured against every mark on the page together: a reader who lifts the pen
        // mid-word or mid-sentence still marked that word or sentence.
        func markedFraction(of range: Range<Int>, in marks: [Bool]) -> Double {
            let glyphs = range.filter { !characters[$0].isWhitespace }
            return Double(glyphs.filter { marks[$0] }.count) / Double(max(glyphs.count, 1))
        }
        var runMarks = Array(repeating: false, count: characters.count)
        for run in runs { for index in run { runMarks[index] = true } }

        // Snap to whole words: keep a word the marks mostly cover, drop one they barely touch.
        let snappedRuns: [Range<Int>] = runs.compactMap { run in
            var lower = run.lowerBound
            var upper = run.upperBound
            if let word = words.first(where: { $0.contains(lower) }) {
                lower = markedFraction(of: word, in: runMarks) >= 0.5 ? word.lowerBound : word.upperBound
            }
            if let word = words.first(where: { $0.contains(upper - 1) }) {
                upper = markedFraction(of: word, in: runMarks) >= 0.5 ? word.upperBound : word.lowerBound
            }
            return lower < upper ? lower..<upper : nil
        }
        var snappedMarks = Array(repeating: false, count: characters.count)
        for run in snappedRuns { for index in run { snappedMarks[index] = true } }
        let wholeSentences = sentences.filter { markedFraction(of: $0, in: snappedMarks) >= sentenceCoverage }

        var passages: [Range<Int>] = snappedRuns.compactMap { run in
            var lower = run.lowerBound
            var upper = run.upperBound
            for sentence in wholeSentences where sentence.overlaps(run) {
                lower = min(lower, sentence.lowerBound)
                upper = max(upper, sentence.upperBound)
            }
            let result = trimmed(lower..<upper, in: characters)
            return glyphCount(result) >= 2 ? result : nil
        }
        passages.sort { $0.lowerBound < $1.lowerBound }
        passages = passages.reduce(into: []) { result, passage in
            if let previous = result.last, passage.lowerBound <= previous.upperBound ||
                glyphCount(previous.upperBound..<passage.lowerBound) == 0 {
                result[result.count - 1] = previous.lowerBound..<max(previous.upperBound, passage.upperBound)
            } else {
                result.append(passage)
            }
        }

        return passages.compactMap { passage in
            let slices = spans.compactMap { span -> OCRSentenceSlice? in
                let lower = max(span.range.lowerBound, passage.lowerBound)
                let upper = min(span.range.upperBound, passage.upperBound)
                guard lower < upper else { return nil }
                let local = trimmed(lower..<upper, in: characters)
                guard !local.isEmpty else { return nil }
                return OCRSentenceSlice(
                    lineID: span.id,
                    range: (local.lowerBound - span.range.lowerBound)..<(local.upperBound - span.range.lowerBound)
                )
            }
            return slices.isEmpty ? nil : OCRMarkPassage(slices: slices)
        }
    }

    private static func tokens(in document: String, unit: NLTokenUnit) -> [Range<Int>] {
        let tokenizer = NLTokenizer(unit: unit)
        tokenizer.string = document
        var result: [Range<Int>] = []
        tokenizer.enumerateTokens(in: document.startIndex..<document.endIndex) { range, _ in
            let lower = document.distance(from: document.startIndex, to: range.lowerBound)
            let upper = document.distance(from: document.startIndex, to: range.upperBound)
            if lower < upper { result.append(lower..<upper) }
            return true
        }
        return result
    }

    private static func trimmed(_ range: Range<Int>, in characters: [Character]) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, characters[lower].isWhitespace { lower += 1 }
        while upper > lower, characters[upper - 1].isWhitespace { upper -= 1 }
        return lower..<upper
    }
}

/// Joins separate passages of one page into one quote with an explicit omission marker in the quote's language.
nonisolated enum OCRElision {
    static func joined(_ passages: [String]) -> String {
        let parts = passages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard parts.count > 1 else { return parts.first ?? "" }
        let marker = marker(for: parts.joined())
        return parts.joined(separator: " \(marker) ")
    }

    static func marker(for text: String) -> String {
        var hangul = 0
        var japanese = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
            case 0x3040...0x30FF, 0x4E00...0x9FFF, 0x3400...0x4DBF: japanese += 1
            default: break
            }
        }
        if hangul > 0, hangul >= japanese { return "(중략)" }
        if japanese > 0 { return "（中略）" }
        return "[…]"
    }
}
