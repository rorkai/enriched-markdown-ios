import CoreText
import UIKit

/// A code block's code set by Core Text, one line for each line break, with no wrapping.
///
/// Every line is shaped whole, as TextKit 2 shapes it, once when the block renders. That gives
/// each line an exact top, width and ink, so a tile anywhere in the block finds its lines
/// without laying out the lines above it.
///
/// A line longer than ``longLineLength`` and every line of a paragraph with right-to-left text
/// keep their glyphs from that shaping. Shaping such a line again would take too long, or would
/// need the lines around it. A tile shapes each other line again when it draws it, and only
/// the view that draws the tile keeps those lines, for its next draw.
///
/// Nothing in a block changes after it renders, and it keeps no Core Text layout object, so a
/// block made on the render queue draws on the main thread.
final class CodeBlockLines {
    /// The length in UTF-16 code units above which a left-to-right line keeps its glyphs.
    static let longLineLength = 1000

    /// The width of the widest line without its trailing whitespace, and the bottom of the last line.
    let size: CGSize

    var count: Int { metrics.count }

    private struct Metrics {
        let location: Int
        let length: Int
        let height: CGFloat
        /// The baseline's distance from the line's top.
        let baseline: CGFloat
        var width: CGFloat = 0
        /// The area the line's glyphs can paint in the code, or null when they paint nothing.
        var ink = CGRect.null
    }

    private struct Paragraph {
        let range: NSRange
        let lines: Range<Int>
        /// Whether the paragraph has no character that can run right to left,
        /// so each of its lines is set the same way on its own.
        let isLeftToRight: Bool
    }

    /// Line breaks inside a paragraph. TextKit 2 ends a line at each of them
    /// but keeps one bidirectional context across them.
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")
    private static let colorFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    private let code: NSAttributedString
    private let metrics: [Metrics]
    /// The top of each line, then the bottom of the last one.
    private let tops: [CGFloat]
    /// The glyphs of the lines that keep them, for each range of the code they were shaped from.
    private let shapedRanges: [CodeBlockShapedRange]
    /// For each line that keeps its glyphs, its index in `shapedRanges` and its line there, or
    /// nothing at all when no line keeps them.
    private let shapedLines: [(range: Int32, line: Int32)]
    /// How far a glyph can paint outside its own line.
    private let overhang: CGFloat

    /// Pass the code after highlighting, because a color change can split a
    /// ligature and change the width. The block keeps an immutable copy of
    /// the code, which is the code itself if it is already immutable. Other
    /// blocks may read it on other threads.
    init(attributedCode: NSAttributedString) {
        let code = attributedCode.copy() as? NSAttributedString ?? NSAttributedString(attributedString: attributedCode)
        self.code = code
        let string = code.string as NSString
        var units = [unichar](repeating: 0, count: string.length)
        string.getCharacters(&units, range: NSRange(location: 0, length: string.length))
        let (paragraphs, lines) = Self.lines(of: code, units: units)
        var metrics = lines
        var tops: [CGFloat] = [0]
        for line in lines {
            tops.append(tops[tops.count - 1] + line.height)
        }

        var measures = [CodeBlockLineMeasure?](repeating: nil, count: lines.count)
        var shapedRanges: [CodeBlockShapedRange] = []
        var shapedLines: [(range: Int32, line: Int32)] = []
        func keep(_ shaped: CodeBlockShapedRange, lines numbers: Range<Int>) {
            if shapedLines.isEmpty {
                shapedLines = Array(repeating: (-1, -1), count: lines.count)
            }
            shapedRanges.append(shaped)
            for (line, index) in numbers.enumerated() {
                shapedLines[index] = (Int32(shapedRanges.count - 1), Int32(line))
                measures[index] = shaped.text.measures[line]
            }
        }
        let boxes = CodeBlockGlyphBoxes()
        var span: [Int] = []
        func measureSpan() {
            guard let first = span.first, let last = span.last else { return }
            let start = lines[first].location
            let end = lines[last].location + lines[last].length
            let range = NSRange(location: start, length: end - start)
            autoreleasepool {
                let text = range.length == code.length ? code : code.attributedSubstring(from: range)
                let typesetter = CodeBlockShapedText.typesetter(for: text)
                for index in span {
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: lines[index].location - start, length: lines[index].length))
                    measures[index] = CodeBlockLineMeasure(line, boxes: boxes)
                }
            }
            span.removeAll()
        }
        for paragraph in paragraphs {
            if paragraph.isLeftToRight {
                for index in paragraph.lines where lines[index].length > 0 {
                    let range = NSRange(location: lines[index].location, length: lines[index].length)
                    guard range.length > Self.longLineLength else {
                        span.append(index)
                        continue
                    }
                    measureSpan()
                    let shaped = CodeBlockShapedText.lines(
                        of: code,
                        in: range,
                        lines: [NSRange(location: 0, length: range.length)],
                        boxes: boxes
                    )
                    keep(shaped, lines: index..<index + 1)
                }
            } else {
                measureSpan()
                let ranges = paragraph.lines.map {
                    NSRange(location: lines[$0].location - paragraph.range.location, length: lines[$0].length)
                }
                let shaped = CodeBlockShapedText.lines(of: code, in: paragraph.range, lines: ranges, boxes: boxes)
                keep(shaped, lines: paragraph.lines)
            }
        }
        measureSpan()

        var width: CGFloat = 0
        var overhang: CGFloat = 0
        for index in metrics.indices {
            let line = metrics[index]
            overhang = max(overhang, line.height)
            guard let measure = measures[index] else { continue }
            metrics[index].width = measure.width
            width = max(width, measure.width)
            overhang = max(overhang, measure.fontHeight)
            guard !measure.ink.isNull else { continue }
            metrics[index].ink = measure.ink.offsetBy(dx: 0, dy: tops[index] + line.baseline)
            overhang = max(overhang, -measure.ink.minY - line.baseline, measure.ink.maxY - (line.height - line.baseline))
        }
        self.metrics = metrics
        self.tops = tops
        self.shapedRanges = shapedRanges
        self.shapedLines = shapedLines
        self.overhang = overhang
        size = CGSize(width: width, height: tops[tops.count - 1])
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
            let ink = metrics[index].ink
            if !ink.isNull, ink.maxY > minY, ink.minY < maxY {
                lines.append(index)
                painted = painted.union(ink)
            }
            index += 1
        }
        return (lines, painted.isNull ? painted : painted.insetBy(dx: -1, dy: -1))
    }

    /// Short lines that a tile shaped, by line number, for the tile's next draw. A tile that moves
    /// keeps most of its lines, and only the view that draws the tile holds these.
    typealias ShapedLines = [Int: CTLine]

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
            if !shapedLines.isEmpty, shapedLines[index].range >= 0 {
                let kept = shapedLines[index]
                shapedRanges[Int(kept.range)].text.draw(line: Int(kept.line), in: context, baseline: baseline, from: minX, to: maxX, fill: fill)
                continue
            }
            let ctLine = shaped[index] ?? autoreleasepool {
                CTTypesetterCreateLine(
                    CodeBlockShapedText.typesetter(for: Self.shapingText(of: code, in: NSRange(location: line.location, length: line.length))),
                    CFRange(location: 0, length: 0)
                )
            }
            drawn[index] = ctLine
            for run in CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? [] {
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
    private static func lines(of code: NSAttributedString, units: [unichar]) -> ([Paragraph], [Metrics]) {
        let string = code.string as NSString
        var paragraphs: [Paragraph] = []
        var lines: [Metrics] = []
        func addLine(location: Int, length: Int, terminatorEnd: Int) {
            let vertical = verticalMetrics(of: code, in: NSRange(location: location, length: terminatorEnd - location))
            lines.append(Metrics(location: location, length: length, height: vertical.height, baseline: vertical.baseline))
        }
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
                addLine(location: lineStart, length: lineEnd - lineStart, terminatorEnd: terminatorEnd)
                if lineBreak.location == NSNotFound {
                    break
                }
                lineStart = terminatorEnd
            }
            paragraphs.append(Paragraph(
                range: NSRange(location: location, length: contentsEnd - location),
                lines: firstLine..<lines.count,
                isLeftToRight: !units[location..<contentsEnd].contains(where: mayRunRightToLeft)
            ))
            location = end
            if location == string.length, end > contentsEnd {
                addLine(location: location, length: 0, terminatorEnd: location)
                paragraphs.append(Paragraph(range: NSRange(location: location, length: 0), lines: lines.count - 1..<lines.count, isLeftToRight: true))
            }
        }
        return (paragraphs, lines)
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
