import CoreText
import UIKit

/// How a line shaped by Core Text sizes and paints, measured once when its block renders.
struct CodeBlockLineMeasure {
    /// How far the line scrolls. It is the typographic width without trailing whitespace, or
    /// farther when the last glyphs paint past that, up to the typographic width.
    let width: CGFloat
    /// The ascent, descent and leading of the fonts that set the line, added up.
    let fontHeight: CGFloat
    /// What the glyphs can paint, with x from the line's start and y down from the baseline, or
    /// null when no glyph paints.
    let ink: CGRect

    /// Measures the ink of a glyph exactly only where it can reach past the start or the end of
    /// the line, which the bounding box of its font tells. Above and below the baseline, the
    /// ink reaches as far as each run's font box from its highest and lowest glyph.
    init(_ line: CTLine, boxes: CodeBlockGlyphBoxes) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let typographic = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let trailing = CGFloat(CTLineGetTrailingWhitespaceWidth(line))
        let visibleEnd = typographic - trailing
        var above = ascent
        var below = descent
        var minX: CGFloat = 0
        var maxX = visibleEnd
        var isPainted = visibleEnd > 0
        var lastFont: CTFont?
        var box = CGRect.zero
        let runs = CTLineGetGlyphRuns(line)
        for runIndex in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let font = Self.font(of: run) else { continue }
            if font !== lastFont {
                box = boxes.box(of: font)
                lastFont = font
            }
            let glyphs = CTRunGetGlyphsPtr(run)
            Self.withPositions(of: run, count: count) { positions in
                var lowest: CGFloat = 0
                var highest: CGFloat = 0
                for index in 0..<count {
                    let position = positions[index]
                    lowest = min(lowest, position.y)
                    highest = max(highest, position.y)
                    guard position.x + box.minX < 0 || position.x + box.maxX > visibleEnd else { continue }
                    var glyph: CGGlyph = 0
                    if let glyphs {
                        glyph = glyphs[index]
                    } else {
                        CTRunGetGlyphs(run, CFRange(location: index, length: 1), &glyph)
                    }
                    let rect = boxes.box(of: glyph, in: font)
                    guard !rect.isEmpty else { continue }
                    minX = min(minX, position.x + rect.minX)
                    maxX = max(maxX, position.x + rect.maxX)
                    isPainted = true
                }
                above = max(above, highest + box.maxY)
                below = max(below, -(lowest + box.minY))
            }
        }
        width = trailing > 0 ? max(visibleEnd, min(maxX, typographic)) : typographic
        fontHeight = ascent + descent + leading
        ink = isPainted ? CGRect(x: minX, y: -above, width: maxX - minX, height: above + below) : .null
    }

    /// The font that sets the run. A line has a run for each change of attributes, so this reads
    /// the attributes through Core Foundation without bridging them.
    static func font(of run: CTRun) -> CTFont? {
        let key = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), key) else { return nil }
        let font = Unmanaged<CFTypeRef>.fromOpaque(value).takeUnretainedValue()
        return CFGetTypeID(font) == CTFontGetTypeID() ? unsafeBitCast(font, to: CTFont.self) : nil
    }

    @inline(__always)
    static func withPositions<Result>(of run: CTRun, count: Int, _ body: (UnsafePointer<CGPoint>) -> Result) -> Result {
        if let positions = CTRunGetPositionsPtr(run) {
            return body(positions)
        }
        return withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: count) { positions in
            CTRunGetPositions(run, CFRange(location: 0, length: 0), positions.baseAddress!)
            return body(positions.baseAddress!)
        }
    }
}

/// The bounding boxes of the fonts and glyphs that one render meets. Lines of code start and
/// end with the same few glyphs, so Core Text measures each of them only once.
final class CodeBlockGlyphBoxes {
    private struct Font {
        let font: CTFont
        let box: CGRect
        var glyphs: [CGGlyph: CGRect] = [:]
    }

    private var fonts: [ObjectIdentifier: Font] = [:]

    func box(of font: CTFont) -> CGRect {
        let key = ObjectIdentifier(font)
        if let known = fonts[key] {
            return known.box
        }
        let box = CTFontGetBoundingBox(font)
        fonts[key] = Font(font: font, box: box)
        return box
    }

    func box(of glyph: CGGlyph, in font: CTFont) -> CGRect {
        let key = ObjectIdentifier(font)
        if let known = fonts[key]?.glyphs[glyph] {
            return known
        }
        var glyph = glyph
        var rect = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, &rect, 1)
        _ = box(of: font)
        fonts[key]?.glyphs[glyph] = rect
        return rect
    }
}

/// Lines of code shaped together as one paragraph, kept as plain values so they draw without
/// shaping them again.
///
/// Nothing in it changes after it is made, so text shaped on one thread can draw on another.
/// Each run of glyphs is kept in parts of at most ``partLength`` glyphs. A part has its own
/// origin, and each glyph keeps its x as a `Float` offset from that origin, which is exact to
/// about a thousandth of a point. A tile draws only the parts that reach into it.
///
/// Code that streams in renders its block again after every few characters. If a long line or
/// a paragraph with right-to-left text is already complete, the new block takes the glyphs
/// that the block before it shaped. The glyphs go when the last block that keeps them goes.
final class CodeBlockShapedText {
    static let partLength = 256

    private struct Part {
        /// The x of the part's leftmost glyph from the line's start.
        let originX: CGFloat
        /// How far right of `originX` the part's glyphs reach with their advances.
        let width: Float
        /// The part's first glyph. The part ends where the next one starts.
        let start: UInt32
        let font: UInt32
        /// The color's index in `colors`, or `UInt32.max` for text without a color.
        let color: UInt32
    }

    /// Each line's measure, or nil for an empty line.
    let measures: [CodeBlockLineMeasure?]
    private let glyphs: [CGGlyph]
    private let offsets: [Float]
    /// Each glyph's height above the baseline, or empty when every glyph sits on it.
    private let rises: [Float]
    private let parts: [Part]
    /// Each line's first part, then the end of the last line's parts.
    private let lineParts: [UInt32]
    private let fonts: [CTFont]
    private let colors: [UIColor]

    /// Shapes the lines of `code` in `range`, or takes the glyphs of a block that is still alive
    /// and shaped the same text.
    ///
    /// - Parameter lines: The lines of the text in `range`, counted from the start of `range`.
    ///   They follow from its line breaks.
    static func lines(
        of code: NSAttributedString,
        in range: NSRange,
        lines: [NSRange],
        boxes: CodeBlockGlyphBoxes
    ) -> CodeBlockShapedRange {
        autoreleasepool {
            let source = code.attributedSubstring(from: range)
            let hash = (source.string as NSString).hash
            let match = registry.ranges(hash: hash).first { candidate in
                candidate.range.length == range.length
                    && autoreleasepool { candidate.code.attributedSubstring(from: candidate.range).isEqual(to: source) }
            }
            let text = match?.text ?? CodeBlockShapedText(source: source, lines: lines, boxes: boxes)
            let shaped = CodeBlockShapedRange(text: text, code: code, range: range)
            registry.add(shaped, hash: hash)
            return shaped
        }
    }

    private init(source: NSAttributedString, lines ranges: [NSRange], boxes: CodeBlockGlyphBoxes) {
        let typesetter = Self.typesetter(for: source)
        let lines = ranges.map { range in
            range.length > 0 ? CTTypesetterCreateLine(typesetter, CFRange(location: range.location, length: range.length)) : nil
        }
        var builder = Builder(reservingFor: lines.compactMap { $0 })
        var measures: [CodeBlockLineMeasure?] = []
        var lineParts: [UInt32] = []
        measures.reserveCapacity(lines.count)
        lineParts.reserveCapacity(lines.count + 1)
        for line in lines {
            lineParts.append(UInt32(builder.parts.count))
            guard let line else {
                measures.append(nil)
                continue
            }
            measures.append(CodeBlockLineMeasure(line, boxes: boxes))
            builder.add(line)
        }
        lineParts.append(UInt32(builder.parts.count))
        self.measures = measures
        self.lineParts = lineParts
        glyphs = builder.glyphs
        offsets = builder.offsets
        rises = builder.rises
        parts = builder.parts
        fonts = builder.fonts
        colors = builder.colors
    }

    /// A typesetter that shapes all of `text` as TextKit 2 does. By default Core Text limits how
    /// much work it does on a long string, and then stacks marks lower than TextKit 2.
    static func typesetter(for text: NSAttributedString) -> CTTypesetter {
        CTTypesetterCreateWithAttributedStringAndOptions(text, [kCTTypesetterOptionAllowUnboundedLayout: kCFBooleanTrue] as CFDictionary)
            ?? CTTypesetterCreateWithAttributedString(text)
    }

    /// Draws the parts of line `line` that reach between `minX` and `maxX`, in a context whose
    /// text matrix flips y, with the baseline at `baseline`.
    func draw(line: Int, in context: CGContext, baseline: CGFloat, from minX: CGFloat, to maxX: CGFloat, fill: (UIColor?) -> CGColor) {
        context.textPosition = CGPoint(x: 0, y: baseline)
        var positions = [CGPoint](repeating: .zero, count: Self.partLength)
        glyphs.withUnsafeBufferPointer { glyphs in
            for number in Int(lineParts[line])..<Int(lineParts[line + 1]) {
                let part = parts[number]
                guard part.originX <= maxX, part.originX + CGFloat(part.width) >= minX else { continue }
                let start = Int(part.start)
                let end = number + 1 < parts.count ? Int(parts[number + 1].start) : glyphs.count
                for index in start..<end {
                    positions[index - start] = CGPoint(
                        x: part.originX + CGFloat(offsets[index]),
                        y: rises.isEmpty ? 0 : CGFloat(rises[index])
                    )
                }
                context.setFillColor(fill(part.color == .max ? nil : colors[Int(part.color)]))
                CTFontDrawGlyphs(fonts[Int(part.font)], glyphs.baseAddress! + start, positions, end - start, context)
            }
        }
    }

    /// Collects the glyphs of each line, run by run, in parts of at most ``partLength``. It
    /// reserves exactly the room the lines need, because the arrays live as long as the block.
    private struct Builder {
        var glyphs: [CGGlyph] = []
        var offsets: [Float] = []
        var rises: [Float] = []
        var parts: [Part] = []
        var fonts: [CTFont] = []
        var colors: [UIColor] = []
        private var fontIndices: [ObjectIdentifier: UInt32] = [:]
        private var colorIndices: [UIColor: UInt32] = [:]
        /// The color of the run before, because highlighted code repeats a few colors many times.
        private var lastColor: (color: UIColor, index: UInt32)?
        private var glyphCapacity = 0

        init(reservingFor lines: [CTLine]) {
            var partCount = 0
            for line in lines {
                glyphCapacity += CTLineGetGlyphCount(line)
                let runs = CTLineGetGlyphRuns(line)
                for index in 0..<CFArrayGetCount(runs) {
                    let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, index), to: CTRun.self)
                    partCount += (CTRunGetGlyphCount(run) + CodeBlockShapedText.partLength - 1) / CodeBlockShapedText.partLength
                }
            }
            glyphs.reserveCapacity(glyphCapacity)
            offsets.reserveCapacity(glyphCapacity)
            parts.reserveCapacity(partCount)
        }

        mutating func add(_ line: CTLine) {
            let runs = CTLineGetGlyphRuns(line)
            for runIndex in 0..<CFArrayGetCount(runs) {
                let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)
                let count = CTRunGetGlyphCount(run)
                guard count > 0, let font = CodeBlockLineMeasure.font(of: run) else { continue }
                let fontIndex = index(of: font)
                let colorIndex = Self.color(of: run).map { index(of: $0) } ?? .max
                withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: count) { runGlyphs in
                    withUnsafeTemporaryAllocation(of: CGSize.self, capacity: count) { advances in
                        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), runGlyphs.baseAddress!)
                        CTRunGetAdvances(run, CFRange(location: 0, length: 0), advances.baseAddress!)
                        CodeBlockLineMeasure.withPositions(of: run, count: count) { positions in
                            add(glyphs: runGlyphs, advances: advances, positions: positions, font: fontIndex, color: colorIndex)
                        }
                    }
                }
            }
        }

        private mutating func add(
            glyphs runGlyphs: UnsafeMutableBufferPointer<CGGlyph>,
            advances: UnsafeMutableBufferPointer<CGSize>,
            positions: UnsafePointer<CGPoint>,
            font: UInt32,
            color: UInt32
        ) {
            let count = runGlyphs.count
            var first = 0
            while first < count {
                let end = min(first + CodeBlockShapedText.partLength, count)
                var origin = CGFloat.infinity
                var reach = -CGFloat.infinity
                for index in first..<end {
                    origin = min(origin, positions[index].x)
                    reach = max(reach, positions[index].x + advances[index].width)
                }
                parts.append(Part(originX: origin, width: Float(reach - origin), start: UInt32(glyphs.count), font: font, color: color))
                for index in first..<end {
                    glyphs.append(runGlyphs[index])
                    offsets.append(Float(positions[index].x - origin))
                    let rise = Float(positions[index].y)
                    if rise != 0, rises.isEmpty {
                        rises.reserveCapacity(glyphCapacity)
                        rises.append(contentsOf: repeatElement(0, count: glyphs.count - 1))
                    }
                    if !rises.isEmpty {
                        rises.append(rise)
                    }
                }
                first = end
            }
        }

        /// The run's foreground color, read through Core Foundation like its font.
        private static func color(of run: CTRun) -> UIColor? {
            let key = Unmanaged.passUnretained(NSAttributedString.Key.foregroundColor.rawValue as CFString).toOpaque()
            guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), key) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? UIColor
        }

        private mutating func index(of font: CTFont) -> UInt32 {
            if let known = fontIndices[ObjectIdentifier(font)] {
                return known
            }
            let index = UInt32(fonts.count)
            fontIndices[ObjectIdentifier(font)] = index
            fonts.append(font)
            return index
        }

        private mutating func index(of color: UIColor) -> UInt32 {
            if let last = lastColor, last.color === color {
                return last.index
            }
            let index = colorIndices[color] ?? {
                let index = UInt32(colors.count)
                colorIndices[color] = index
                colors.append(color)
                return index
            }()
            lastColor = (color, index)
            return index
        }
    }

    private static let registry = CodeBlockShapedTextRegistry()
}

/// The glyphs that a block keeps for a range of its code.
///
/// The block keeps this object, and through it the registry finds the glyphs while the block is
/// alive. The code is the block's own, so the glyphs keep no other block's text alive.
final class CodeBlockShapedRange {
    let text: CodeBlockShapedText
    fileprivate let code: NSAttributedString
    fileprivate let range: NSRange

    fileprivate init(text: CodeBlockShapedText, code: NSAttributedString, range: NSRange) {
        self.text = text
        self.code = code
        self.range = range
    }
}

/// The ranges of code that live blocks shaped, by the hash of their string. A lock guards it,
/// because blocks render on several queues at once.
private final class CodeBlockShapedTextRegistry {
    private struct Reference {
        weak var range: CodeBlockShapedRange?
    }

    private var buckets: [Int: [Reference]] = [:]
    private var additions = 0
    private let lock = NSLock()

    func ranges(hash: Int) -> [CodeBlockShapedRange] {
        lock.lock()
        defer { lock.unlock() }
        return buckets[hash]?.compactMap(\.range) ?? []
    }

    func add(_ range: CodeBlockShapedRange, hash: Int) {
        lock.lock()
        defer { lock.unlock() }
        buckets[hash, default: []].removeAll { $0.range == nil }
        buckets[hash, default: []].append(Reference(range: range))
        additions += 1
        if additions % 256 == 0 {
            buckets = buckets.compactMapValues { references in
                let alive = references.filter { $0.range != nil }
                return alive.isEmpty ? nil : alive
            }
        }
    }
}
