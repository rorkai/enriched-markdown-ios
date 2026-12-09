import CoreText
import UIKit

/// A code block's code set by Core Text, one line for each line break, with no wrapping.
///
/// Every line is shaped once when the block renders. That gives each line an
/// exact top, so a tile anywhere in the block finds its lines without laying
/// out the lines above it. Drawing shapes a tile's lines again and keeps them
/// in a cache that all blocks share.
final class CodeBlockLines {
    /// The width of the widest line without its trailing whitespace, and the bottom of the last line.
    let size: CGSize

    var count: Int { metrics.count }

    private struct Metrics {
        let paragraph: Int
        let location: Int
        let length: Int
        let height: CGFloat
        /// The baseline's distance from the line's top.
        let baseline: CGFloat
        var width: CGFloat = 0
    }

    private struct Paragraph {
        let range: NSRange
        let lineCount: Int
        /// Whether the paragraph has no character that can run right to left,
        /// so its lines can be shaped and cut without the lines around them.
        let isLeftToRight: Bool
        /// Whether every character comes before U+0300, where the combining
        /// marks start. Core Text moves no glyph of such text up or down, so
        /// the line's own ascent and descent bound its glyphs.
        let isLatin: Bool
    }

    /// Line breaks inside a paragraph. TextKit 2 ends a line at each of them
    /// but keeps one bidirectional context across them.
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")
    /// Finding the ink of a line this wide means rasterizing every glyph of it,
    /// so such a line counts its whole typographic box as painted.
    private static let widestLineWithMeasuredInk: CGFloat = 8192
    private static let colorFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    private let owner: Int
    private let code: NSAttributedString
    private let paragraphs: [Paragraph]
    private let metrics: [Metrics]
    /// The top of each line, then the bottom of the last one.
    private let tops: [CGFloat]
    private let pieces: [Int: [CodeBlockLinePiece]]
    /// How far a glyph can paint outside its own line.
    private let overhang: CGFloat
    /// The typesetters of the paragraphs with right-to-left text in which a
    /// line shaped on its own differs from the same line shaped with the lines
    /// around it. Building a typesetter takes time in proportion to the
    /// paragraph's length, so it is built once while the block renders and
    /// kept for drawing.
    private let paragraphTypesetters: [Int: CTTypesetter]
    private var inks: [CGRect?]

    /// Pass the code after highlighting. A color change can split a ligature
    /// and change the width. The color itself changes no width, so a
    /// left-to-right paragraph is measured as written, without the copy that
    /// drawing makes.
    init(attributedCode code: NSAttributedString) {
        owner = CodeBlockLineCache.shared.makeOwner()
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

        var width: CGFloat = 0
        var overhang: CGFloat = 0
        var pieces: [Int: [CodeBlockLinePiece]] = [:]
        var paragraphTypesetters: [Int: CTTypesetter] = [:]
        var blockTypesetter: CTTypesetter?
        var bidiTypesetter: (paragraph: Int, typesetter: CTTypesetter)?
        var fontBounds: [ObjectIdentifier: (font: UIFont, box: CGRect)] = [:]
        for index in metrics.indices {
            let line = metrics[index]
            overhang = max(overhang, line.height)
            guard line.length > 0 else { continue }
            let paragraph = paragraphs[line.paragraph]
            let shaped: CTLine
            let offset: Int
            if paragraph.isLeftToRight {
                let typesetter = blockTypesetter ?? CTTypesetterCreateWithAttributedString(code)
                blockTypesetter = typesetter
                shaped = CTTypesetterCreateLine(typesetter, CFRange(location: line.location, length: line.length))
                offset = 0
            } else {
                let typesetter: CTTypesetter
                if let current = bidiTypesetter, current.paragraph == line.paragraph {
                    typesetter = current.typesetter
                } else {
                    typesetter = CTTypesetterCreateWithAttributedString(Self.shapingText(of: code, in: paragraph.range))
                    bidiTypesetter = (line.paragraph, typesetter)
                }
                shaped = CTTypesetterCreateLine(typesetter, CFRange(location: line.location - paragraph.range.location, length: line.length))
                offset = paragraph.range.location
                if paragraph.lineCount > 1, paragraphTypesetters[line.paragraph] == nil {
                    let lineRange = NSRange(location: line.location, length: line.length)
                    let alone = CTLineCreateWithAttributedString(Self.shapingText(of: code, in: lineRange))
                    if CodeBlockLinePiece.glyphs(of: alone, offset: line.location) != CodeBlockLinePiece.glyphs(of: shaped, offset: offset) {
                        paragraphTypesetters[line.paragraph] = typesetter
                    }
                }
            }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let typographic = CGFloat(CTLineGetTypographicBounds(shaped, &ascent, &descent, &leading))
            metrics[index].width = typographic
            let trailingWhitespace = CGFloat(CTLineGetTrailingWhitespaceWidth(shaped))
            if trailingWhitespace > 0 {
                let trailing = Self.trailingInk(of: shaped, in: string, units: units, offset: offset, location: line.location, length: line.length)
                metrics[index].width = max(typographic - trailingWhitespace, trailing.isNull ? 0 : min(trailing.maxX, typographic))
            }
            width = max(width, metrics[index].width)
            overhang = max(overhang, ascent + descent + leading)
            if !paragraph.isLatin {
                let extent = Self.verticalExtent(of: shaped, fontBounds: &fontBounds)
                overhang = max(overhang, extent.above - line.baseline, extent.below - (line.height - line.baseline))
            }
            if paragraph.isLeftToRight, line.length > CodeBlockLinePiece.length {
                pieces[index] = CodeBlockLinePiece.pieces(of: shaped, in: code, units: units, location: line.location, length: line.length)
            }
        }
        self.paragraphs = paragraphs
        self.metrics = metrics
        self.tops = tops
        self.pieces = pieces
        self.overhang = overhang
        self.paragraphTypesetters = paragraphTypesetters
        inks = Array(repeating: nil, count: metrics.count)
        size = CGSize(width: width, height: tops[tops.count - 1])
    }

    deinit {
        CodeBlockLineCache.shared.removeAll(owner: owner)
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
            let ink = ink(at: index)
            if !ink.isNull, ink.maxY > minY, ink.minY < maxY {
                lines.append(index)
                painted = painted.union(ink)
            }
            index += 1
        }
        return (lines, painted.isNull ? painted : painted.insetBy(dx: -1, dy: -1))
    }

    /// Draws the lines in a context whose origin is the code's top left,
    /// skipping the pieces and the glyphs of long left-to-right runs that
    /// fall outside `rect`.
    func draw(_ lines: [Int], in context: CGContext, rect: CGRect, traitCollection: UITraitCollection) {
        var colors: [ObjectIdentifier: CGColor] = [:]
        let minX = rect.minX - overhang
        let maxX = rect.maxX + overhang
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for index in lines {
            let baseline = tops[index] + metrics[index].baseline
            for (shaped, originX) in shapedLines(at: index, from: minX, to: maxX) {
                for run in CTLineGetGlyphRuns(shaped) as? [CTRun] ?? [] {
                    guard let glyphs = Self.glyphs(of: run, from: minX - originX, to: maxX - originX) else { continue }
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    let color = attributes[NSAttributedString.Key.foregroundColor.rawValue] as? UIColor ?? .label
                    let resolved = colors[ObjectIdentifier(color)] ?? color.resolvedColor(with: traitCollection).cgColor
                    colors[ObjectIdentifier(color)] = resolved
                    context.setFillColor(resolved)
                    context.textPosition = CGPoint(x: originX, y: baseline)
                    CTRunDraw(run, context, glyphs)
                }
            }
        }
        context.restoreGState()
    }

    /// Splits the code into paragraphs and lines. A paragraph separator at the
    /// very end leaves an empty last line, as it does in TextKit 2.
    private static func lines(of code: NSAttributedString, units: [unichar]) -> ([Paragraph], [Metrics]) {
        let string = code.string as NSString
        var paragraphs: [Paragraph] = []
        var lines: [Metrics] = []
        func addLine(location: Int, length: Int, terminatorEnd: Int) {
            let vertical = verticalMetrics(of: code, in: NSRange(location: location, length: terminatorEnd - location))
            lines.append(Metrics(
                paragraph: paragraphs.count,
                location: location,
                length: length,
                height: vertical.height,
                baseline: vertical.baseline
            ))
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
            var isLeftToRight = true
            var highest: unichar = 0
            for unit in units[location..<contentsEnd] {
                highest = max(highest, unit)
                isLeftToRight = isLeftToRight && !mayRunRightToLeft(unit)
            }
            paragraphs.append(Paragraph(
                range: NSRange(location: location, length: contentsEnd - location),
                lineCount: lines.count - firstLine,
                isLeftToRight: isLeftToRight,
                isLatin: highest < 0x0300
            ))
            location = end
            if location == string.length, end > contentsEnd {
                addLine(location: location, length: 0, terminatorEnd: location)
                paragraphs.append(Paragraph(range: NSRange(location: location, length: 0), lineCount: 1, isLeftToRight: true, isLatin: true))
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

    private func ink(at index: Int) -> CGRect {
        if let ink = inks[index] {
            return ink
        }
        let line = metrics[index]
        var ink = CGRect.null
        if line.width > Self.widestLineWithMeasuredInk || pieces[index] != nil {
            ink = CGRect(x: 0, y: tops[index], width: line.width, height: line.height).insetBy(dx: -overhang, dy: -overhang)
        } else if let shaped = wholeLine(at: index) {
            let image = CTLineGetImageBounds(shaped, nil)
            if !image.isEmpty {
                ink = CGRect(x: image.minX, y: tops[index] + line.baseline - image.maxY, width: image.width, height: image.height)
            }
            let offset = paragraphTypesetters[line.paragraph] == nil ? line.location : paragraphs[line.paragraph].range.location
            if Self.substitutesFont(in: shaped, of: code, from: offset) {
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                CTLineGetTypographicBounds(shaped, &ascent, &descent, nil)
                ink = ink.union(CGRect(x: 0, y: tops[index] + line.baseline - ascent, width: line.width, height: ascent + descent))
            }
        }
        inks[index] = ink
        return ink
    }

    /// The shaped parts of a line that may paint between `minX` and `maxX`, each with its offset from the line's start.
    private func shapedLines(at index: Int, from minX: CGFloat, to maxX: CGFloat) -> [(CTLine, CGFloat)] {
        guard let linePieces = pieces[index] else {
            return wholeLine(at: index).map { [($0, 0)] } ?? []
        }
        var shaped: [(CTLine, CGFloat)] = []
        for (number, piece) in linePieces.enumerated() {
            let end = number + 1 < linePieces.count ? linePieces[number + 1].originX : metrics[index].width + overhang
            guard piece.originX < maxX, end > minX else { continue }
            let key = CodeBlockLineCache.Key(owner: owner, line: index, piece: number)
            if let cached = CodeBlockLineCache.shared.line(for: key) {
                shaped.append((cached, piece.originX))
                continue
            }
            let created = CTLineCreateWithAttributedString(Self.shapingText(of: code, in: NSRange(location: piece.location, length: piece.length)))
            CodeBlockLineCache.shared.insert(created, for: key)
            shaped.append((created, piece.originX))
        }
        return shaped
    }

    /// The line shaped whole, from its paragraph's typesetter when its order
    /// depends on the lines around it, and on its own otherwise.
    private func wholeLine(at index: Int) -> CTLine? {
        let key = CodeBlockLineCache.Key(owner: owner, line: index, piece: 0)
        if let line = CodeBlockLineCache.shared.line(for: key) {
            return line
        }
        let line = metrics[index]
        guard line.length > 0 else { return nil }
        let created: CTLine
        if let typesetter = paragraphTypesetters[line.paragraph] {
            let paragraph = paragraphs[line.paragraph].range
            created = CTTypesetterCreateLine(typesetter, CFRange(location: line.location - paragraph.location, length: line.length))
        } else {
            created = CTLineCreateWithAttributedString(Self.shapingText(of: code, in: NSRange(location: line.location, length: line.length)))
        }
        CodeBlockLineCache.shared.insert(created, for: key)
        return created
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

    /// Whether a font other than the one the text asks for draws some of the
    /// line, because that font lacks the glyphs. On iOS 26.1 Core Text put the
    /// image of such a glyph 4 pt right of where it drew it (2026-12-08), so
    /// the line's whole typographic box counts as painted. The line's string
    /// indices count from `offset` in the code.
    private static func substitutesFont(in line: CTLine, of code: NSAttributedString, from offset: Int) -> Bool {
        (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).contains { run in
            let drawn = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? UIFont
            let asked = code.attribute(.font, at: offset + CTRunGetStringRange(run).location, effectiveRange: nil) as? UIFont
            return drawn?.fontName != asked?.fontName
        }
    }

    /// The code as Core Text sets it. The color comes from the context, so a
    /// dynamic color follows the view's appearance.
    private static func shapingText(of code: NSAttributedString, in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: code.attributedSubstring(from: range))
        text.addAttribute(colorFromContext, value: true, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// The ink of a line's last visible character and of the whitespace after
    /// it, so the line keeps the part of its last glyph that paints past the
    /// glyph's advance. The line's string indices count from `offset`.
    private static func trailingInk(
        of line: CTLine,
        in string: NSString,
        units: [unichar],
        offset: Int,
        location: Int,
        length: Int
    ) -> CGRect {
        var start = location + length
        while start > location, let scalar = Unicode.Scalar(units[start - 1]), CharacterSet.whitespaces.contains(scalar) {
            start -= 1
        }
        if start > location {
            start = string.rangeOfComposedCharacterSequence(at: start - 1).location
        }
        var ink = CGRect.null
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let range = CTRunGetStringRange(run)
            let count = CTRunGetGlyphCount(run)
            guard count > 0, offset + range.location + range.length > start else { continue }
            var glyphs = CFRange(location: 0, length: count)
            let status = CTRunGetStatus(run)
            if offset + range.location < start, !status.contains(.nonMonotonic) {
                var indices = [CFIndex](repeating: 0, count: count)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
                let isTrailing = { (glyph: Int) in offset + indices[glyph] >= start }
                if status.contains(.rightToLeft) {
                    let end = (0..<count).first { !isTrailing($0) } ?? count
                    glyphs = CFRange(location: 0, length: end)
                } else {
                    let first = (0..<count).last { !isTrailing($0) }.map { $0 + 1 } ?? 0
                    glyphs = CFRange(location: first, length: count - first)
                }
            }
            let bounds = glyphs.length > 0 ? CTRunGetImageBounds(run, nil, glyphs) : .null
            if !bounds.isEmpty {
                ink = ink.union(bounds)
            }
        }
        return ink
    }

    /// How far a line's glyphs can reach above and below its baseline, for
    /// the runs whose glyphs Core Text moves up or down. Stacked marks are
    /// placed that way and can reach far past the font's ascent. Such a run
    /// can reach as far as its font's bounding box from its highest and
    /// lowest glyph. The line's own ascent and descent bound every other run.
    private static func verticalExtent(
        of line: CTLine,
        fontBounds: inout [ObjectIdentifier: (font: UIFont, box: CGRect)]
    ) -> (above: CGFloat, below: CGFloat) {
        var above: CGFloat = 0
        var below: CGFloat = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var lowest: CGFloat = 0
            var highest: CGFloat = 0
            if let positions = CTRunGetPositionsPtr(run) {
                for glyph in 0..<count {
                    lowest = min(lowest, positions[glyph].y)
                    highest = max(highest, positions[glyph].y)
                }
            } else {
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                for position in positions {
                    lowest = min(lowest, position.y)
                    highest = max(highest, position.y)
                }
            }
            guard lowest != 0 || highest != 0,
                  let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? UIFont
            else { continue }
            let box = fontBounds[ObjectIdentifier(font)]?.box ?? CTFontGetBoundingBox(font as CTFont)
            fontBounds[ObjectIdentifier(font)] = (font, box)
            above = max(above, highest + box.maxY)
            below = max(below, -(lowest + box.minY))
        }
        return (above, below)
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
