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
/// passes the block that the previous render made, the new block takes from it each line with
/// the same characters and attributes, with its measurements and any glyphs it keeps, and
/// shapes only the other lines. A paragraph with right-to-left text has to match as a whole.
/// Lines match only before the first change and after the last one, so lines that an insert
/// moves still match. Shaping reads nothing but the characters and their attributes, and the
/// lines never wrap, so such a line sets exactly as before.
///
/// Nothing in a block changes after it renders, and it keeps no Core Text layout object, so a
/// block made on the render queue draws on the main thread, and the next render reads it on
/// the render queue.
final class CodeBlockLines {
    /// The length in UTF-16 code units above which a left-to-right line keeps its glyphs.
    static let longLineLength = 1000

    /// The width of the widest line without its trailing whitespace, and the bottom of the last
    /// line. A line keeps its baseline above the descent of the fonts that the code asks for, so
    /// the height also covers how far a deeper font that Core Text substitutes on the last line
    /// reaches below it.
    let size: CGSize

    var count: Int { metrics.count }

    /// How many lines this block shaped itself. Every other line is empty or came from the
    /// previous render's block.
    let shapedLineCount: Int

    struct Metrics {
        var location: Int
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
        /// The ascent, descent and leading of the fonts that set the line, added up.
        var fontHeight: CGFloat = 0

        /// The measure the line was placed with, or nil for an empty line.
        var measure: CodeBlockLineMeasure? {
            guard length > 0 else { return nil }
            return CodeBlockLineMeasure(width: width, fontHeight: fontHeight, ink: ink.offsetBy(dx: 0, dy: -baseline))
        }
    }

    struct Paragraph {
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
    struct LineBreak {
        let location: Int
        let length: Int
        let end: Int
    }

    /// Line breaks inside a paragraph. TextKit 2 ends a line at each of them
    /// but keeps one bidirectional context across them.
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")

    let code: NSAttributedString
    let paragraphs: [Paragraph]
    let metrics: [Metrics]
    /// The top of each line, then the bottom of the last one.
    let tops: [CGFloat]
    /// The glyphs that lines keep, each shaped from one paragraph or one long line.
    let shapedTexts: [CodeBlockShapedText]
    /// For each line that keeps its glyphs, its index in `shapedTexts` and its line there, or
    /// nothing at all when no line keeps them.
    let shapedLines: [(text: Int32, line: Int32)]
    /// How far a glyph can paint outside its own line.
    let overhang: CGFloat

    /// Pass the code after highlighting, because a color change can split a ligature and change
    /// the width. The block keeps an immutable copy of the code, which is the code itself if it
    /// is already immutable.
    ///
    /// - Parameter previous: The block that the previous render of the same code block made.
    ///   The new block takes each line that `previous` set the same way.
    init(attributedCode: NSAttributedString, previous: CodeBlockLines? = nil) {
        let code = attributedCode.copy() as? NSAttributedString ?? NSAttributedString(attributedString: attributedCode)
        self.code = code
        let string = code.string as NSString
        var units = [unichar](repeating: 0, count: string.length)
        string.getCharacters(&units, range: NSRange(location: 0, length: string.length))
        let (paragraphs, breaks) = Self.lines(of: string, units: units)
        let matches = previous.map { Self.matches(in: $0, for: paragraphs, breaks, of: code, units: units) } ?? []

        var build = Build(code: code, breaks: breaks)
        for paragraph in paragraphs {
            if !paragraph.isLeftToRight, matches.isEmpty || matches[paragraph.lines.lowerBound] == nil {
                build.addParagraph(paragraph)
                continue
            }
            for index in paragraph.lines {
                if let previous, !matches.isEmpty, let match = matches[index] {
                    build.take(match, from: previous, as: index)
                } else {
                    build.addLine(index)
                }
            }
        }
        build.measureSpan()

        var metrics = build.metrics
        let tops = Self.place(&metrics, measures: build.measures)
        self.paragraphs = paragraphs
        self.metrics = metrics
        self.tops = tops
        shapedTexts = build.shapedTexts
        shapedLines = build.shapedLines
        overhang = metrics.lazy.map(\.overhang).max() ?? 0
        shapedLineCount = build.shapedLineCount
        var bottom = tops[tops.count - 1]
        if let last = metrics.last, last.length > 0 {
            let range = NSRange(location: last.location, length: last.length)
            let fonts = ShapingFonts(of: attributedCode, in: range, unsetFont: CodeBlockAttachmentStyle.defaultFont)
            bottom += max(fonts.descent - fonts.requestedDescent, 0)
        }
        size = CGSize(width: metrics.lazy.map(\.width).max() ?? 0, height: bottom)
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
                metrics[index].fontHeight = measure.fontHeight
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
}

private extension CodeBlockLines {
    /// The lines of a block while it is built, with the glyphs that they keep.
    struct Build {
        let code: NSAttributedString
        let breaks: [LineBreak]
        private(set) var metrics: [Metrics] = []
        private(set) var measures: [CodeBlockLineMeasure?]
        private(set) var shapedTexts: [CodeBlockShapedText] = []
        private(set) var shapedLines: [(text: Int32, line: Int32)] = []
        private(set) var shapedLineCount = 0
        private var textIndices: [ObjectIdentifier: Int32] = [:]
        /// The glyphs that this block keeps, by the hash of the characters they were shaped
        /// from, with where those characters are in `code`.
        private var shapedByHash: [Int: [(text: CodeBlockShapedText, range: NSRange)]] = [:]
        /// Short lines in a row. One typesetter measures them together.
        private var span: [Int] = []
        private let cache = CodeBlockShapingCache()

        init(code: NSAttributedString, breaks: [LineBreak]) {
            self.code = code
            self.breaks = breaks
            metrics.reserveCapacity(breaks.count)
            measures = Array(repeating: nil, count: breaks.count)
        }

        /// Adds a line of a left-to-right paragraph. A short line waits to be measured with the
        /// short lines after it. A long line is shaped at once and keeps its glyphs.
        mutating func addLine(_ index: Int) {
            let line = breaks[index]
            metrics.append(CodeBlockLines.metrics(of: line, in: code))
            guard line.length > 0 else { return }
            guard line.length > CodeBlockLines.longLineLength else {
                span.append(index)
                return
            }
            measureSpan()
            shape(NSRange(location: line.location, length: line.length), lines: index..<index + 1)
        }

        /// Adds a paragraph with right-to-left text, shaped whole.
        mutating func addParagraph(_ paragraph: Paragraph) {
            metrics.append(contentsOf: paragraph.lines.map { CodeBlockLines.metrics(of: breaks[$0], in: code) })
            measureSpan()
            shape(NSRange(location: paragraph.range.location, length: paragraph.contentLength), lines: paragraph.lines)
        }

        /// Adds line `index` as `previous` set it.
        mutating func take(_ match: Match, from previous: CodeBlockLines, as index: Int) {
            measureSpan()
            let source = previous.metrics[match.line]
            if match.includesBreak {
                var line = source
                line.location = breaks[index].location
                metrics.append(line)
            } else {
                metrics.append(CodeBlockLines.metrics(of: breaks[index], in: code))
                measures[index] = source.measure
            }
            if !previous.shapedLines.isEmpty, previous.shapedLines[match.line].text >= 0 {
                let kept = previous.shapedLines[match.line]
                let text = previous.shapedTexts[Int(kept.text)]
                let isFirstUse = textIndices[ObjectIdentifier(text)] == nil
                keep(text, line: Int(kept.line), as: index)
                if isFirstUse, text.measures.count == 1 {
                    shapedByHash[text.sourceHash, default: []].append((text, NSRange(location: breaks[index].location, length: breaks[index].length)))
                }
            }
        }

        /// Measures the short lines that wait, with one typesetter over all of them.
        mutating func measureSpan() {
            guard let first = span.first, let last = span.last else { return }
            let start = breaks[first].location
            let range = NSRange(location: start, length: breaks[last].location + breaks[last].length - start)
            autoreleasepool {
                let text = range.length == code.length ? code : code.attributedSubstring(from: range)
                let typesetter = CodeBlockShapedText.typesetter(for: text)
                for index in span {
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: breaks[index].location - start, length: breaks[index].length))
                    measures[index] = CodeBlockLineMeasure(line, text: text, cache: cache)
                }
            }
            shapedLineCount += span.count
            span.removeAll()
        }

        /// Shapes `range` and keeps the glyphs of its lines. Lines with the same characters and
        /// attributes share one copy of their glyphs, including glyphs that the previous render
        /// shaped. Lines are found by a hash of all their characters, because long lines of a log
        /// that differ only in the middle share their `NSString` hash.
        private mutating func shape(_ range: NSRange, lines numbers: Range<Int>) {
            let source = code.attributedSubstring(from: range)
            let hash = CodeBlockShapedText.hash(of: source)
            let text: CodeBlockShapedText
            let known = shapedByHash[hash]?.first { candidate in
                candidate.range.length == range.length && code.attributedSubstring(from: candidate.range).isEqual(to: source)
            }
            if let known {
                text = known.text
            } else {
                let ranges = numbers.map { NSRange(location: breaks[$0].location - range.location, length: breaks[$0].length) }
                text = autoreleasepool {
                    CodeBlockShapedText(shaping: source, lines: ranges, sourceHash: hash, cache: cache)
                }
                shapedByHash[hash, default: []].append((text, range))
                shapedLineCount += ranges.count { $0.length > 0 }
            }
            for (line, index) in numbers.enumerated() {
                measures[index] = text.measures[line]
                keep(text, line: line, as: index)
            }
        }

        private mutating func keep(_ text: CodeBlockShapedText, line: Int, as index: Int) {
            if shapedLines.isEmpty {
                shapedLines = Array(repeating: (-1, -1), count: breaks.count)
            }
            let textIndex = textIndices[ObjectIdentifier(text)] ?? {
                shapedTexts.append(text)
                let textIndex = Int32(shapedTexts.count - 1)
                textIndices[ObjectIdentifier(text)] = textIndex
                return textIndex
            }()
            shapedLines[index] = (textIndex, Int32(line))
        }
    }
}
