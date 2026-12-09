import CoreText
import UIKit

/// A code block's code set by Core Text, one line for each line break, with no wrapping.
///
/// Every line is shaped whole, as TextKit 2 shapes it, when the block renders. That gives each
/// line an exact top, width and ink, so a tile anywhere in the block finds its lines without
/// laying out the lines above it.
///
/// A line longer than ``longLineLength`` and every line of a paragraph with right-to-left text
/// keep their glyphs from that shaping. Shaping such a line again would take too long, or would
/// need the lines around it. A tile shapes each other line again when it draws it, and only
/// the view that draws the tile keeps those lines, for its next draw.
///
/// Code that streams in renders its block again after every few characters. When a render
/// passes the block that the previous render made, the new block takes from it each paragraph
/// that has the same range, characters and attributes, with its measurements and any glyphs it
/// keeps, and shapes only the other paragraphs. Shaping reads nothing but the characters and
/// their attributes, and the lines never wrap, so such a paragraph sets exactly as before.
///
/// Nothing in a block changes after it renders, and it keeps no Core Text layout object, so a
/// block made on the render queue draws on the main thread, and the next render reads it on
/// the render queue.
final class CodeBlockLines {
    /// The length in UTF-16 code units above which a left-to-right line keeps its glyphs.
    static let longLineLength = 1000

    /// The width of the widest line without its trailing whitespace, and the bottom of the last line.
    let size: CGSize

    var count: Int { metrics.count }

    /// How many lines this block shaped itself. Every other line is empty or came from the
    /// previous render's block.
    let shapedLineCount: Int

    private struct Metrics {
        let location: Int
        let length: Int
        let height: CGFloat
        /// The baseline's distance from the line's top.
        let baseline: CGFloat
        var width: CGFloat = 0
        /// The area the line's glyphs can paint, with y down from the line's top, or null when
        /// they paint nothing.
        var ink = CGRect.null
        /// How far the line's glyphs can paint outside it, and at least the line's height.
        var overhang: CGFloat
    }

    private struct Paragraph {
        /// The paragraph's characters with its terminator.
        let range: NSRange
        /// The length of the paragraph without its terminator.
        let contentLength: Int
        let lines: Range<Int>
        /// Whether the paragraph has no character that can run right to left,
        /// so each of its lines is set the same way on its own.
        let isLeftToRight: Bool
    }

    /// Where a line starts and ends in the code, without and with the break that ends it.
    private struct LineBreak {
        let location: Int
        let length: Int
        let end: Int
    }

    /// Line breaks inside a paragraph. TextKit 2 ends a line at each of them
    /// but keeps one bidirectional context across them.
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")
    private static let colorFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    private let code: NSAttributedString
    private let paragraphs: [Paragraph]
    private let metrics: [Metrics]
    /// The top of each line, then the bottom of the last one.
    private let tops: [CGFloat]
    /// The glyphs that lines keep, each shaped from one paragraph or one long line.
    private let shapedTexts: [CodeBlockShapedText]
    /// For each line that keeps its glyphs, its index in `shapedTexts` and its line there, or
    /// nothing at all when no line keeps them.
    private let shapedLines: [(text: Int32, line: Int32)]
    /// How far a glyph can paint outside its own line.
    private let overhang: CGFloat

    /// Pass the code after highlighting, because a color change can split a ligature and change
    /// the width. The block keeps an immutable copy of the code, which is the code itself if it
    /// is already immutable.
    ///
    /// - Parameter previous: The block that the previous render of the same code block made.
    ///   The new block takes each paragraph that `previous` set the same way.
    init(attributedCode: NSAttributedString, previous: CodeBlockLines? = nil) {
        let code = attributedCode.copy() as? NSAttributedString ?? NSAttributedString(attributedString: attributedCode)
        self.code = code
        let string = code.string as NSString
        var units = [unichar](repeating: 0, count: string.length)
        string.getCharacters(&units, range: NSRange(location: 0, length: string.length))
        let (paragraphs, breaks) = Self.lines(of: string, units: units)
        let matches = previous.map { Self.matches(in: $0, for: paragraphs, of: code, units: units) } ?? []

        var metrics: [Metrics] = []
        metrics.reserveCapacity(breaks.count)
        var measures = [CodeBlockLineMeasure?](repeating: nil, count: breaks.count)
        var shapedTexts: [CodeBlockShapedText] = []
        var shapedLines: [(text: Int32, line: Int32)] = []
        var shapedLineCount = 0
        func keep(_ text: CodeBlockShapedText, line: Int, as index: Int) {
            if shapedLines.isEmpty {
                shapedLines = Array(repeating: (-1, -1), count: breaks.count)
            }
            if shapedTexts.last !== text {
                shapedTexts.append(text)
            }
            shapedLines[index] = (Int32(shapedTexts.count - 1), Int32(line))
        }
        let boxes = CodeBlockGlyphBoxes()
        var span: [Int] = []
        func measureSpan() {
            guard let first = span.first, let last = span.last else { return }
            let start = breaks[first].location
            let range = NSRange(location: start, length: breaks[last].location + breaks[last].length - start)
            autoreleasepool {
                let text = range.length == code.length ? code : code.attributedSubstring(from: range)
                let typesetter = CodeBlockShapedText.typesetter(for: text)
                for index in span {
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: breaks[index].location - start, length: breaks[index].length))
                    measures[index] = CodeBlockLineMeasure(line, boxes: boxes)
                }
            }
            shapedLineCount += span.count
            span.removeAll()
        }
        func shape(_ range: NSRange, lines numbers: Range<Int>) {
            let ranges = numbers.map { NSRange(location: breaks[$0].location - range.location, length: breaks[$0].length) }
            let text = autoreleasepool {
                CodeBlockShapedText(shaping: code.attributedSubstring(from: range), lines: ranges, boxes: boxes)
            }
            for (line, index) in numbers.enumerated() {
                measures[index] = text.measures[line]
                keep(text, line: line, as: index)
            }
            shapedLineCount += ranges.count { $0.length > 0 }
        }

        for (number, paragraph) in paragraphs.enumerated() {
            if let previous, number < matches.count, matches[number] >= 0 {
                measureSpan()
                let match = previous.paragraphs[matches[number]]
                for (line, index) in paragraph.lines.enumerated() {
                    let source = match.lines.lowerBound + line
                    metrics.append(previous.metrics[source])
                    if !previous.shapedLines.isEmpty, previous.shapedLines[source].text >= 0 {
                        let kept = previous.shapedLines[source]
                        keep(previous.shapedTexts[Int(kept.text)], line: Int(kept.line), as: index)
                    }
                }
                continue
            }
            metrics.append(contentsOf: paragraph.lines.map { Self.metrics(of: breaks[$0], in: code) })
            if paragraph.isLeftToRight {
                for index in paragraph.lines where breaks[index].length > 0 {
                    guard breaks[index].length > Self.longLineLength else {
                        span.append(index)
                        continue
                    }
                    measureSpan()
                    shape(NSRange(location: breaks[index].location, length: breaks[index].length), lines: index..<index + 1)
                }
            } else {
                measureSpan()
                shape(NSRange(location: paragraph.range.location, length: paragraph.contentLength), lines: paragraph.lines)
            }
        }
        measureSpan()

        let tops = Self.place(&metrics, measures: measures)
        self.paragraphs = paragraphs
        self.metrics = metrics
        self.tops = tops
        self.shapedTexts = shapedTexts
        self.shapedLines = shapedLines
        overhang = metrics.lazy.map(\.overhang).max() ?? 0
        self.shapedLineCount = shapedLineCount
        size = CGSize(width: metrics.lazy.map(\.width).max() ?? 0, height: tops[tops.count - 1])
    }

    /// A line as its fonts and its paragraph's line height limits size it, before it is measured.
    private static func metrics(of line: LineBreak, in code: NSAttributedString) -> Metrics {
        let vertical = verticalMetrics(of: code, in: NSRange(location: line.location, length: line.end - line.location))
        return Metrics(location: line.location, length: line.length, height: vertical.height, baseline: vertical.baseline, overhang: vertical.height)
    }

    /// Adds the measures of the lines this block shaped to their metrics, and returns the top of
    /// each line followed by the bottom of the last one.
    private static func place(_ metrics: inout [Metrics], measures: [CodeBlockLineMeasure?]) -> [CGFloat] {
        var tops: [CGFloat] = [0]
        tops.reserveCapacity(metrics.count + 1)
        for index in metrics.indices {
            if let measure = measures[index] {
                let line = metrics[index]
                let ink = measure.ink.offsetBy(dx: 0, dy: line.baseline)
                metrics[index].width = measure.width
                metrics[index].ink = ink
                metrics[index].overhang = max(line.height, measure.fontHeight, ink.isNull ? 0 : max(-ink.minY, ink.maxY - line.height))
            }
            tops.append(tops[index] + metrics[index].height)
        }
        return tops
    }

    /// The lines whose glyphs paint between `minY` and `maxY`, and the area
    /// they paint there with a point to spare for antialiasing. A glyph can
    /// paint outside its own line, so the lines just outside the range are
    /// checked too.
    func paintedArea(from minY: CGFloat, to maxY: CGFloat) -> (lines: [Int], bounds: CGRect) {
        var index = firstLine(endingBelow: minY - overhang)
        var lines: [Int] = []
        var painted = CGRect.null
        while index < metrics.count, tops[index] < maxY + overhang {
            let ink = metrics[index].ink.offsetBy(dx: 0, dy: tops[index])
            if !ink.isNull, ink.maxY > minY, ink.minY < maxY {
                lines.append(index)
                painted = painted.union(ink)
            }
            index += 1
        }
        return (lines, painted.isNull ? painted : painted.insetBy(dx: -1, dy: -1))
    }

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

    func draw(_ lines: [Int], in context: CGContext, rect: CGRect, traitCollection: UITraitCollection) {
        var shaped = ShapedLines()
        draw(lines, in: context, rect: rect, traitCollection: traitCollection, reusing: &shaped)
    }

    /// Draws the lines in a context whose origin is the code's top left,
    /// skipping the glyphs that fall outside `rect`. A line that keeps its
    /// glyphs draws them. Any other line is shaped whole again unless
    /// `shaped` has it from the last draw, and afterwards `shaped` holds the
    /// short lines that this draw used.
    func draw(_ lines: [Int], in context: CGContext, rect: CGRect, traitCollection: UITraitCollection, reusing shaped: inout ShapedLines) {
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
                ShapedLine(CTTypesetterCreateLine(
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
    }

    /// Splits the code into paragraphs and lines. A paragraph separator at the
    /// very end leaves an empty last line, as it does in TextKit 2.
    private static func lines(of string: NSString, units: [unichar]) -> ([Paragraph], [LineBreak]) {
        var paragraphs: [Paragraph] = []
        var lines: [LineBreak] = []
        var location = 0
        while location < string.length {
            var end = 0
            var contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            var lineStart = location
            let firstLine = lines.count
            while true {
                let lineBreak = string.rangeOfCharacter(
                    from: lineBreaks,
                    options: .literal,
                    range: NSRange(location: lineStart, length: contentsEnd - lineStart)
                )
                let lineEnd = lineBreak.location == NSNotFound ? contentsEnd : lineBreak.location
                let terminatorEnd = lineBreak.location == NSNotFound ? end : NSMaxRange(lineBreak)
                lines.append(LineBreak(location: lineStart, length: lineEnd - lineStart, end: terminatorEnd))
                if lineBreak.location == NSNotFound {
                    break
                }
                lineStart = terminatorEnd
            }
            paragraphs.append(Paragraph(
                range: NSRange(location: location, length: end - location),
                contentLength: contentsEnd - location,
                lines: firstLine..<lines.count,
                isLeftToRight: !units[location..<contentsEnd].contains(where: mayRunRightToLeft)
            ))
            location = end
            if location == string.length, end > contentsEnd {
                lines.append(LineBreak(location: location, length: 0, end: location))
                paragraphs.append(Paragraph(
                    range: NSRange(location: location, length: 0),
                    contentLength: 0,
                    lines: lines.count - 1..<lines.count,
                    isLeftToRight: true
                ))
            }
        }
        return (paragraphs, lines)
    }

    /// For each paragraph of the new code, the index of the paragraph of `previous` that has
    /// the same range, characters and attributes, or -1. An empty paragraph measures the
    /// character before it, so it never matches.
    ///
    /// Attributes are compared through Core Foundation, because bridging each run's
    /// attributes to Swift takes longer than shaping the run.
    private static func matches(
        in previous: CodeBlockLines,
        for paragraphs: [Paragraph],
        of code: NSAttributedString,
        units: [unichar]
    ) -> [Int] {
        let previousString = previous.code.string as NSString
        guard previousString.length > 0, !paragraphs.isEmpty else { return [] }
        var previousUnits = [unichar](repeating: 0, count: previousString.length)
        previousString.getCharacters(&previousUnits, range: NSRange(location: 0, length: previousString.length))
        var runs = AttributeRuns(code)
        var previousRuns = AttributeRuns(previous.code)
        var matches = [Int](repeating: -1, count: paragraphs.count)
        var candidate = 0
        for (number, paragraph) in paragraphs.enumerated() where paragraph.range.length > 0 {
            while candidate < previous.paragraphs.count, previous.paragraphs[candidate].range.location < paragraph.range.location {
                candidate += 1
            }
            guard candidate < previous.paragraphs.count else { break }
            let other = previous.paragraphs[candidate]
            guard other.range == paragraph.range,
                  other.contentLength == paragraph.contentLength,
                  other.lines.count == paragraph.lines.count
            else { continue }
            let range = paragraph.range
            let sameUnits = units.withUnsafeBufferPointer { units in
                previousUnits.withUnsafeBufferPointer { previousUnits in
                    let size = range.length * MemoryLayout<unichar>.size
                    return memcmp(units.baseAddress! + range.location, previousUnits.baseAddress! + range.location, size) == 0
                }
            }
            guard sameUnits else { continue }
            var location = range.location
            var sameAttributes = true
            while sameAttributes, location < NSMaxRange(range) {
                let (attributes, end) = runs.attributes(at: location)
                let (previousAttributes, previousEnd) = previousRuns.attributes(at: location)
                sameAttributes = attributes === previousAttributes || CFEqual(attributes, previousAttributes)
                location = min(end, previousEnd)
            }
            if sameAttributes {
                matches[number] = candidate
            }
        }
        return matches
    }

    /// Reads the attribute runs of a text in increasing order, one run at a time.
    private struct AttributeRuns {
        private let text: CFAttributedString
        private var run = CFRange(location: 0, length: 0)
        private var attributes: CFDictionary?

        init(_ text: NSAttributedString) {
            self.text = text as CFAttributedString
        }

        /// The attributes at `location`, and the end of their run.
        mutating func attributes(at location: Int) -> (CFDictionary, Int) {
            if let attributes, location >= run.location, location < run.location + run.length {
                return (attributes, run.location + run.length)
            }
            let found = CFAttributedStringGetAttributes(text, location, &run)!
            attributes = found
            return (found, run.location + run.length)
        }
    }

    private func firstLine(endingBelow limit: CGFloat) -> Int {
        var low = 0
        var high = metrics.count
        while low < high {
            let middle = (low + high) / 2
            if tops[middle + 1] <= limit {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// Whether a character can take part in right-to-left text. Letters of
    /// right-to-left scripts, Arabic digits and directional formatting
    /// characters can. A paragraph without any of them sets every character
    /// left to right, whatever text is around it. Characters above U+FFFF are
    /// matched by their high surrogate.
    private static func mayRunRightToLeft(_ unit: unichar) -> Bool {
        switch unit {
        case 0x0590...0x08FF, 0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFB1D...0xFDFF, 0xFE70...0xFEFE:
            return true
        case 0xD802...0xD803, 0xD83A...0xD83B:
            return true
        default:
            return false
        }
    }

    /// The code as Core Text sets it. The color comes from the context, so a
    /// dynamic color follows the view's appearance.
    private static func shapingText(of code: NSAttributedString, in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: code.attributedSubstring(from: range))
        text.addAttribute(colorFromContext, value: true, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// TextKit 2 sizes a line from the fonts the text asks for, not the fonts
    /// that substitute for missing glyphs. It clamps the ascent plus the
    /// descent to the paragraph's line height limits, keeps the descent at the
    /// bottom of that height, and adds the leading below it (measured on iOS
    /// 26.5 and 27.2, 2026-12-08).
    private static func verticalMetrics(of code: NSAttributedString, in range: NSRange) -> (height: CGFloat, baseline: CGFloat) {
        let characters = range.length > 0 ? range : NSRange(location: max(range.location - 1, 0), length: min(code.length, 1))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        code.enumerateAttribute(.font, in: characters, options: .longestEffectiveRangeNotRequired) { value, _, _ in
            let font = value as? UIFont ?? UIFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
            ascent = max(ascent, font.ascender)
            descent = max(descent, -font.descender)
            leading = max(leading, font.leading)
        }
        var height = ascent + descent
        if characters.length > 0, let style = code.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle {
            if style.minimumLineHeight > 0 {
                height = max(height, style.minimumLineHeight)
            }
            if style.maximumLineHeight > 0 {
                height = min(height, style.maximumLineHeight)
            }
        }
        return (height + leading, height - descent)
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
