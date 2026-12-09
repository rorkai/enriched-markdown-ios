import CoreText
import UIKit

/// A part of a long line that is shaped and drawn on its own, at `originX` from the line's start.
struct CodeBlockLinePiece {
    let location: Int
    let length: Int
    let originX: CGFloat

    /// A left-to-right line longer than this is drawn in pieces of about this
    /// many characters, so a tile shapes only the pieces it shows.
    static let length = 256
    /// How many characters on each side of a cut are shaped apart to check
    /// that the cut changes none of the glyphs next to it.
    private static let cutContext = 16

    /// One glyph of a shaped line, with its character in the code.
    struct Glyph: Equatable {
        let index: Int
        let glyph: CGGlyph
        let position: CGPoint
    }

    /// Splits a long line of a left-to-right paragraph into pieces of about
    /// `length` characters, or returns nil if no cut is safe. The line's
    /// string indices count from the start of the code.
    ///
    /// A cut must fall between two grapheme clusters, and after the line's
    /// last tab, because a piece's tab stops count from the piece's own start.
    /// Cuts at the start of a run come first. Core Text shapes each run on its
    /// own, so such a cut changes no glyph. A cut after whitespace or inside a
    /// run is kept only if shaping the text on each side apart gives the
    /// glyphs that the whole line has there. No cut leaves a last piece
    /// shorter than a quarter of `length`.
    static func pieces(of line: CTLine, in code: NSAttributedString, units: [unichar], location: Int, length: Int) -> [Self]? {
        let string = code.string as NSString
        let end = location + length
        let lastTab = units[location..<end].lastIndex(of: 0x09) ?? location - 1
        var wholeLine: [Glyph]?
        var pieces: [Self] = []
        var start = location
        var startX: CGFloat = 0
        var target = max(location + Self.length, lastTab + 1)
        var previousIndex = -1
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let range = CTRunGetStringRange(run)
            guard range.location + range.length > target, target + Self.length / 4 <= end else {
                previousIndex = max(previousIndex, range.location + range.length - 1)
                continue
            }
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            let isMonotonic = !CTRunGetStatus(run).contains(.nonMonotonic)
            for glyph in 0..<count {
                let index = indices[glyph]
                defer { previousIndex = max(previousIndex, index) }
                guard index >= target, index > previousIndex, end - index >= Self.length / 4, glyph == 0 || isMonotonic else { continue }
                let startsRun = glyph == 0
                let followsWhitespace = Unicode.Scalar(units[index - 1]).map(CharacterSet.whitespaces.contains) ?? false
                guard startsRun || followsWhitespace || index >= target + Self.length / 4 else { continue }
                guard string.rangeOfComposedCharacterSequence(at: index).location == index else { continue }
                if !startsRun {
                    let glyphs = wholeLine ?? Self.glyphs(of: line, offset: 0)
                    wholeLine = glyphs
                    guard cutKeepsShaping(at: index, of: glyphs, in: code, from: location, to: end) else { continue }
                }
                pieces.append(Self(location: start, length: index - start, originX: startX))
                start = index
                startX = positions[glyph].x
                target = index + Self.length
            }
        }
        pieces.append(Self(location: start, length: end - start, originX: startX))
        return pieces.count > 1 ? pieces : nil
    }

    /// Whether the text on each side of `index`, shaped apart, has the glyphs
    /// that the whole line has within half of `cutContext` of the cut.
    private static func cutKeepsShaping(at index: Int, of glyphs: [Glyph], in code: NSAttributedString, from start: Int, to end: Int) -> Bool {
        let string = code.string as NSString
        let before = string.rangeOfComposedCharacterSequence(at: max(index - cutContext, start)).location
        let after = NSMaxRange(string.rangeOfComposedCharacterSequence(at: min(index + cutContext, end) - 1))
        return sameGlyphs(in: NSRange(location: before, length: index - before), of: code, as: glyphs, within: (index - cutContext / 2)..<index)
            && sameGlyphs(in: NSRange(location: index, length: after - index), of: code, as: glyphs, within: index..<(index + cutContext / 2))
    }

    private static func sameGlyphs(in range: NSRange, of code: NSAttributedString, as whole: [Glyph], within checked: Range<Int>) -> Bool {
        let part = glyphs(of: CTLineCreateWithAttributedString(code.attributedSubstring(from: range)), offset: range.location)
            .filter { checked.contains($0.index) }
        var low = 0
        var high = whole.count
        while low < high {
            let middle = (low + high) / 2
            if whole[middle].index < checked.lowerBound {
                low = middle + 1
            } else {
                high = middle
            }
        }
        let reference = whole[low...].prefix { $0.index < checked.upperBound }
        guard part.count == reference.count else { return false }
        guard let partStart = part.first?.position, let referenceStart = reference.first?.position else { return true }
        return zip(part, reference).allSatisfy { shaped, expected in
            shaped.glyph == expected.glyph
                && shaped.index == expected.index
                && abs((shaped.position.x - partStart.x) - (expected.position.x - referenceStart.x)) < 0.01
                && abs(shaped.position.y - expected.position.y) < 0.01
        }
    }

    /// The glyphs of a line in the order of their characters. Their indices
    /// count from `offset` in the code.
    static func glyphs(of line: CTLine, offset: Int) -> [Glyph] {
        var result: [Glyph] = []
        result.reserveCapacity(CTLineGetGlyphCount(line))
        var isOrdered = true
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var indices = [CFIndex](repeating: 0, count: count)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            let all = CFRange(location: 0, length: 0)
            CTRunGetStringIndices(run, all, &indices)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &positions)
            for glyph in 0..<count {
                let index = offset + indices[glyph]
                isOrdered = isOrdered && (result.last?.index ?? index) <= index
                result.append(Glyph(index: index, glyph: glyphs[glyph], position: positions[glyph]))
            }
        }
        guard !isOrdered else { return result }
        return result.enumerated().sorted { ($0.element.index, $0.offset) < ($1.element.index, $1.offset) }.map(\.element)
    }
}
