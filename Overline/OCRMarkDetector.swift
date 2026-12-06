import CoreGraphics
import Foundation

/// One OCR line for mark detection. Boxes are Vision-normalized (origin bottom-left), one per Character.
nonisolated struct OCRMarkLine: Sendable {
    let id: String
    let text: String
    let isVertical: Bool
    let characterBoxes: [CGRect?]
}

nonisolated struct OCRMarkDetection: Sendable, Equatable {
    let lineID: String
    /// One flag per Character of the line text.
    let marked: [Bool]
    let highlighterCount: Int
    let underlineCount: Int
}

/// Finds highlighter fills and coloured pen underlines a reader already made on a printed page.
/// Vision reports no such attribute, so this samples the photo around each OCR glyph box:
/// - highlighter: paper-relative colour behind the glyphs (white balance from the page's paper colour),
/// - underline: a continuous coloured ink run in the gap after the line (below a horizontal line, right of a vertical
///   column) that crosses glyph gaps, which separates it from glyph bottoms and descenders.
/// Black pen and pencil are out of scope (2026-12-06 user decision): on a photo they cannot be told from printed rules.
nonisolated enum OCRMarkDetector {
    /// Pages where most glyphs look "marked" are tinted paper, colour boxes or ruled notebooks, not reader marks.
    static let maximumMarkedShare = 0.6
    /// The least share of coloured ink on an underline path. Measured 2026-12-06 on three book photos at full and
    /// 1080px resolution: printed rules, box borders and ornaments 0.00; blue pen lines 0.53–1.00 (a pen crossing
    /// black glyph strokes reads partly black).
    static let minimumUnderlineColourShare = 0.3
    /// Printed layout around a line, in line heights. A box or table border runs on past the text and turns a corner;
    /// a hand line stops where the reader stopped. Measured on the same photos: printed borders ran 3–8 past the text
    /// or met a 1.3–6 tall perpendicular line; pen lines ran at most 0.9, stopped at most 0.13 past the last glyph,
    /// and met at most 1.4 there (a glyph stroke the pen crossed). A perpendicular line among the glyphs may be a
    /// glyph, so it needs `printedRuleCorner`; one clear of the glyphs, in bare paper, is a box side at
    /// `printedRuleClearCorner` (a one-line box is only about 1.6 tall).
    static let printedRuleOverrun = 3.0
    static let printedRuleCorner = 2.0
    static let printedRuleClearCorner = 1.0
    static let printedRuleClearance = 0.25

    static func detect(in image: CGImage, lines: [OCRMarkLine]) -> [OCRMarkDetection] {
        guard let raster = Raster(image: image) else { return [] }
        let geometries = bodyBlocks(lines.compactMap { LineGeometry(line: $0, raster: raster) })
        guard !geometries.isEmpty, let paper = PaperModel(raster: raster, lines: geometries) else { return [] }

        let thicknesses = geometries.map(\.thickness).sorted()
        let bodyThickness = thicknesses[thicknesses.count / 2]
        let illumination = IlluminationMap(raster: raster, lines: geometries, paper: paper, cellSize: Int(bodyThickness))
        let illuminationRadius = Int(bodyThickness * 4)
        var highlighter: [String: [Bool]] = [:]
        var underline: [String: [Bool]] = [:]
        let backgroundsByLine = Dictionary(uniqueKeysWithValues: geometries.map { geometry in
            (geometry.id, geometry.boxes.map { box in box.map { geometry.background(near: $0, raster: raster) } })
        })
        let printTops = Dictionary(uniqueKeysWithValues: geometries.map { geometry in
            (geometry.id, geometry.boxes.indices.map { index -> Int? in
                guard let box = geometry.boxes[index], let background = backgroundsByLine[geometry.id]?[index] else { return nil }
                return geometry.printTop(of: box, background: background, raster: raster, paper: paper)
            })
        })
        for geometry in geometries {
            let backgrounds = backgroundsByLine[geometry.id] ?? []
            highlighter[geometry.id] = highlighterFlags(
                for: geometry, backgrounds: backgrounds, raster: raster, paper: paper,
                tint: { illumination.tint(x: $0, y: $1, radius: illuminationRadius) }
            )
            underline[geometry.id] = underlineFlags(
                for: geometry, bodyThickness: bodyThickness, backgrounds: backgrounds,
                neighbors: geometries, printTops: printTops, raster: raster, paper: paper
            )
        }

        let glyphCount = geometries.reduce(0) { $0 + $1.glyphOffsets.count }
        func share(_ flags: [String: [Bool]]) -> Double {
            let marked = geometries.reduce(0) { sum, geometry in
                sum + geometry.glyphOffsets.filter { flags[geometry.id]?[$0] == true }.count
            }
            return Double(marked) / Double(max(glyphCount, 1))
        }
        let keepsHighlighter = share(highlighter) <= maximumMarkedShare
        let keepsUnderline = share(underline) <= maximumMarkedShare

        return geometries.compactMap { geometry in
            let count = geometry.characters.count
            let lit = keepsHighlighter ? highlighter[geometry.id] ?? [] : Array(repeating: false, count: count)
            let lined = keepsUnderline ? underline[geometry.id] ?? [] : Array(repeating: false, count: count)
            var marked = (0..<count).map { lit[$0] || lined[$0] }
            fillSmallGaps(&marked, characters: geometry.characters)
            guard marked.contains(true) else { return nil }
            return OCRMarkDetection(
                lineID: geometry.id,
                marked: marked,
                highlighterCount: lit.filter { $0 }.count,
                underlineCount: lined.filter { $0 }.count
            )
        }
    }

    /// Keeps the page's text blocks and drops slivers of the facing page or text cut by the frame edge.
    /// Lines whose along-extents overlap form one block; a block whose typical line is much shorter
    /// than the main block's is a cropped neighbour (its glyphs sit beside fingers, pens and page edges).
    private static func bodyBlocks(_ lines: [LineGeometry]) -> [LineGeometry] {
        var result: [LineGeometry] = []
        for isVertical in [false, true] {
            let group = lines.filter { $0.isVertical == isVertical && $0.alongExtent != nil }
            guard !group.isEmpty else { continue }
            var parent = Array(group.indices)
            func root(_ index: Int) -> Int {
                var index = index
                while parent[index] != index { index = parent[index] }
                return index
            }
            for first in group.indices {
                for second in group.indices where second > first {
                    let a = group[first].alongExtent!, b = group[second].alongExtent!
                    let overlap = a.clamped(to: b).count
                    if Double(overlap) >= Double(min(a.count, b.count)) * 0.5 {
                        parent[root(second)] = root(first)
                    }
                }
            }
            let blocks = Dictionary(grouping: group.indices, by: root).values.map { $0.map { group[$0] } }
            func typicalLength(_ block: [LineGeometry]) -> Double {
                // A full line of the block, not its median: a diagram's many short labels join the body block and
                // dragged its median down to a facing-page sliver's length (2026-12-06 device photo).
                let lengths = block.map { Double($0.alongExtent!.count) }.sorted()
                return lengths[Int(Double(lengths.count - 1) * 0.9)]
            }
            let longest = blocks.map(typicalLength).max() ?? 0
            for block in blocks where typicalLength(block) >= longest * 0.5 {
                result += block
            }
        }
        return result
    }

    // MARK: - Highlighter

    private static func highlighterFlags(
        for geometry: LineGeometry,
        backgrounds: [Double?],
        raster: Raster,
        paper: PaperModel,
        tint: (Int, Int) -> IlluminationMap.Tint
    ) -> [Bool] {
        var flags = Array(repeating: false, count: geometry.characters.count)
        for offset in geometry.glyphOffsets {
            guard let box = geometry.boxes[offset], let background = backgrounds[offset] else { continue }
            let centre = geometry.point(along: (box.alongLower + box.alongUpper) / 2, cross: (box.crossLower + box.crossUpper) / 2)
            let light = tint(centre.x, centre.y)
            var paperPixels = 0
            var colouredPixels = 0
            for along in box.alongRange {
                for cross in box.crossRange {
                    guard let pixel = geometry.pixel(along: along, cross: cross, raster: raster) else { continue }
                    // Glyph ink is excluded: only the paper around the strokes shows a highlighter.
                    guard pixel.luma >= background * 0.6 else { continue }
                    paperPixels += 1
                    if paper.saturation(of: pixel, under: light) >= paper.colourThreshold { colouredPixels += 1 }
                }
            }
            guard paperPixels >= 8 else { continue }
            flags[offset] = Double(colouredPixels) / Double(paperPixels) >= 0.35
        }
        return flags
    }

    // MARK: - Underline / side line

    /// A carried path cell for underline tracking: ink count plus least-squares sums for straightness.
    private struct PathCell {
        var count = 0
        var coloured = 0
        var start = 0
        var gap = 0
        var occluded = 0
        var sumA = 0.0, sumC = 0.0, sumAA = 0.0, sumAC = 0.0, sumCC = 0.0

        var isAlive: Bool { count > 0 }
        var colourShare: Double { Double(coloured) / Double(max(count, 1)) }

        func extended(along: Int, cross: Int, isColoured: Bool) -> PathCell {
            var next = self
            if count == 0 { next.start = along }
            let a = Double(along), c = Double(cross)
            next.count += 1
            if isColoured { next.coloured += 1 }
            next.gap = 0
            next.occluded = 0
            next.sumA += a; next.sumC += c; next.sumAA += a * a; next.sumAC += a * c; next.sumCC += c * c
            return next
        }

        /// Slope and RMS distance from the best-fit line, in pixels.
        var fit: (slope: Double, residual: Double)? {
            let n = Double(count)
            let denominator = n * sumAA - sumA * sumA
            guard count >= 3, denominator > 0 else { return nil }
            let slope = (n * sumAC - sumA * sumC) / denominator
            let variance = ((sumCC - sumC * sumC / n) - slope * (sumAC - sumA * sumC / n)) / n
            return (slope, max(variance, 0).squareRoot())
        }

        /// The best-fit line's cross position at `along`.
        func cross(at along: Int) -> Int? {
            guard let fit else { return nil }
            let intercept = (sumC - fit.slope * sumA) / Double(count)
            return Int((intercept + fit.slope * Double(along)).rounded())
        }
    }

    /// Hand-drawn lines cross glyph bottoms at a slant, so the band starts inside the glyph box. A mark is a long,
    /// straight, connected ink path: black print never connects across many glyph gaps in a straight line.
    /// Inside the glyphs only coloured ink counts (black print would contaminate the path); in the gap after the
    /// line, dark ink also carries a path across a dense or faded stretch, but the path as a whole must be coloured.
    private static func underlineFlags(
        for geometry: LineGeometry,
        bodyThickness: Double,
        backgrounds: [Double?],
        neighbors: [LineGeometry],
        printTops: [String: [Int?]],
        raster: Raster,
        paper: PaperModel
    ) -> [Bool] {
        var flags = Array(repeating: false, count: geometry.characters.count)
        let thickness = geometry.thickness
        guard thickness >= 4, let extent = geometry.alongExtent else { return flags }
        let followers = neighbors.filter { other in
            other.id != geometry.id && other.isVertical == geometry.isVertical &&
                other.crossCenter > geometry.crossCenter + thickness * 0.5 &&
                other.alongExtent.map { $0.overlaps(extent) } == true
        }

        // A pen line may start slightly before the first glyph and end after the last one.
        let start = max(0, extent.lowerBound - Int(thickness * 0.5))
        let end = extent.upperBound + Int(thickness * 0.5)
        guard end > start else { return flags }
        struct Column { let index: Int; let bandStart: Int; let gapStart: Int; let bandEnd: Int; let background: Double }
        let columns: [Column?] = (start..<end).map { along in
            guard let index = geometry.nearestBoxIndex(to: along),
                  let box = geometry.boxes[index], let background = backgrounds[index] else { return nil }
            var bandEnd = box.crossUpper + Int((thickness * 0.8).rounded())
            for follower in followers {
                if let next = follower.nearestBoxIndex(to: along, maximumDistance: thickness),
                   let top = printTops[follower.id]?[next] ?? follower.boxes[next]?.crossLower {
                    bandEnd = min(bandEnd, top)
                }
            }
            return Column(
                index: index,
                // A steep hand line climbs into the glyph bodies; up to this line's own printed ink it is still
                // under this line (only coloured ink counts there). 2026-12-06 device frame: the line left a band
                // that stopped 0.55 of a padded box above its bottom, and half the underline was lost.
                bandStart: min(box.crossUpper - Int((thickness * 0.55).rounded()), printTops[geometry.id]?[index] ?? box.crossLower),
                gapStart: box.crossUpper - Int((thickness * 0.05).rounded()),
                bandEnd: bandEnd,
                background: background
            )
        }
        let validColumns = columns.compactMap { $0 }
        guard let rowLower = validColumns.map(\.bandStart).min(),
              let rowUpper = validColumns.map(\.bandEnd).max(), rowUpper > rowLower else { return flags }

        // About two and a half body glyphs. Measured against body text so small print (page numbers in an
        // ornament, footnotes) cannot pass with its own smaller scale.
        let minimumLength = Int(max(thickness, bodyThickness) * 1.8)
        let maximumGap = max(2, Int(thickness * 0.08))
        // A pen stroke is thin across the line; a highlighter fill is tall. Without this a highlighter that
        // bleeds into the line gap reads as an underline of the line above, and the extra "underlined" share
        // can trip the ruled-paper guard and discard every real underline on the page.
        let strokeReach = max(3, Int((thickness * 0.3).rounded()))
        // A hand line drifts up into the glyph bottoms, where every black print stroke hides a few columns of it.
        // Without bridging those, the line breaks into pieces shorter than `minimumLength` and its end is lost
        // (2026-12-06 device photo: "…시작했다," dropped). Occlusion only bridges; it never adds ink to the path.
        let maximumOcclusion = max(3, Int((thickness * 0.25).rounded()))
        var cells = Array(repeating: PathCell(), count: rowUpper - rowLower)
        var covered = Array(repeating: false, count: end - start)
        // Straight paths long enough to be a line, keyed by their first column; judged as a whole once traced.
        var candidates: [Int: (end: Int, path: PathCell)] = [:]

        for (offset, column) in columns.enumerated() {
            let along = start + offset
            var next = Array(repeating: PathCell(), count: cells.count)
            for row in cells.indices {
                let cross = rowLower + row
                var isInk = false
                var isColouredInk = false
                var isPrintOcclusion = false
                if let column, cross >= column.bandStart, cross < column.bandEnd,
                   let pixel = geometry.pixel(along: along, cross: cross, raster: raster) {
                    isPrintOcclusion = cross < column.gapStart && pixel.luma < column.background * 0.8 &&
                        paper.chroma(of: pixel) < paper.inkChromaThreshold
                    func isColoured(_ pixel: Pixel?) -> Bool {
                        guard let pixel else { return false }
                        return pixel.luma < column.background * 0.97 && paper.chroma(of: pixel) >= paper.inkChromaThreshold
                    }
                    isColouredInk = isColoured(pixel) &&
                        !isColoured(geometry.pixel(along: along, cross: cross - strokeReach, raster: raster)) &&
                        !isColoured(geometry.pixel(along: along, cross: cross + strokeReach, raster: raster))
                    let isGapInk = cross >= column.gapStart && pixel.luma < column.background * 0.8
                    isInk = isColouredInk || isGapInk
                }
                if isInk {
                    var best = PathCell()
                    for neighbour in max(0, row - 1)...min(cells.count - 1, row + 1) where cells[neighbour].count > best.count {
                        best = cells[neighbour]
                    }
                    next[row] = best.extended(along: along, cross: cross, isColoured: isColouredInk)
                    let path = next[row]
                    if path.count >= minimumLength, along - path.start >= minimumLength,
                       let fit = path.fit, abs(fit.slope) <= 0.3,
                       // A hand line wavers more the longer it gets; glyph chains are short and jagged.
                       fit.residual <= thickness * 0.15 + Double(along - path.start) * 0.01 {
                        // Columns only advance, so the latest record of a start is its longest path.
                        candidates[path.start] = (along, path)
                    }
                } else if isPrintOcclusion, cells[row].isAlive, cells[row].occluded < maximumOcclusion {
                    next[row] = cells[row]
                    next[row].occluded += 1
                } else if cells[row].isAlive, cells[row].gap < maximumGap {
                    next[row] = cells[row]
                    next[row].gap += 1
                }
            }
            cells = next
        }

        // A reader's line is coloured ink that stops on its own; printed rules are black or run on into a box.
        func background(at along: Int) -> Double {
            columns[min(max(along - start, 0), columns.count - 1)]?.background ?? 255
        }
        for (pathStart, candidate) in candidates
            where candidate.path.colourShare >= minimumUnderlineColourShare &&
            !isPrintedRule(candidate.path, from: pathStart, to: candidate.end, geometry: geometry,
                           raster: raster, paper: paper, background: background) {
            for index in (pathStart - start)...(candidate.end - start) { covered[index] = true }
        }

        for offset in geometry.glyphOffsets {
            guard let box = geometry.boxes[offset] else { continue }
            let range = max(box.alongLower - start, 0)..<min(box.alongUpper - start, covered.count)
            guard !range.isEmpty else { continue }
            flags[offset] = Double(range.filter { covered[$0] }.count) / Double(box.alongUpper - box.alongLower) >= 0.5
        }
        return flags
    }

    /// A box or table border: the line keeps going well past the text it sits under, or turns a corner where it ends.
    /// Judged by shape only, so a border printed in colour is caught as well as a black one.
    private static func isPrintedRule(
        _ path: PathCell,
        from pathStart: Int,
        to pathEnd: Int,
        geometry: LineGeometry,
        raster: Raster,
        paper: PaperModel,
        background: (Int) -> Double
    ) -> Bool {
        let height = max(geometry.thickness, 1)
        func isInk(along: Int, cross: Int, background: Double) -> Bool {
            guard let pixel = geometry.pixel(along: along, cross: cross, raster: raster) else { return false }
            return pixel.luma < background * 0.8 ||
                (pixel.luma < background * 0.97 && paper.chroma(of: pixel) >= paper.inkChromaThreshold)
        }
        // Follows the fitted line beyond one end, allowing the small breaks of a scanned or photographed rule.
        func runOn(from end: Int, step: Int) -> Int {
            let limit = Int(height * printedRuleOverrun) + 1
            let paperLevel = background(end)
            var along = end, last = end, gap = 0
            while abs(along - end) <= limit, gap <= 2 {
                along += step
                guard let centre = path.cross(at: along) else { return end }
                if (centre - 2...centre + 2).contains(where: { isInk(along: along, cross: $0, background: paperLevel) }) {
                    last = along
                    gap = 0
                } else {
                    gap += 1
                }
            }
            return last
        }
        // The longest perpendicular ink run through the line near where it stops.
        func perpendicularRun(at end: Int) -> Int {
            let reach = Int(height * 3)
            let paperLevel = background(end)
            var longest = 0
            for along in (end - 4)...(end + 4) {
                guard let centre = path.cross(at: along) else { continue }
                var run = 0
                for cross in (centre - reach)...(centre + reach) {
                    if isInk(along: along, cross: cross, background: paperLevel) {
                        run += 1
                        longest = max(longest, run)
                    } else {
                        run = 0
                    }
                }
            }
            return longest
        }
        guard let text = geometry.alongExtent else { return false }
        let clearance = Int(height * printedRuleClearance)
        for (end, step) in [(pathStart, -1), (pathEnd, 1)] {
            let stop = runOn(from: end, step: step)
            if Double(abs(stop - end)) >= height * printedRuleOverrun { return true }
            let isClearOfGlyphs = stop < text.lowerBound - clearance || stop >= text.upperBound + clearance
            let corner = isClearOfGlyphs ? printedRuleClearCorner : printedRuleCorner
            if Double(perpendicularRun(at: stop)) >= height * corner { return true }
        }
        return false
    }

    /// Spaces and a single skipped glyph inside one marked phrase belong to the phrase.
    static func fillSmallGaps(_ marked: inout [Bool], characters: [Character]) {
        guard let first = marked.firstIndex(of: true), let last = marked.lastIndex(of: true) else { return }
        var index = first
        while index < last {
            guard !marked[index] else { index += 1; continue }
            var gapEnd = index
            while gapEnd < last, !marked[gapEnd] { gapEnd += 1 }
            let glyphs = characters[index..<gapEnd].filter { !$0.isWhitespace }.count
            if glyphs <= 1 {
                for fill in index..<gapEnd { marked[fill] = true }
            }
            index = gapEnd
        }
    }
}

// MARK: - Raster

nonisolated private struct Pixel {
    let red: Double
    let green: Double
    let blue: Double

    var luma: Double { 0.299 * red + 0.587 * green + 0.114 * blue }
}

nonisolated private struct Raster {
    static let maximumLongSide = 2200

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(image: CGImage) {
        let scale = min(1, Double(Self.maximumLongSide) / Double(max(image.width, image.height, 1)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { pointer -> Bool in
            guard let context = CGContext(
                data: pointer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            // CGContext's origin is bottom-left; drawing the image upright stores row 0 as the top row.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        bytes = buffer
    }

    func pixel(x: Int, y: Int) -> Pixel? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let index = (y * width + x) * 4
        return Pixel(red: Double(bytes[index]), green: Double(bytes[index + 1]), blue: Double(bytes[index + 2]))
    }
}

// MARK: - Paper colour

/// The paper's own colour (warm lamp, cream paper) is the white point; marks are colour relative to it.
nonisolated private struct PaperModel {
    let red: Double
    let green: Double
    let blue: Double
    let colourThreshold: Double
    let inkChromaThreshold: Double

    init?(raster: Raster, lines: [LineGeometry]) {
        var samples: [Pixel] = []
        for line in lines {
            let margin = Int(line.thickness * 0.6)
            for box in line.boxes.compactMap({ $0 }) {
                for along in stride(from: box.alongLower, to: box.alongUpper, by: 3) {
                    for cross in stride(from: box.crossLower - margin, to: box.crossUpper + margin, by: 3) {
                        if let pixel = line.pixel(along: along, cross: cross, raster: raster) { samples.append(pixel) }
                    }
                }
            }
        }
        guard samples.count >= 50 else { return nil }
        let lumas = samples.map(\.luma).sorted()
        let brightCut = lumas[Int(Double(lumas.count - 1) * 0.5)]
        let bright = samples.filter { $0.luma >= brightCut }

        // The most common chromaticity among bright pixels is the paper, even when part of the page is highlighted.
        var bins: [Int: [Pixel]] = [:]
        for pixel in bright {
            let sum = max(pixel.red + pixel.green + pixel.blue, 1)
            let key = Int(pixel.red / sum * 48) * 64 + Int(pixel.green / sum * 48)
            bins[key, default: []].append(pixel)
        }
        guard let mode = bins.values.max(by: { $0.count < $1.count }), !mode.isEmpty else { return nil }
        let red = max(mode.map(\.red).reduce(0, +) / Double(mode.count), 1)
        let green = max(mode.map(\.green).reduce(0, +) / Double(mode.count), 1)
        let blue = max(mode.map(\.blue).reduce(0, +) / Double(mode.count), 1)
        self.red = red
        self.green = green
        self.blue = blue

        let paperSaturations = mode.map { Self.saturation(of: $0, red: red, green: green, blue: blue) }.sorted()
        let noise = paperSaturations[Int(Double(paperSaturations.count - 1) * 0.95)]
        colourThreshold = max(0.11, noise + 0.05)
        // Absolute chroma separates coloured pens from black print, whose dark pixels carry noisy relative saturation.
        let chromas = samples.map { Self.chroma(of: $0, red: red, green: green, blue: blue) }.sorted()
        inkChromaThreshold = max(0.15, chromas[Int(Double(chromas.count - 1) * 0.9)] + 0.08)
    }

    func chroma(of pixel: Pixel) -> Double {
        Self.chroma(of: pixel, red: red, green: green, blue: blue)
    }

    private static func chroma(of pixel: Pixel, red: Double, green: Double, blue: Double) -> Double {
        let r = pixel.red / red, g = pixel.green / green, b = pixel.blue / blue
        return max(r, g, b) - min(r, g, b)
    }

    func saturation(of pixel: Pixel) -> Double {
        Self.saturation(of: pixel, red: red, green: green, blue: blue)
    }

    /// Saturation against the paper as lit at this spot (see `IlluminationMap`).
    func saturation(of pixel: Pixel, under tint: IlluminationMap.Tint) -> Double {
        Self.saturation(of: pixel, red: red * tint.red, green: green * tint.green, blue: blue * tint.blue)
    }

    private static func saturation(of pixel: Pixel, red: Double, green: Double, blue: Double) -> Double {
        let r = pixel.red / red
        let g = pixel.green / green
        let b = pixel.blue / blue
        let mean = (r + g + b) / 3
        guard mean > 0.08 else { return 0 }
        return (max(r, g, b) - min(r, g, b)) / mean
    }
}

/// The paper's colour drifts across one photo: the phone's own shadow is dimmer and warmer than the lit part of
/// the page, and dividing by a dim mean turns that small cast into "colour". Highlighter colour is therefore judged
/// against the paper near each glyph (2026-12-06 device photo: plain lines in the phone's shadow read as highlighted).
///
/// The correction only applies where the paper is actually darker. A highlighter fill can dominate a neighbourhood
/// as easily as a shadow can, but a pale fill barely dims the paper; correcting lit paper erased pale highlights
/// across neighbouring lines (PR #30 Codex review).
nonisolated private struct IlluminationMap {
    struct Tint {
        var red = 1.0, green = 1.0, blue = 1.0
    }

    /// The largest colour shift accepted as lighting. A highlighter is far more saturated, so even a neighbourhood
    /// dominated by highlighted lines can cancel only this much of it.
    static let maximumShift = 0.12
    /// Paper at least this bright (relative to the page's paper) is lit: no colour correction.
    static let litBrightness = 0.9
    /// Paper this dim or dimmer is in shadow: full correction. Linear in between.
    static let shadowBrightness = 0.65

    private struct Cell {
        let tint: Tint
        let brightness: Double
    }

    private let cellSize: Int
    private let columns: Int
    private let rows: Int
    private let cells: [Cell?]

    init(raster: Raster, lines: [LineGeometry], paper: PaperModel, cellSize: Int) {
        let cellSize = max(cellSize, 4)
        let columns = raster.width / cellSize + 1
        let rows = raster.height / cellSize + 1
        var buckets = Array(repeating: [Pixel](), count: columns * rows)
        // The same paper-and-print neighbourhood the page-wide white point is sampled from.
        for line in lines {
            let margin = Int(line.thickness * 0.6)
            for box in line.boxes.compactMap({ $0 }) {
                for along in stride(from: box.alongLower, to: box.alongUpper, by: 3) {
                    for cross in stride(from: box.crossLower - margin, to: box.crossUpper + margin, by: 3) {
                        guard let pixel = line.pixel(along: along, cross: cross, raster: raster) else { continue }
                        let (x, y) = line.point(along: along, cross: cross)
                        buckets[(y / cellSize) * columns + x / cellSize].append(pixel)
                    }
                }
            }
        }
        let paperLuma = Pixel(red: paper.red, green: paper.green, blue: paper.blue).luma
        cells = buckets.map { pixels in
            guard pixels.count >= 6 else { return nil }
            // Bright pixels are paper (or a highlighter fill); dark ones are print.
            let cut = pixels.map(\.luma).sorted()[Int(Double(pixels.count - 1) * 0.6)]
            let bright = pixels.filter { $0.luma >= cut }
            let red = bright.map { $0.red / paper.red }.reduce(0, +)
            let green = bright.map { $0.green / paper.green }.reduce(0, +)
            let blue = bright.map { $0.blue / paper.blue }.reduce(0, +)
            let mean = (red + green + blue) / 3
            guard mean > 0 else { return nil }
            return Cell(
                tint: Tint(red: red / mean, green: green / mean, blue: blue / mean),
                brightness: bright.map(\.luma).reduce(0, +) / Double(bright.count) / paperLuma
            )
        }
        self.cellSize = cellSize
        self.columns = columns
        self.rows = rows
    }

    /// The median lighting colour within `radius` pixels: none on lit paper, and in shadow at most `maximumShift`
    /// from the page-wide white point.
    func tint(x: Int, y: Int, radius: Int) -> Tint {
        let reach = max(1, radius / cellSize)
        let column = x / cellSize, row = y / cellSize
        var nearby: [Cell] = []
        for r in max(0, row - reach)...min(rows - 1, row + reach) {
            for c in max(0, column - reach)...min(columns - 1, column + reach) {
                if let cell = cells[r * columns + c] { nearby.append(cell) }
            }
        }
        guard !nearby.isEmpty else { return Tint() }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let darkness = (Self.litBrightness - median(nearby.map(\.brightness))) / (Self.litBrightness - Self.shadowBrightness)
        let strength = min(max(darkness, 0), 1)
        guard strength > 0 else { return Tint() }
        let tint = Tint(
            red: median(nearby.map(\.tint.red)), green: median(nearby.map(\.tint.green)), blue: median(nearby.map(\.tint.blue))
        )
        let spread = max(tint.red, tint.green, tint.blue) - min(tint.red, tint.green, tint.blue)
        let scale = strength * min(1, Self.maximumShift / max(spread, .ulpOfOne))
        return Tint(red: 1 + (tint.red - 1) * scale, green: 1 + (tint.green - 1) * scale, blue: 1 + (tint.blue - 1) * scale)
    }
}

// MARK: - Line geometry

/// A glyph box in line-relative axes. "Along" follows reading direction; "cross" grows toward the mark side
/// (down for horizontal text, right for vertical columns).
nonisolated private struct AxisBox {
    let alongLower: Int
    let alongUpper: Int
    let crossLower: Int
    let crossUpper: Int

    var alongRange: Range<Int> { alongLower..<max(alongUpper, alongLower) }
    var crossRange: Range<Int> { crossLower..<max(crossUpper, crossLower) }
}

nonisolated private struct LineGeometry {
    let id: String
    let isVertical: Bool
    let characters: [Character]
    let boxes: [AxisBox?]
    let glyphOffsets: [Int]
    let thickness: Double
    let crossCenter: Double
    let alongExtent: Range<Int>?

    init?(line: OCRMarkLine, raster: Raster) {
        let characters = Array(line.text)
        // Without real glyph geometry the marked characters cannot be located; never estimate by width.
        guard characters.count == line.characterBoxes.count else { return nil }
        let width = Double(raster.width)
        let height = Double(raster.height)
        let boxes: [AxisBox?] = line.characterBoxes.map { box in
            guard let box, box.width > 0, box.height > 0 else { return nil }
            let minX = Int((box.minX * width).rounded(.down))
            let maxX = Int((box.maxX * width).rounded(.up))
            let minY = Int(((1 - box.maxY) * height).rounded(.down))
            let maxY = Int(((1 - box.minY) * height).rounded(.up))
            return line.isVertical
                ? AxisBox(alongLower: minY, alongUpper: maxY, crossLower: minX, crossUpper: maxX)
                : AxisBox(alongLower: minX, alongUpper: maxX, crossLower: minY, crossUpper: maxY)
        }
        let glyphOffsets = characters.indices.filter { !characters[$0].isWhitespace && boxes[$0] != nil }
        let thicknesses = glyphOffsets.compactMap { boxes[$0] }.map { Double($0.crossUpper - $0.crossLower) }.sorted()
        guard !thicknesses.isEmpty else { return nil }
        let realBoxes = boxes.compactMap { $0 }
        id = line.id
        isVertical = line.isVertical
        self.characters = characters
        self.boxes = boxes
        self.glyphOffsets = glyphOffsets
        thickness = thicknesses[thicknesses.count / 2]
        crossCenter = realBoxes.map { Double($0.crossLower + $0.crossUpper) / 2 }.reduce(0, +) / Double(realBoxes.count)
        if let lower = realBoxes.map(\.alongLower).min(), let upper = realBoxes.map(\.alongUpper).max(), lower < upper {
            alongExtent = lower..<upper
        } else {
            alongExtent = nil
        }
    }

    func pixel(along: Int, cross: Int, raster: Raster) -> Pixel? {
        let (x, y) = point(along: along, cross: cross)
        return raster.pixel(x: x, y: y)
    }

    func point(along: Int, cross: Int) -> (x: Int, y: Int) {
        isVertical ? (cross, along) : (along, cross)
    }

    func nearestBoxIndex(to along: Int, maximumDistance: Double = .infinity) -> Int? {
        var best: (index: Int, distance: Int)?
        for (index, box) in boxes.enumerated() {
            guard let box, !characters[index].isWhitespace else { continue }
            let distance = along < box.alongLower ? box.alongLower - along : (along >= box.alongUpper ? along - box.alongUpper + 1 : 0)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, Double(best.distance) <= maximumDistance else { return nil }
        return best.index
    }

    /// The first row of black print inside a glyph box, from the side facing the previous line. Vision's glyph boxes
    /// can be far taller than the glyphs (2026-12-06 device photo of a curved page: 81px boxes around 30px glyphs),
    /// so a box edge can sit above a pen line drawn in the gap before this line; the printed ink cannot.
    /// Coloured ink (the pen itself, a highlighter) is not print.
    func printTop(of box: AxisBox, background: Double, raster: Raster, paper: PaperModel) -> Int {
        for cross in box.crossRange {
            var printed = 0
            for along in box.alongRange {
                guard let pixel = pixel(along: along, cross: cross, raster: raster),
                      pixel.luma < background * 0.6, paper.chroma(of: pixel) < paper.inkChromaThreshold else { continue }
                printed += 1
                if printed >= 2 { return cross }
            }
        }
        return box.crossLower
    }

    /// Local paper brightness around a glyph, so page curl shadows do not read as ink.
    func background(near box: AxisBox, raster: Raster) -> Double {
        let span = box.alongUpper - box.alongLower
        var lumas: [Double] = []
        for along in stride(from: box.alongLower - span, to: box.alongUpper + span, by: 2) {
            for cross in stride(from: box.crossLower, to: box.crossUpper + Int(thickness * 0.5), by: 2) {
                if let pixel = pixel(along: along, cross: cross, raster: raster) { lumas.append(pixel.luma) }
            }
        }
        guard !lumas.isEmpty else { return 255 }
        lumas.sort()
        return max(lumas[Int(Double(lumas.count - 1) * 0.9)], 1)
    }
}
