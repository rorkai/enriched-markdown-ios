import CoreText
import os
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

    init(width: CGFloat, fontHeight: CGFloat, ink: CGRect) {
        self.width = width
        self.fontHeight = fontHeight
        self.ink = ink
    }

    /// Measures the ink of a glyph exactly only where it can reach past the ink found so far or
    /// past the end of the line, which the bounding box of its font tells. The ink starts at the
    /// origin of the first glyph that paints, or farther left if its box reaches there, so
    /// indentation adds none. Above and below the baseline, the ink reaches as far as each run's
    /// font box from its highest and lowest glyph.
    ///
    /// Core Text reports the glyph boxes of some fonts, such as PingFang, at twice their size, so
    /// a box's left edge can sit right of the first painted pixel. The glyph's origin does not.
    /// If the line has right-to-left text or a font that `text` does not ask for, the ink starts
    /// at the line's start.
    ///
    /// - Parameter text: The text that Core Text shaped `line` from.
    init(_ line: CTLine, text: NSAttributedString, cache: CodeBlockShapingCache) {
        var ink = Ink(line, text: text, cache: cache)
        let runs = CTLineGetGlyphRuns(line)
        for runIndex in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let font = cache.style(of: run).font else { continue }
            Self.withPositions(of: run, count: count) { positions in
                ink.add(run, font: font, glyphs: CTRunGetGlyphsPtr(run), positions: positions, count: count)
            }
        }
        self = ink.measure
    }

    /// The ink of a line, gathered one run at a time.
    struct Ink {
        private let cache: CodeBlockShapingCache
        private let text: NSAttributedString
        private let typographic: CGFloat
        private let trailing: CGFloat
        private let visibleEnd: CGFloat
        private let fontHeight: CGFloat
        private var above: CGFloat
        private var below: CGFloat
        /// The left edge of the ink. It is infinity until the line meets a glyph that paints, or
        /// right-to-left text, or a substituted font.
        private var minX = CGFloat.infinity
        private var maxX: CGFloat
        private var isPainted: Bool
        private var lastFont: CTFont?
        private var box = CGRect.zero

        init(_ line: CTLine, text: NSAttributedString, cache: CodeBlockShapingCache) {
            self.cache = cache
            self.text = text
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            typographic = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            trailing = CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            visibleEnd = typographic - trailing
            fontHeight = ascent + descent + leading
            above = ascent
            below = descent
            maxX = visibleEnd
            isPainted = visibleEnd > 0
        }

        mutating func add(_ run: CTRun, font: CTFont, glyphs: UnsafePointer<CGGlyph>?, positions: UnsafePointer<CGPoint>, count: Int) {
            if font !== lastFont {
                box = cache.box(of: font)
                lastFont = font
                if minX > 0, !asks(for: font, in: run) {
                    minX = 0
                }
            }
            if minX > 0, CTRunGetStatus(run).contains(.rightToLeft) {
                minX = 0
            }
            var lowest: CGFloat = 0
            var highest: CGFloat = 0
            for index in 0..<count {
                let position = positions[index]
                lowest = min(lowest, position.y)
                highest = max(highest, position.y)
                guard position.x + box.minX < minX || position.x + box.maxX > visibleEnd else { continue }
                var glyph: CGGlyph = 0
                if let glyphs {
                    glyph = glyphs[index]
                } else {
                    CTRunGetGlyphs(run, CFRange(location: index, length: 1), &glyph)
                }
                let rect = cache.box(of: glyph, in: font)
                guard !rect.isEmpty else { continue }
                minX = min(minX, position.x + min(rect.minX, 0))
                maxX = max(maxX, position.x + rect.maxX)
                isPainted = true
            }
            above = max(above, highest + box.maxY)
            below = max(below, -(lowest + box.minY))
        }

        /// Whether `text` sets the run in `font`. Core Text passes the font object of the
        /// attributes on to the run unless it substitutes another font, so a substituted font is
        /// never the font that `text` asks for elsewhere, and one run of each font tells.
        private func asks(for font: CTFont, in run: CTRun) -> Bool {
            let location = CTRunGetStringRange(run).location
            return CFAttributedStringGetAttribute(text as CFAttributedString, location, kCTFontAttributeName, nil) === font
        }

        var measure: CodeBlockLineMeasure {
            CodeBlockLineMeasure(
                width: trailing > 0 ? max(visibleEnd, min(maxX, typographic)) : typographic,
                fontHeight: fontHeight,
                ink: isPainted ? CGRect(x: min(minX, visibleEnd), y: -above, width: maxX - min(minX, visibleEnd), height: above + below) : .null
            )
        }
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

/// What one render learns about the fonts, glyphs and runs of its code. Lines of code start and
/// end with the same few glyphs, and highlighted code repeats a few sets of attributes in many
/// runs, so each of them is looked up only once.
final class CodeBlockShapingCache {
    private struct Font {
        let font: CTFont
        let box: CGRect
        var glyphs: [CGGlyph: CGRect] = [:]
    }

    /// The font and color of runs with the same attributes. Runs of one attribute run of the text
    /// share its dictionary. The entry keeps the dictionary alive, so no other dictionary can take
    /// its address while the cache lives.
    private struct Style {
        let attributes: CFDictionary
        let font: CTFont?
        let color: UIColor?
    }

    private var fonts: [ObjectIdentifier: Font] = [:]
    private var styles: [ObjectIdentifier: Style] = [:]
    private var lastStyle: Style?

    /// The font and foreground color of `run`.
    func style(of run: CTRun) -> (font: CTFont?, color: UIColor?) {
        let attributes = CTRunGetAttributes(run)
        if let last = lastStyle, last.attributes === attributes {
            return (last.font, last.color)
        }
        let style = styles[ObjectIdentifier(attributes)] ?? {
            let style = Style(attributes: attributes, font: Self.font(in: attributes), color: Self.color(in: attributes))
            styles[ObjectIdentifier(attributes)] = style
            return style
        }()
        lastStyle = style
        return (style.font, style.color)
    }

    private static func font(in attributes: CFDictionary) -> CTFont? {
        let key = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        guard let value = CFDictionaryGetValue(attributes, key) else { return nil }
        let font = Unmanaged<CFTypeRef>.fromOpaque(value).takeUnretainedValue()
        return CFGetTypeID(font) == CTFontGetTypeID() ? unsafeBitCast(font, to: CTFont.self) : nil
    }

    private static func color(in attributes: CFDictionary) -> UIColor? {
        let key = Unmanaged.passUnretained(NSAttributedString.Key.foregroundColor.rawValue as CFString).toOpaque()
        guard let value = CFDictionaryGetValue(attributes, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? UIColor
    }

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
    /// The hash of the characters that the glyphs were shaped from, from ``hash(of:)``.
    let sourceHash: Int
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
    let colors: [UIColor]

    /// Shapes the lines `ranges` of `text` with `typesetter` and keeps their glyphs. Each line is
    /// copied and released before the next one is shaped, so a long paragraph never holds all its
    /// lines at once.
    ///
    /// - Parameters:
    ///   - typesetter: A typesetter over all of `text`.
    ///   - sourceHash: The hash of the characters the lines span, from ``hash(of:)``.
    init(shaping text: NSAttributedString, lines ranges: [NSRange], typesetter: CTTypesetter, sourceHash: Int, cache: CodeBlockShapingCache) {
        self.sourceHash = sourceHash
        var builder = Builder(expectedGlyphs: ranges.reduce(0) { $0 + $1.length })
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
            measures.append(builder.add(line, text: text, cache: cache))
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

    /// A hash of every UTF-16 unit of `units`. `NSString` hashes only the ends of a long string.
    static func hash(of units: ArraySlice<unichar>) -> Int {
        var hasher = Hasher()
        hasher.combine(units.count)
        units.withUnsafeBytes { hasher.combine(bytes: $0) }
        return hasher.finalize()
    }

    /// How many typesetters code blocks have made. A test reads it to see that a redraw shapes
    /// nothing again.
    static let typesetterCount = OSAllocatedUnfairLock(initialState: 0)

    /// How many UTF-16 units the typesetters of code blocks have covered in all. A test reads it
    /// to see that a block typesets each part of its code once.
    static let typesetLength = OSAllocatedUnfairLock(initialState: 0)

    /// A typesetter that shapes all of `text` as TextKit 2 does. By default Core Text limits how
    /// much work it does on a long string, and then stacks marks lower than TextKit 2, kerns
    /// differently and leaves out ligatures. If `text` shapes the same either way, it gets the
    /// default typesetter, which sets a long line faster.
    static func typesetter(for text: NSAttributedString) -> CTTypesetter {
        typesetter(for: text, shapesAlike: shapesAlikeWithoutLimit(text))
    }

    /// A typesetter for `text`, which is the default typesetter if `shapesAlike` says that Core
    /// Text's limit on a long string moves none of the glyphs of `text`.
    static func typesetter(for text: NSAttributedString, shapesAlike: Bool) -> CTTypesetter {
        let length = text.length
        typesetterCount.withLock { $0 += 1 }
        typesetLength.withLock { $0 += length }
        if shapesAlike {
            return CTTypesetterCreateWithAttributedString(text)
        }
        return CTTypesetterCreateWithAttributedStringAndOptions(text, [kCTTypesetterOptionAllowUnboundedLayout: kCFBooleanTrue] as CFDictionary)
            ?? CTTypesetterCreateWithAttributedString(text)
    }

    /// Whether the default typesetter's limit on a long string leaves every glyph of `text` where
    /// it is. That holds if every character is printable ASCII, a tab or a line break, and the
    /// attributes of every run pass ``shapesPlainCharactersAlike(_:)``.
    static func shapesAlikeWithoutLimit(_ text: NSAttributedString) -> Bool {
        let length = text.length
        guard length > 0, let string = CFAttributedStringGetString(text as CFAttributedString) else { return false }
        let isPlain = withUnsafeTemporaryAllocation(of: UniChar.self, capacity: min(length, 1_024)) { buffer in
            var location = 0
            while location < length {
                let count = min(buffer.count, length - location)
                CFStringGetCharacters(string, CFRange(location: location, length: count), buffer.baseAddress!)
                guard buffer[0..<count].allSatisfy(isPlainCharacter) else { return false }
                location += count
            }
            return true
        }
        guard isPlain else { return false }
        var styles = CodeBlockRunStyles()
        var shapesAlike = true
        styles.forEachRun(of: text, in: NSRange(location: 0, length: length)) { style in
            shapesAlike = shapesAlike && style.shapesAlike
        }
        return shapesAlike
    }

    /// Whether `character` is printable ASCII, a tab or a line break.
    static func isPlainCharacter(_ character: UniChar) -> Bool {
        (0x20...0x7E).contains(character) || character == 0x09 || character == 0x0A || character == 0x0D
    }

    /// The font families whose printable ASCII the default typesetter sets as the unbounded one
    /// does in a long string, at every weight and in italic, measured on iOS 26.1, 26.5 and 27.2
    /// (2026-12-09). The font's tables do not tell. Thonburi and Courier both have a `morx` table,
    /// and only Thonburi joins "fi" in a long string once the limit is lifted.
    private static let plainFamilies: Set<String> = ["Menlo", ".AppleSystemUIFontMonospaced"]

    /// Attributes that change where Core Text puts glyphs or which glyphs it picks. A kern, a
    /// tracking and a right-to-left embedding each set a long line differently under the limit.
    private static let shapingAttributes: [NSAttributedString.Key] = [
        .kern, .tracking, .writingDirection, .verticalGlyphForm,
        NSAttributedString.Key(kCTLanguageAttributeName as String),
        NSAttributedString.Key(kCTGlyphInfoAttributeName as String),
        NSAttributedString.Key(kCTRunDelegateAttributeName as String),
        NSAttributedString.Key(kCTRubyAnnotationAttributeName as String),
        NSAttributedString.Key(kCTSuperscriptAttributeName as String),
        NSAttributedString.Key(kCTHorizontalInVerticalFormsAttributeName as String)
    ]

    /// Whether the default typesetter's limit on a long string leaves printable ASCII with
    /// `attributes` as the unbounded typesetter sets it. That holds for Menlo and the system
    /// monospaced font with no feature settings, if no attribute asks for more than the default
    /// ligatures or for a shaping change such as a kern or a language. Any other font can ligate
    /// or kern in a way that the limit skips, and text without a font falls back to Helvetica.
    static func shapesPlainCharactersAlike(_ attributes: NSDictionary) -> Bool {
        guard let font = attributes[NSAttributedString.Key.font] as? UIFont,
              plainFamilies.contains(CTFontCopyFamilyName(font) as String),
              CTFontCopyAttribute(font, kCTFontFeatureSettingsAttribute) == nil,
              (attributes[NSAttributedString.Key.ligature] as? Int ?? 1) <= 1
        else { return false }
        return !shapingAttributes.contains { attributes[$0] != nil }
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
        /// Colors by identity, because hashing and comparing a color by its components cost
        /// about a third of packing a highlighted block. Highlighted code reuses a few color
        /// objects, and `colors` keeps each one alive.
        private var colorIndices: [ObjectIdentifier: UInt32] = [:]
        /// Colors by value. A color equal to one in `colors` but in an object of its own is found
        /// here. Its identity is not recorded, because the object is not kept and its address could
        /// later belong to another color.
        private var colorValueIndices: [UIColor: UInt32] = [:]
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

        /// Adds the glyphs of `line` and returns its measure, read in the same pass over its runs.
        mutating func add(_ line: CTLine, text: NSAttributedString, cache: CodeBlockShapingCache) -> CodeBlockLineMeasure {
            var ink = CodeBlockLineMeasure.Ink(line, text: text, cache: cache)
            let runs = CTLineGetGlyphRuns(line)
            for runIndex in 0..<CFArrayGetCount(runs) {
                let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)
                let count = CTRunGetGlyphCount(run)
                let style = cache.style(of: run)
                guard count > 0, let font = style.font else { continue }
                let fontIndex = index(of: font)
                let colorIndex = style.color.map { index(of: $0) } ?? .max
                Self.withGlyphs(of: run, count: count) { runGlyphs in
                    Self.withAdvances(of: run, count: count) { advances in
                        CodeBlockLineMeasure.withPositions(of: run, count: count) { positions in
                            ink.add(run, font: font, glyphs: runGlyphs, positions: positions, count: count)
                            add(glyphs: runGlyphs, advances: advances, positions: positions, count: count, font: fontIndex, color: colorIndex)
                        }
                    }
                }
            }
            return ink.measure
        }

        private static func withGlyphs<Result>(of run: CTRun, count: Int, _ body: (UnsafePointer<CGGlyph>) -> Result) -> Result {
            if let glyphs = CTRunGetGlyphsPtr(run) {
                return body(glyphs)
            }
            return withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: count) { glyphs in
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), glyphs.baseAddress!)
                return body(glyphs.baseAddress!)
            }
        }

        private static func withAdvances<Result>(of run: CTRun, count: Int, _ body: (UnsafePointer<CGSize>) -> Result) -> Result {
            if let advances = CTRunGetAdvancesPtr(run) {
                return body(advances)
            }
            return withUnsafeTemporaryAllocation(of: CGSize.self, capacity: count) { advances in
                CTRunGetAdvances(run, CFRange(location: 0, length: 0), advances.baseAddress!)
                return body(advances.baseAddress!)
            }
        }

        private mutating func add(
            glyphs runGlyphs: UnsafePointer<CGGlyph>,
            advances: UnsafePointer<CGSize>,
            positions: UnsafePointer<CGPoint>,
            count: Int,
            font: UInt32,
            color: UInt32
        ) {
            var first = 0
            while first < count {
                let end = min(first + CodeBlockShapedText.partLength, count)
                var origin = CGFloat.infinity
                var reach = -CGFloat.infinity
                var hasRise = false
                for index in first..<end {
                    origin = min(origin, positions[index].x)
                    reach = max(reach, positions[index].x + advances[index].width)
                    hasRise = hasRise || positions[index].y != 0
                }
                parts.append(Part(originX: origin, width: Float(reach - origin), start: UInt32(glyphs.count), font: font, color: color))
                let keepsRises = hasRise || !rises.isEmpty
                if hasRise, rises.isEmpty {
                    rises.reserveCapacity(max(expectedGlyphs, glyphs.count + end - first))
                    rises.append(contentsOf: repeatElement(0, count: glyphs.count))
                }
                glyphs.append(contentsOf: UnsafeBufferPointer(start: runGlyphs + first, count: end - first))
                for index in first..<end {
                    offsets.append(Float(positions[index].x - origin))
                }
                if keepsRises {
                    for index in first..<end {
                        rises.append(Float(positions[index].y))
                    }
                }
                first = end
            }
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
            let index: UInt32
            if let known = colorIndices[ObjectIdentifier(color)] ?? colorValueIndices[color] {
                index = known
            } else {
                index = UInt32(colors.count)
                colorIndices[ObjectIdentifier(color)] = index
                colorValueIndices[color] = index
                colors.append(color)
            }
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
