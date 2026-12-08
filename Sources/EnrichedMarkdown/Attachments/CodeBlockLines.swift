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
        let width: CGFloat
    }

    /// A part of a long line that is shaped and drawn on its own, at `originX` from the line's start.
    private struct Piece {
        let location: Int
        let length: Int
        let originX: CGFloat
    }

    /// Line breaks inside a paragraph. TextKit 2 ends a line at each of them
    /// but keeps one bidirectional context across them.
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")
    /// Finding the ink of a line this wide means rasterizing every glyph of it,
    /// so such a line counts its whole typographic box as painted.
    private static let widestLineWithMeasuredInk: CGFloat = 8192
    /// A left-to-right line longer than this is drawn in pieces of about this
    /// many characters, so a tile shapes only the pieces it shows.
    private static let pieceLength = 256
    private static let colorFromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    private let owner: Int
    private let code: NSAttributedString
    private let paragraphs: [NSRange]
    private let metrics: [Metrics]
    /// The top of each line, then the bottom of the last one.
    private let tops: [CGFloat]
    private let pieces: [Int: [Piece]]
    /// How far a glyph can paint outside its own line.
    private let overhang: CGFloat
    private var inks: [CGRect?]
    private var paragraphTypesetter: (paragraph: Int, typesetter: CTTypesetter)?

    /// Pass the code after highlighting. A color change can split a ligature
    /// and change the width. The color itself changes no width, so the code
    /// is measured as written, without the copy that drawing makes.
    init(attributedCode code: NSAttributedString) {
        owner = CodeBlockLineCache.shared.makeOwner()
        self.code = code
        let string = code.string as NSString
        var paragraphs: [NSRange] = []
        var metrics: [Metrics] = []
        var tops: [CGFloat] = [0]
        var location = 0
        while location < string.length {
            var end = 0
            var contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            var lineStart = location
            while true {
                let lineBreak = string.rangeOfCharacter(
                    from: Self.lineBreaks,
                    options: .literal,
                    range: NSRange(location: lineStart, length: contentsEnd - lineStart)
                )
                let lineEnd = lineBreak.location == NSNotFound ? contentsEnd : lineBreak.location
                let terminatorEnd = lineBreak.location == NSNotFound ? end : NSMaxRange(lineBreak)
                let vertical = Self.verticalMetrics(of: code, in: NSRange(location: lineStart, length: terminatorEnd - lineStart))
                metrics.append(Metrics(
                    paragraph: paragraphs.count,
                    location: lineStart,
                    length: lineEnd - lineStart,
                    height: vertical.height,
                    baseline: vertical.baseline,
                    width: 0
                ))
                tops.append(tops[tops.count - 1] + vertical.height)
                if lineBreak.location == NSNotFound {
                    break
                }
                lineStart = terminatorEnd
            }
            paragraphs.append(NSRange(location: location, length: contentsEnd - location))
            location = end
        }

        var width: CGFloat = 0
        var overhang: CGFloat = 0
        var pieces: [Int: [Piece]] = [:]
        let typesetter = CTTypesetterCreateWithAttributedString(code)
        for index in metrics.indices {
            let line = metrics[index]
            overhang = max(overhang, line.height)
            guard line.length > 0 else { continue }
            let shaped = CTTypesetterCreateLine(typesetter, CFRange(location: line.location, length: line.length))
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let typographic = CGFloat(CTLineGetTypographicBounds(shaped, &ascent, &descent, &leading))
            var lineWidth = typographic
            let trailingWhitespace = CGFloat(CTLineGetTrailingWhitespaceWidth(shaped))
            if trailingWhitespace > 0 {
                let image = CTLineGetImageBounds(shaped, nil)
                lineWidth = max(typographic - trailingWhitespace, image.isEmpty ? 0 : min(image.maxX, typographic))
            }
            metrics[index] = Metrics(
                paragraph: line.paragraph,
                location: line.location,
                length: line.length,
                height: line.height,
                baseline: line.baseline,
                width: lineWidth
            )
            width = max(width, lineWidth)
            overhang = max(overhang, ascent + descent + leading)
            if line.length > Self.pieceLength {
                pieces[index] = Self.pieces(of: shaped, in: string, location: line.location, length: line.length)
            }
        }
        self.paragraphs = paragraphs
        self.metrics = metrics
        self.tops = tops
        self.pieces = pieces
        self.overhang = overhang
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
            if Self.substitutesFont(in: shaped, of: code, from: paragraphs[line.paragraph].location) {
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

    private func wholeLine(at index: Int) -> CTLine? {
        let key = CodeBlockLineCache.Key(owner: owner, line: index, piece: 0)
        if let line = CodeBlockLineCache.shared.line(for: key) {
            return line
        }
        let line = metrics[index]
        guard line.length > 0 else { return nil }
        let paragraph = paragraphs[line.paragraph]
        let typesetter: CTTypesetter
        if let current = paragraphTypesetter, current.paragraph == line.paragraph {
            typesetter = current.typesetter
        } else {
            typesetter = Self.typesetter(for: code, paragraph: paragraph)
            let sharesParagraph = (index > 0 && metrics[index - 1].paragraph == line.paragraph)
                || (index + 1 < metrics.count && metrics[index + 1].paragraph == line.paragraph)
            paragraphTypesetter = sharesParagraph ? (line.paragraph, typesetter) : nil
        }
        let created = CTTypesetterCreateLine(typesetter, CFRange(location: line.location - paragraph.location, length: line.length))
        CodeBlockLineCache.shared.insert(created, for: key)
        return created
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

    /// One typesetter per paragraph keeps the bidirectional context of its lines.
    private static func typesetter(for code: NSAttributedString, paragraph: NSRange) -> CTTypesetter {
        CTTypesetterCreateWithAttributedString(shapingText(of: code, in: paragraph))
    }

    /// The code as Core Text sets it. The color comes from the context, so a
    /// dynamic color follows the view's appearance.
    private static func shapingText(of code: NSAttributedString, in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: code.attributedSubstring(from: range))
        text.addAttribute(colorFromContext, value: true, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// Splits a long line where a run starts or after whitespace, about every
    /// `pieceLength` characters, or returns nil if the line has right-to-left
    /// text, whose order depends on the whole line. Core Text shapes each run
    /// on its own, so a piece that starts at a run sets the same glyphs as
    /// the whole line. After whitespace a ligature or kerning pair can only
    /// be missed in a font that joins across a space.
    private static func pieces(of line: CTLine, in string: NSString, location: Int, length: Int) -> [Piece]? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        guard !runs.contains(where: { CTRunGetStatus($0).contains(.rightToLeft) || CTRunGetStatus($0).contains(.nonMonotonic) }) else {
            return nil
        }
        var pieces: [Piece] = []
        var start = location
        var startX: CGFloat = 0
        var target = location + pieceLength
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for glyph in 0..<count where indices[glyph] >= target {
                let index = indices[glyph]
                guard glyph == 0 || indices[glyph] > indices[glyph - 1] else { continue }
                let startsRun = glyph == 0
                let previous = index > 0 ? Unicode.Scalar(string.character(at: index - 1)) : nil
                let followsWhitespace = previous.map(CharacterSet.whitespaces.contains) ?? false
                guard startsRun || followsWhitespace || index >= target + pieceLength / 4 else { continue }
                pieces.append(Piece(location: start, length: index - start, originX: startX))
                start = index
                startX = positions[glyph].x
                target = index + pieceLength
            }
        }
        pieces.append(Piece(location: start, length: location + length - start, originX: startX))
        return pieces.count > 1 ? pieces : nil
    }

    /// TextKit 2 sizes a line from the fonts the text asks for, not the fonts
    /// that substitute for missing glyphs. It clamps the height to the
    /// paragraph's line height limits and keeps the descent at the bottom
    /// (measured on iOS 26.5 and 27.2, 2026-12-08).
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
        var height = ascent + descent + leading
        if characters.length > 0, let style = code.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle {
            if style.minimumLineHeight > 0 {
                height = max(height, style.minimumLineHeight)
            }
            if style.maximumLineHeight > 0 {
                height = min(height, style.maximumLineHeight)
            }
        }
        return (height, height - descent - leading)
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

/// Shaped lines of every code block, up to an estimated number of bytes. When
/// it is full it drops the lines used longest ago. A block's lines leave with
/// the block.
final class CodeBlockLineCache {
    static let shared = CodeBlockLineCache(budget: 8 << 20)

    struct Key: Hashable {
        let owner: Int
        let line: Int
        let piece: Int
    }

    private struct Entry {
        let line: CTLine
        let cost: Int
        var lastUse: UInt64
    }

    let budget: Int
    private var entries: [Key: Entry] = [:]
    private var total = 0
    private var clock: UInt64 = 0
    private var owners = 0
    private let lock = NSLock()

    init(budget: Int) {
        self.budget = budget
    }

    /// The estimated bytes the cache holds.
    var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    /// An estimate of the heap a shaped line keeps, from its glyph and run
    /// counts. It came out 15 to 75 percent above the heap that lines of
    /// plain, highlighted, and CJK and emoji code kept on iOS 26.5 and 27.2
    /// (measured 2026-12-08).
    static func cost(of line: CTLine) -> Int {
        let runs = CFArrayGetCount(CTLineGetGlyphRuns(line))
        return 1024 + CTLineGetGlyphCount(line) * 48 + runs * 640
    }

    func makeOwner() -> Int {
        lock.lock()
        defer { lock.unlock() }
        owners += 1
        return owners
    }

    func line(for key: Key) -> CTLine? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock += 1
        entry.lastUse = clock
        entries[key] = entry
        return entry.line
    }

    func insert(_ line: CTLine, for key: Key) {
        let cost = Self.cost(of: line)
        lock.lock()
        defer { lock.unlock() }
        clock += 1
        if let replaced = entries.updateValue(Entry(line: line, cost: cost, lastUse: clock), forKey: key) {
            total -= replaced.cost
        }
        total += cost
        guard total > budget else { return }
        for (oldKey, entry) in entries.sorted(by: { $0.value.lastUse < $1.value.lastUse }) {
            guard total > budget * 3 / 4 else { break }
            guard oldKey != key else { continue }
            entries[oldKey] = nil
            total -= entry.cost
        }
    }

    func removeAll(owner: Int) {
        lock.lock()
        defer { lock.unlock() }
        for (key, entry) in entries where key.owner == owner {
            entries[key] = nil
            total -= entry.cost
        }
    }
}
