//
//  OCRPassageContinuity.swift
//  Overline
//
//  Separate highlights on one page are joined with an elision marker, but only where text was
//  actually left out: a highlight that picks up exactly where the previous one stopped (the next
//  line, or the rest of the same line) is the same passage drawn in two strokes.
//

import Foundation

/// The part of one recognized line a highlight covers, in character offsets of that line.
nonisolated struct OCRPassageSegment: Equatable {
    let readingIndex: Int
    let start: Int
    let end: Int
    /// Nothing but whitespace precedes `start` on the line.
    let startsLine: Bool
    /// Nothing but whitespace follows `end` on the line.
    let endsLine: Bool
}

nonisolated enum OCRPassageContinuity {
    /// Whether `next` continues `previous` with nothing skipped between them.
    static func continues(_ previous: [OCRPassageSegment], _ next: [OCRPassageSegment]) -> Bool {
        guard
            let last = previous.max(by: { ($0.readingIndex, $0.end) < ($1.readingIndex, $1.end) }),
            let first = next.min(by: { ($0.readingIndex, $0.start) < ($1.readingIndex, $1.start) })
        else { return false }

        if first.readingIndex == last.readingIndex {
            // Same line: touching or overlapping ranges.
            return first.start <= last.end
        }
        if first.readingIndex < last.readingIndex {
            // Starts inside what the previous passage already covers.
            return true
        }
        return first.readingIndex == last.readingIndex + 1 && last.endsLine && first.startsLine
    }

    /// Groups passages (already in reading order) so that each group is one run of uninterrupted text.
    static func groups(_ passages: [[OCRPassageSegment]]) -> [[Int]] {
        var groups: [[Int]] = []
        var covered: [OCRPassageSegment] = []
        for (index, segments) in passages.enumerated() {
            if !groups.isEmpty, continues(covered, segments) {
                groups[groups.count - 1].append(index)
                covered += segments
            } else {
                groups.append([index])
                covered = segments
            }
        }
        return groups
    }
}
