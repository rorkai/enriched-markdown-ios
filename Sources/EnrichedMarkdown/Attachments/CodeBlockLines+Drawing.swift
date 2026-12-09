import CoreText
import UIKit

extension CodeBlockLines {
    private static let colorFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    /// A short line that a tile shaped, with the x where each of its glyph runs starts, so a
    /// tile draws only the runs that reach into it.
    struct ShapedLine {
        let line: CTLine
        let runs: [CTRun]
        /// The x of each run's first glyph, in increasing order, or empty when the runs are
        /// not in that order.
        let starts: [CGFloat]

        init(_ line: CTLine) {
            self.line = line
            let array = CTLineGetGlyphRuns(line)
            var runs: [CTRun] = []
            var starts: [CGFloat] = []
            runs.reserveCapacity(CFArrayGetCount(array))
            starts.reserveCapacity(CFArrayGetCount(array))
            var isOrdered = true
            for index in 0..<CFArrayGetCount(array) {
                let run = unsafeBitCast(CFArrayGetValueAtIndex(array, index), to: CTRun.self)
                var start = starts.last ?? 0
                if CTRunGetGlyphCount(run) > 0 {
                    var position = CGPoint.zero
                    CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
                    start = position.x
                }
                if let last = starts.last, start < last {
                    isOrdered = false
                }
                runs.append(run)
                starts.append(start)
            }
            self.runs = runs
            self.starts = isOrdered ? starts : []
        }

        /// The runs that can paint between `minX` and `maxX`.
        func runs(from minX: CGFloat, to maxX: CGFloat) -> ArraySlice<CTRun> {
            guard !starts.isEmpty else { return runs[...] }
            var low = 0
            var high = starts.count
            while low < high {
                let middle = (low + high) / 2
                if starts[middle] <= minX {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            let first = max(low - 1, 0)
            var end = first
            while end < starts.count, starts[end] <= maxX {
                end += 1
            }
            return runs[first..<max(end, first)]
        }
    }

    /// Short lines that a tile shaped, by line number, for the tile's next draw. A tile that moves
    /// keeps most of its lines, and only the view that draws the tile holds these.
    typealias ShapedLines = [Int: ShapedLine]

    @discardableResult
    func draw(_ lines: [Int], in context: CGContext, rect: CGRect, traitCollection: UITraitCollection) -> Int {
        var shaped = ShapedLines()
        return draw(lines, in: context, rect: rect, traitCollection: traitCollection, reusing: &shaped)
    }

    /// Draws the lines in a context whose origin is the code's top left,
    /// skipping the glyphs that fall outside `rect`. A line that keeps its
    /// glyphs draws them. Any other line is shaped whole again unless
    /// `shaped` has it from the last draw, and afterwards `shaped` holds the
    /// short lines that this draw used.
    ///
    /// - Returns: The number of lines that this draw shaped.
    @discardableResult
    func draw(_ lines: [Int], in context: CGContext, rect: CGRect, traitCollection: UITraitCollection, reusing shaped: inout ShapedLines) -> Int {
        var colors: [ObjectIdentifier: (color: UIColor, resolved: CGColor)] = [:]
        func fill(_ color: UIColor?) -> CGColor {
            let color = color ?? .label
            if let known = colors[ObjectIdentifier(color)] {
                return known.resolved
            }
            let resolved = color.resolvedColor(with: traitCollection).cgColor
            colors[ObjectIdentifier(color)] = (color, resolved)
            return resolved
        }
        let minX = rect.minX - overhang
        let maxX = rect.maxX + overhang
        var drawn = ShapedLines()
        var shapedCount = 0
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for index in lines {
            let line = metrics[index]
            guard line.length > 0, line.ink.maxX >= minX, line.ink.minX <= maxX else { continue }
            let baseline = tops[index] + line.baseline
            if !shapedLines.isEmpty, shapedLines[index].text >= 0 {
                let kept = shapedLines[index]
                shapedTexts[Int(kept.text)].draw(line: Int(kept.line), in: context, baseline: baseline, from: minX, to: maxX, fill: fill)
                continue
            }
            let shapedLine = shaped[index] ?? autoreleasepool {
                shapedCount += 1
                return ShapedLine(CTTypesetterCreateLine(
                    CodeBlockShapedText.typesetter(for: Self.shapingText(of: code, in: NSRange(location: line.location, length: line.length))),
                    CFRange(location: 0, length: 0)
                ))
            }
            drawn[index] = shapedLine
            for run in shapedLine.runs(from: minX, to: maxX) {
                guard let glyphs = Self.glyphs(of: run, from: minX, to: maxX) else { continue }
                let color = (CTRunGetAttributes(run) as NSDictionary)[NSAttributedString.Key.foregroundColor.rawValue] as? UIColor
                context.setFillColor(fill(color))
                context.textPosition = CGPoint(x: 0, y: baseline)
                CTRunDraw(run, context, glyphs)
            }
        }
        context.restoreGState()
        shaped = drawn
        return shapedCount
    }

    /// The code as Core Text sets it. The color comes from the context, so a
    /// dynamic color follows the view's appearance.
    private static func shapingText(of code: NSAttributedString, in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: code.attributedSubstring(from: range))
        text.addAttribute(colorFromContext, value: true, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// The glyphs of a run that may paint between `minX` and `maxX`, or nil if
    /// none can. Only long left-to-right runs are cut, because their glyph
    /// positions grow with the glyph index.
    private static func glyphs(of run: CTRun, from minX: CGFloat, to maxX: CGFloat) -> CFRange? {
        let all = CFRange(location: 0, length: 0)
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return nil }
        let status = CTRunGetStatus(run)
        if status.contains(.rightToLeft) || status.contains(.nonMonotonic) {
            return all
        }
        var first = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &first)
        let width = CGFloat(CTRunGetTypographicBounds(run, all, nil, nil, nil))
        if first.x >= maxX || first.x + width <= minX {
            return nil
        }
        if count < 64 || (first.x >= minX && first.x + width <= maxX) {
            return all
        }
        guard let positions = CTRunGetPositionsPtr(run) else { return all }
        func firstGlyph(atOrAfter position: CGFloat) -> Int {
            var low = 0
            var high = count
            while low < high {
                let middle = (low + high) / 2
                if positions[middle].x < position {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
        let start = max(firstGlyph(atOrAfter: minX) - 1, 0)
        let end = firstGlyph(atOrAfter: maxX)
        return end > start ? CFRange(location: start, length: end - start) : nil
    }
}
