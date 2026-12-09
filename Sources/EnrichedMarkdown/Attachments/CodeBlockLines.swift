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

    /// Whether `unit` breaks a line inside a paragraph. TextKit 2 ends a line at each of these
    /// but keeps one bidirectional context across them.
    private static func isLineBreak(_ unit: unichar) -> Bool {
        unit == 0x2028 || unit == 0x0085 || unit == 0x000C
    }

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

        let unmatchedLength = matches.isEmpty ? units.count : breaks.indices.reduce(0) { matches[$1] == nil ? $0 + breaks[$1].length : $0 }
        var build = Build(code: code, units: units, breaks: breaks, shapesMostOfTheCode: unmatchedLength * 2 >= units.count)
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
                let lineBreak = units[lineStart..<contentsEnd].firstIndex(where: isLineBreak)
                let lineEnd = lineBreak ?? contentsEnd
                let terminatorEnd = lineBreak.map { $0 + 1 } ?? end
                lines.append(LineBreak(location: lineStart, length: lineEnd - lineStart, end: terminatorEnd))
                guard lineBreak != nil else { break }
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
    private static func verticalMetrics(of code: NSAttributedString, in range: NSRange, kerning: inout KerningFonts) -> VerticalMetrics {
        let characters = range.length > 0 ? range : NSRange(location: max(range.location - 1, 0), length: min(code.length, 1))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        var kerns = false
        code.enumerateAttribute(.font, in: characters, options: .longestEffectiveRangeNotRequired) { value, _, _ in
            guard let font = value as? UIFont else {
                kerns = true
                let font = UIFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
                ascent = max(ascent, font.ascender)
                descent = max(descent, -font.descender)
                leading = max(leading, font.leading)
                return
            }
            ascent = max(ascent, font.ascender)
            descent = max(descent, -font.descender)
            leading = max(leading, font.leading)
            kerns = kerns || kerning.kerns(font)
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
        return VerticalMetrics(height: height + leading, baseline: height - descent, kerns: kerns)
    }

    /// A typesetter over `text`, which holds a range of the code from `start` on.
    struct Shaping {
        let text: NSAttributedString
        let typesetter: CTTypesetter
        let start: Int
    }

    /// A line's height and baseline before it is measured, and whether a font of the line kerns.
    struct VerticalMetrics {
        let height: CGFloat
        let baseline: CGFloat
        let kerns: Bool
    }

    /// Which fonts of a block have a kerning table, looked up once for each font.
    struct KerningFonts {
        private var last: (font: UIFont, kerns: Bool)?
        private var known: [ObjectIdentifier: Bool] = [:]

        mutating func kerns(_ font: UIFont) -> Bool {
            if let last, last.font === font {
                return last.kerns
            }
            let kerns = known[ObjectIdentifier(font)] ?? CodeBlockShapedText.hasKerningTable(font)
            known[ObjectIdentifier(font)] = kerns
            last = (font, kerns)
            return kerns
        }
    }
}

private extension CodeBlockLines {
    /// The lines of a block while it is built, with the glyphs that they keep.
    struct Build {
        let code: NSAttributedString
        let units: [unichar]
        let breaks: [LineBreak]
        /// Whether the render shapes at least half of the code. One typesetter over all of the
        /// code then costs less than copying the text of each line it shapes.
        let shapesMostOfTheCode: Bool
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
        /// Whether Core Text's limit on a long string moves no glyph of the lines in `span`.
        private var spanShapesAlike = true
        private var kerning = KerningFonts()
        /// The default typesetter over all of `code`, once a line uses it.
        private var codeTypesetter: CTTypesetter?
        private let cache = CodeBlockShapingCache()

        init(code: NSAttributedString, units: [unichar], breaks: [LineBreak], shapesMostOfTheCode: Bool) {
            self.code = code
            self.units = units
            self.breaks = breaks
            self.shapesMostOfTheCode = shapesMostOfTheCode
            metrics.reserveCapacity(breaks.count)
            measures = Array(repeating: nil, count: breaks.count)
        }

        /// Adds a line of a left-to-right paragraph. A short line waits to be measured with the
        /// short lines after it. A long line is shaped at once and keeps its glyphs.
        mutating func addLine(_ index: Int) {
            let line = breaks[index]
            let kerns = addMetrics(of: line)
            guard line.length > 0 else { return }
            let shapesAlike = !kerns && units[line.location..<line.location + line.length].allSatisfy(CodeBlockShapedText.isPlainCharacter)
            guard line.length > CodeBlockLines.longLineLength else {
                span.append(index)
                spanShapesAlike = spanShapesAlike && shapesAlike
                return
            }
            measureSpan()
            shape(NSRange(location: line.location, length: line.length), lines: index..<index + 1, shapesAlike: shapesAlike)
        }

        /// Adds a paragraph with right-to-left text, shaped whole.
        mutating func addParagraph(_ paragraph: Paragraph) {
            for index in paragraph.lines {
                addMetrics(of: breaks[index])
            }
            measureSpan()
            shape(NSRange(location: paragraph.range.location, length: paragraph.contentLength), lines: paragraph.lines, shapesAlike: false)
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
                addMetrics(of: breaks[index])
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
            let shapesAlike = spanShapesAlike
            autoreleasepool {
                let shaping = shaping(range, shapesAlike: shapesAlike)
                for index in span {
                    let line = CTTypesetterCreateLine(
                        shaping.typesetter,
                        CFRange(location: breaks[index].location - shaping.start, length: breaks[index].length)
                    )
                    measures[index] = CodeBlockLineMeasure(line, text: shaping.text, cache: cache)
                }
            }
            shapedLineCount += span.count
            span.removeAll()
            spanShapesAlike = true
        }

        /// A line as its fonts and its paragraph's line height limits size it, before it is
        /// measured. Returns whether a font of the line kerns.
        @discardableResult
        private mutating func addMetrics(of line: LineBreak) -> Bool {
            let vertical = CodeBlockLines.verticalMetrics(
                of: code,
                in: NSRange(location: line.location, length: line.end - line.location),
                kerning: &kerning
            )
            metrics.append(Metrics(
                location: line.location,
                length: line.length,
                height: vertical.height,
                baseline: vertical.baseline,
                overhang: vertical.height
            ))
            return vertical.kerns
        }

        /// The typesetter that shapes `range`.
        /// If the lines shape alike with Core Text's limit and the render shapes most of the code,
        /// one default typesetter over all of the code shapes them, so their text is not copied.
        private mutating func shaping(_ range: NSRange, shapesAlike: Bool) -> Shaping {
            if shapesAlike, shapesMostOfTheCode || range.length == code.length {
                let typesetter = codeTypesetter ?? CodeBlockShapedText.typesetter(for: code, shapesAlike: true)
                codeTypesetter = typesetter
                return Shaping(text: code, typesetter: typesetter, start: 0)
            }
            let text = range.length == code.length ? code : code.attributedSubstring(from: range)
            return Shaping(text: text, typesetter: CodeBlockShapedText.typesetter(for: text, shapesAlike: shapesAlike), start: range.location)
        }

        /// Shapes `range` and keeps the glyphs of its lines. Lines with the same characters and
        /// attributes share one copy of their glyphs, including glyphs that the previous render
        /// shaped. Lines are found by a hash of all their characters, because long lines of a log
        /// that differ only in the middle share their `NSString` hash.
        private mutating func shape(_ range: NSRange, lines numbers: Range<Int>, shapesAlike: Bool) {
            let hash = CodeBlockShapedText.hash(of: units[range.location..<NSMaxRange(range)])
            let text: CodeBlockShapedText
            if let known = shapedByHash[hash]?.first(where: { holdTheSameText($0.range, range) }) {
                text = known.text
            } else {
                let shaped = autoreleasepool {
                    let shaping = shaping(range, shapesAlike: shapesAlike)
                    let ranges = numbers.map { NSRange(location: breaks[$0].location - shaping.start, length: breaks[$0].length) }
                    return CodeBlockShapedText(shaping: shaping.text, lines: ranges, typesetter: shaping.typesetter, sourceHash: hash, cache: cache)
                }
                text = shaped
                shapedByHash[hash, default: []].append((text, range))
                shapedLineCount += numbers.count { breaks[$0].length > 0 }
            }
            for (line, index) in numbers.enumerated() {
                measures[index] = text.measures[line]
                keep(text, line: line, as: index)
            }
        }

        /// Whether two ranges of the code hold the same characters with the same attributes.
        private func holdTheSameText(_ one: NSRange, _ other: NSRange) -> Bool {
            one.length == other.length
                && units[one.location..<NSMaxRange(one)].elementsEqual(units[other.location..<NSMaxRange(other)])
                && code.attributedSubstring(from: one).isEqual(to: code.attributedSubstring(from: other))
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
