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
/// A block that renders again with the same paragraph takes these glyphs from the block that
/// the previous render made. The glyphs go when the last block that keeps them goes.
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

        var maxX: CGFloat { originX + CGFloat(width) }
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
    /// Whether each line's parts start and end farther right one after another, so a tile
    /// finds the first part it draws by bisection and stops at the first part past its end.
    private let isOrdered: [Bool]
    private let fonts: [CTFont]
    private let colors: [UIColor]

    /// Shapes `source` and keeps the glyphs of its lines. Each line is copied and released
    /// before the next one is shaped, so a long paragraph never holds all its lines at once.
    ///
    /// - Parameter lines: The lines of `source`, which follow from its line breaks.
    init(shaping source: NSAttributedString, lines ranges: [NSRange], boxes: CodeBlockGlyphBoxes) {
        let typesetter = Self.typesetter(for: source)
        var builder = Builder(expectedGlyphs: source.length)
        var measures: [CodeBlockLineMeasure?] = []
        var lineParts: [UInt32] = []
        var isOrdered: [Bool] = []
        measures.reserveCapacity(ranges.count)
        lineParts.reserveCapacity(ranges.count + 1)
        isOrdered.reserveCapacity(ranges.count)
        for range in ranges {
            let first = builder.parts.count
            lineParts.append(UInt32(first))
            guard range.length > 0 else {
                measures.append(nil)
                isOrdered.append(true)
                continue
            }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: range.location, length: range.length))
            measures.append(CodeBlockLineMeasure(line, boxes: boxes))
            builder.add(line)
            isOrdered.append(Self.isOrdered(builder.parts[first...]))
        }
        lineParts.append(UInt32(builder.parts.count))
        self.measures = measures
        self.lineParts = lineParts
        self.isOrdered = isOrdered
        glyphs = builder.glyphs.compacted()
        offsets = builder.offsets.compacted()
        rises = builder.rises.compacted()
        parts = builder.parts.compacted()
        fonts = builder.fonts
        colors = builder.colors
    }

    /// A typesetter that shapes all of `text` as TextKit 2 does. By default Core Text limits how
    /// much work it does on a long string, and then stacks marks lower than TextKit 2.
    static func typesetter(for text: NSAttributedString) -> CTTypesetter {
        CTTypesetterCreateWithAttributedStringAndOptions(text, [kCTTypesetterOptionAllowUnboundedLayout: kCFBooleanTrue] as CFDictionary)
            ?? CTTypesetterCreateWithAttributedString(text)
    }

    private static func isOrdered(_ parts: ArraySlice<Part>) -> Bool {
        zip(parts, parts.dropFirst()).allSatisfy { $1.originX >= $0.originX && $1.maxX >= $0.maxX }
    }

    /// Draws the parts of line `line` that reach between `minX` and `maxX`, in a context whose
    /// text matrix flips y, with the baseline at `baseline`. Parts draw in the order they were
    /// shaped, so overlapping glyphs paint as they do in the whole line.
    func draw(line: Int, in context: CGContext, baseline: CGFloat, from minX: CGFloat, to maxX: CGFloat, fill: (UIColor?) -> CGColor) {
        context.textPosition = CGPoint(x: 0, y: baseline)
        let end = Int(lineParts[line + 1])
        var first = Int(lineParts[line])
        if isOrdered[line] {
            var high = end
            while first < high {
                let middle = (first + high) / 2
                if parts[middle].maxX < minX {
                    first = middle + 1
                } else {
                    high = middle
                }
            }
        }
        var positions = [CGPoint](repeating: .zero, count: Self.partLength)
        glyphs.withUnsafeBufferPointer { glyphs in
            for number in first..<end {
                let part = parts[number]
                if isOrdered[line], part.originX > maxX {
                    break
                }
                guard part.originX <= maxX, part.maxX >= minX else { continue }
                let start = Int(part.start)
                let partEnd = number + 1 < parts.count ? Int(parts[number + 1].start) : glyphs.count
                for index in start..<partEnd {
                    positions[index - start] = CGPoint(
                        x: part.originX + CGFloat(offsets[index]),
                        y: rises.isEmpty ? 0 : CGFloat(rises[index])
                    )
                }
                context.setFillColor(fill(part.color == .max ? nil : colors[Int(part.color)]))
                CTFontDrawGlyphs(fonts[Int(part.font)], glyphs.baseAddress! + start, positions, partEnd - start, context)
            }
        }
    }

    /// Collects the glyphs of each line, run by run, in parts of at most ``partLength``. The
    /// arrays live as long as the block, so the text compacts them once every line is in.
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
        private let expectedGlyphs: Int

        /// Code has about one glyph for each UTF-16 unit, so the arrays start with that room.
        init(expectedGlyphs: Int) {
            self.expectedGlyphs = expectedGlyphs
            glyphs.reserveCapacity(expectedGlyphs)
            offsets.reserveCapacity(expectedGlyphs)
            parts.reserveCapacity(expectedGlyphs / CodeBlockShapedText.partLength + 1)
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
                    guard rise != 0 || !rises.isEmpty else { continue }
                    if rises.isEmpty {
                        rises.reserveCapacity(max(expectedGlyphs, glyphs.count))
                        rises.append(contentsOf: repeatElement(0, count: glyphs.count - 1))
                    }
                    rises.append(rise)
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
}

private extension Array {
    /// The same elements in storage of their own size, once the array has more than an eighth
    /// of its room left over.
    func compacted() -> [Element] {
        guard capacity - count > count / 8 else { return self }
        return Array(unsafeUninitializedCapacity: count) { buffer, initialized in
            initialized = buffer.initialize(fromContentsOf: self)
        }
    }
}
