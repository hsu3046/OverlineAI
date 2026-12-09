import Foundation

@main
struct ContinuityTests {
    static func require(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }

    static func whole(_ index: Int, _ length: Int = 20) -> OCRPassageSegment {
        OCRPassageSegment(readingIndex: index, start: 0, end: length, startsLine: true, endsLine: true)
    }

    static func part(_ index: Int, _ start: Int, _ end: Int, starts: Bool, ends: Bool) -> OCRPassageSegment {
        OCRPassageSegment(readingIndex: index, start: start, end: end, startsLine: starts, endsLine: ends)
    }

    static func main() {
        // Two strokes on neighbouring whole lines: nothing was left out.
        require(OCRPassageContinuity.continues([whole(5)], [whole(6)]), "next line should continue")

        // A skipped line in between: elided.
        require(!OCRPassageContinuity.continues([whole(5)], [whole(7)]), "skipped line must not continue")

        // The first stroke stops mid-line: the next line is not a continuation.
        require(!OCRPassageContinuity.continues([part(5, 0, 8, starts: true, ends: false)], [whole(6)]), "mid-line stop must not continue")

        // The second stroke starts mid-line on the next line: text in front of it was skipped.
        require(!OCRPassageContinuity.continues([whole(5)], [part(6, 4, 20, starts: false, ends: true)]), "mid-line start must not continue")

        // Same line, the rest of it: touching ranges continue, a gap does not.
        require(OCRPassageContinuity.continues([part(5, 0, 8, starts: true, ends: false)], [part(5, 8, 20, starts: false, ends: true)]), "adjacent sentences should continue")
        require(!OCRPassageContinuity.continues([part(5, 0, 8, starts: true, ends: false)], [part(5, 12, 20, starts: false, ends: true)]), "same-line gap must not continue")

        // Two trimmed sentences of one line highlighted separately: the space between is not skipped text.
        let line = "Hello. World. Again."
        let hello = OCRPassageSegment(readingIndex: 5, lower: 0, upper: 6, in: line)
        let world = OCRPassageSegment(readingIndex: 5, lower: 7, upper: 13, in: line)
        let again = OCRPassageSegment(readingIndex: 5, lower: 14, upper: 20, in: line)
        require(OCRPassageContinuity.continues([hello], [world]), "space between sentences must not elide")
        require(!OCRPassageContinuity.continues([hello], [again]), "a skipped sentence must still elide")
        require(hello.startsLine && !hello.endsLine && again.endsLine, "line edges from whitespace")
        let padded = OCRPassageSegment(readingIndex: 6, lower: 2, upper: 9, in: "  Indent.   ")
        require(padded.startsLine && padded.endsLine, "only whitespace around counts as the whole line")

        // Overlap (drawn twice over the same text) is one passage.
        require(OCRPassageContinuity.continues([whole(5), whole(6)], [whole(6)]), "overlap should continue")

        // The simulator case: line 1, then lines 5 and 6 drawn separately → two passages, one marker.
        let groups = OCRPassageContinuity.groups([[whole(1)], [whole(5)], [whole(6)]])
        require(groups == [[0], [1, 2]], "groups were \(groups)")

        // A run that keeps going over three strokes stays one group.
        require(OCRPassageContinuity.groups([[whole(2)], [whole(3)], [whole(4)]]) == [[0, 1, 2]], "three-stroke run split")

        // Missing edges (no source line) never merge.
        require(!OCRPassageContinuity.continues([part(5, 0, 20, starts: false, ends: false)], [part(6, 0, 20, starts: false, ends: false)]), "unknown edges must not merge")

        print("passage continuity tests passed")
    }
}
