import CoreText
import UIKit

/// The line heights that renderers ask for while they build an attributed string.
///
/// A renderer records the paragraphs of a block with the layout that its theme gives. The fonts
/// and baseline offsets of the block can still change after that, so `resolve(in:)` sets the line
/// heights once the string is complete. The records sit beside the text rather than on it, so
/// that setting them rewrites no run of the text, and the render context moves them when it
/// inserts or deletes text.
struct PendingLineHeights {
    private struct Entry {
        /// Where the paragraph or the code starts in the text.
        var location: Int
        let layout: LineHeightLayout
        /// The length of the code that starts at `location`, or nil for a paragraph. Code takes
        /// one line height for all of its lines.
        let codeLength: Int?
    }

    /// Ordered by location, with at most one entry for each location.
    private var entries: [Entry] = []

    /// Records the paragraphs of `range` to take their line height from `layout`. A later record
    /// for the same paragraphs replaces this one.
    mutating func record(_ layout: LineHeightLayout, forParagraphsIn range: NSRange, of text: NSString) {
        guard range.length > 0 else { return }
        var location = Self.isParagraphStart(range.location, in: text)
            ? range.location
            : text.paragraphRange(for: NSRange(location: range.location, length: 0)).location
        while location < NSMaxRange(range) {
            set(Entry(location: location, layout: layout, codeLength: nil))
            guard let next = Self.paragraph(at: location, in: text, before: NSMaxRange(range))?.end else { return }
            location = next
        }
    }

    /// Records the code in `range` to set every line to one height, so the lines stay on one grid.
    /// Later changes may insert text before the code or remove text after it, but not inside it.
    mutating func recordCode(_ layout: LineHeightLayout, in range: NSRange) {
        guard range.length > 0 else { return }
        set(Entry(location: range.location, layout: layout, codeLength: range.length))
    }

    /// Moves the records at or after `location` by `count` characters. Call it after inserting
    /// `count` characters at `location`.
    mutating func insertCharacters(_ count: Int, at location: Int) {
        var index = entries.endIndex
        while index > entries.startIndex, entries[index - 1].location >= location {
            index -= 1
            entries[index].location += count
        }
    }

    /// Drops the records from `location` on. Call it after deleting the text from `location` to
    /// its end.
    mutating func removeCharacters(from location: Int) {
        while let last = entries.last, last.location >= location {
            entries.removeLast()
        }
    }

    /// Writes the fonts that Core Text substitutes for missing glyphs into `text`, then sets the
    /// line height of every recorded paragraph from the fonts and baseline offsets it holds.
    ///
    /// Call it once per attributed string, after the last change to its fonts and offsets.
    func resolve(in text: NSMutableAttributedString) {
        guard text.length > 0 else { return }
        FallbackFonts.write(into: text)
        let string = text.mutableString
        for entry in entries where entry.location < text.length {
            if let codeLength = entry.codeLength {
                let code = NSRange(location: entry.location, length: min(codeLength, text.length - entry.location))
                Self.setCodeLineHeight(in: text, range: code, layout: entry.layout)
                continue
            }
            let paragraph = Self.isParagraphStart(entry.location, in: string)
                ? Self.paragraph(at: entry.location, in: string, before: text.length)
                : nil
            let content = paragraph.map { NSRange(location: entry.location, length: $0.contentEnd - entry.location) }
                ?? Self.contentRange(of: string.paragraphRange(for: NSRange(location: entry.location, length: 0)), in: string)
            let whole = paragraph.map { NSRange(location: entry.location, length: $0.end - entry.location) }
                ?? string.paragraphRange(for: NSRange(location: entry.location, length: 0))
            Self.setLineHeight(in: text, paragraph: whole, content: content, layout: entry.layout)
        }
    }

    private mutating func set(_ entry: Entry) {
        guard let last = entries.last, last.location >= entry.location else {
            entries.append(entry)
            return
        }
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].location < entry.location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if entries[low].location == entry.location {
            entries[low] = entry
        } else {
            entries.insert(entry, at: low)
        }
    }

    /// Sets the line height of `paragraph` as `layout` says, from the runs in `content`.
    ///
    /// Every line is at least the minimum tall and grows to fit taller fonts, raised or lowered
    /// runs and attachments. If all of the paragraph's fonts share one leading, the minimum makes
    /// up its difference from the block font's leading, so a paragraph of inline code keeps the
    /// theme's line height. TextKit adds the leading of each line's first font, so a paragraph
    /// that mixes leadings has no minimum that fits every line.
    ///
    /// If the theme sets lines closer than the font's own height, lines are exactly the minimum
    /// tall, unless the paragraph holds something taller than the block's font. Then every line
    /// takes the height of its fonts, because TextKit has no way to size one line apart from the
    /// others in its paragraph.
    ///
    /// The glyphs of a raised or lowered run can reach past its font. TextKit puts each line's
    /// baseline above that line's descent, so if the paragraph holds such a run, the minimum also
    /// fits the highest glyph above the deepest descent, and the glyph that reaches farthest below
    /// its own font's descent.
    private static func setLineHeight(
        in text: NSMutableAttributedString,
        paragraph: NSRange,
        content: NSRange,
        layout: LineHeightLayout
    ) {
        let fonts = RunMetrics(of: text, in: content)
        var minimum = layout.minimum
        if let leading = layout.leading, let textLeading = fonts.sharedLeading {
            minimum += leading - textLeading
        }
        if fonts.hasShiftedRun {
            let ink = RunMetrics.ink(of: text, in: content)
            minimum = max(minimum, ink.ascent + fonts.descent + ink.overhang)
        }
        minimum = max(minimum, 0)
        let isExact = layout.multiple < 1 && !fonts.hasAttachment && fonts.height <= layout.fontHeight + 0.5
        text.enumerateAttribute(.paragraphStyle, in: paragraph, options: []) { value, run, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.lineSpacing = 0
            style.lineHeightMultiple = isExact ? layout.multiple : 1
            style.minimumLineHeight = minimum
            style.maximumLineHeight = isExact ? minimum : 0
            text.addAttribute(.paragraphStyle, value: style, range: run)
        }
    }

    /// Sets every line of the code in `range` to one height. The height is a line of the block's
    /// font at the theme's line height, or a line of the tallest font in the code if that is
    /// taller, so its glyphs never reach into the next line. A combining mark can reach past its
    /// font, so if a line holds one, the height also fits the ink of such lines below the
    /// font's ascent, or below their ink if it reaches higher.
    private static func setCodeLineHeight(in text: NSMutableAttributedString, range: NSRange, layout: LineHeightLayout) {
        let fonts = RunMetrics(of: text, in: range)
        var height = layout.minimum
        if fonts.height > layout.fontHeight + 0.5 {
            height = max(height, max(layout.multiple, 1) * fonts.height)
        }
        if let ink = RunMetrics.inkOfLinesWithMarks(in: text, range: range) {
            height = max(height, max(ink.ascent, fonts.ascent) + fonts.descent + ink.overhang)
        }
        guard height > 0 else { return }
        let style = ParagraphStyleHelpers.getOrCreateParagraphStyle(in: text, at: range.location)
        style.lineSpacing = 0
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        text.addAttribute(.paragraphStyle, value: style, range: range)
    }

    private static func isParagraphStart(_ location: Int, in string: NSString) -> Bool {
        location == 0 || isParagraphSeparator(string.character(at: location - 1))
    }

    private static func isParagraphSeparator(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x2029
    }

    /// Where the paragraph that starts at `location` ends its content and where the next one
    /// starts, if its separator lies before `limit`.
    private static func paragraph(at location: Int, in string: NSString, before limit: Int) -> (contentEnd: Int, end: Int)? {
        guard let separator = firstParagraphSeparator(in: NSRange(location: location, length: limit - location), of: string) else {
            return limit == string.length ? (limit, limit) : nil
        }
        var end = separator + 1
        if string.character(at: separator) == 0x0D, end < string.length, string.character(at: end) == 0x0A {
            end += 1
        }
        return (separator, end)
    }

    /// The location of the first paragraph separator in `range`. Reading the characters in chunks
    /// costs much less than `rangeOfCharacter(from:options:range:)`, which tests a character set
    /// for each one.
    private static func firstParagraphSeparator(in range: NSRange, of string: NSString) -> Int? {
        let chunkLength = 256
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { characters in
            var location = range.location
            while location < NSMaxRange(range) {
                let count = min(chunkLength, NSMaxRange(range) - location)
                string.getCharacters(characters.baseAddress!, range: NSRange(location: location, length: count))
                if let index = characters[0..<count].firstIndex(where: isParagraphSeparator) {
                    return location + index
                }
                location += count
            }
            return nil
        }
    }

    /// `paragraph` without the line break that ends it.
    private static func contentRange(of paragraph: NSRange, in string: NSString) -> NSRange {
        var end = NSMaxRange(paragraph)
        while end > paragraph.location, [0x0A, 0x0D, 0x2029].contains(string.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: paragraph.location, length: end - paragraph.location)
    }
}

/// How far the runs of a range of text reach from the baseline, with their baseline offsets.
struct RunMetrics {
    /// The farthest that a run reaches above the baseline.
    private(set) var ascent: CGFloat = 0
    /// The farthest that a run reaches below the baseline.
    private(set) var descent: CGFloat = 0
    /// The leading that the fonts of every run share, or nil if they differ or no run has a font.
    /// It is 0 if the fonts' leading is negative, because TextKit adds no negative leading.
    private(set) var sharedLeading: CGFloat?
    /// Whether the text holds an attachment.
    private(set) var hasAttachment = false
    /// Whether a run of the text has a baseline offset.
    private(set) var hasShiftedRun = false

    private static let fontKey = NSAttributedString.Key.font.rawValue as NSString
    private static let baselineOffsetKey = NSAttributedString.Key.baselineOffset.rawValue as NSString
    private static let attachmentKey = NSAttributedString.Key.attachment.rawValue as NSString

    init(of text: NSAttributedString, in range: NSRange) {
        guard range.length > 0 else { return }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var firstLeading: CGFloat?
        var leadingsDiffer = false
        var hasAttachment = false
        var hasShiftedRun = false
        let attributed = text as CFAttributedString
        let end = NSMaxRange(range)
        var location = range.location
        while location < end {
            var run = CFRange()
            let attributes = CFAttributedStringGetAttributes(attributed, location, &run) as NSDictionary
            location = run.location + run.length
            if attributes.object(forKey: Self.attachmentKey) != nil {
                hasAttachment = true
            }
            guard let font = attributes.object(forKey: Self.fontKey) as? UIFont else { continue }
            let offset = (attributes.object(forKey: Self.baselineOffsetKey) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            ascent = max(ascent, font.ascender + offset)
            descent = max(descent, -font.descender - offset)
            hasShiftedRun = hasShiftedRun || offset != 0
            let leading = max(font.leading, 0)
            if let firstLeading {
                leadingsDiffer = leadingsDiffer || abs(firstLeading - leading) > 0.01
            } else {
                firstLeading = leading
            }
        }
        self.ascent = ascent
        self.descent = descent
        self.sharedLeading = leadingsDiffer ? nil : firstLeading
        self.hasAttachment = hasAttachment
        self.hasShiftedRun = hasShiftedRun
    }

    /// How far the glyphs that Core Text shapes for `range` of `text` reach above the baseline,
    /// and how far the deepest of them reaches below its run's descent. Core Text places the
    /// glyphs at their baseline offsets. The overhang is 0 if every glyph stays above its run's
    /// descent.
    static func ink(of text: NSAttributedString, in range: NSRange) -> (ascent: CGFloat, overhang: CGFloat) {
        let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: range))
        var ascent: CGFloat = 0
        var overhang: CGFloat = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let font = attributes.object(forKey: kCTFontAttributeName) as? UIFont else { continue }
            let offset = (attributes.object(forKey: baselineOffsetKey) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var bounds = [CGRect](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            CTFontGetBoundingRectsForGlyphs(font as CTFont, .default, glyphs, &bounds, count)
            let runDescent = -font.descender - offset
            for index in 0..<count where !bounds[index].isEmpty {
                ascent = max(ascent, bounds[index].maxY + positions[index].y)
                overhang = max(overhang, -(bounds[index].minY + positions[index].y) - runDescent)
            }
        }
        return (ascent, overhang)
    }

    /// The ink of the lines of `range` that hold a combining mark, as `ink(of:in:)` measures it,
    /// or nil if no line holds one. Only those lines are shaped, because shaping every line of
    /// long code costs more than the layout, and glyphs without marks stay inside their fonts.
    static func inkOfLinesWithMarks(in text: NSAttributedString, range: NSRange) -> (ascent: CGFloat, overhang: CGFloat)? {
        let string = text.string as NSString
        let chunkLength = 256
        var ink: (ascent: CGFloat, overhang: CGFloat)?
        var lineStart = range.location
        var holdsMark = false
        var previous: unichar = 0
        func endLine(at location: Int) {
            if holdsMark, location > lineStart {
                let line = Self.ink(of: text, in: NSRange(location: lineStart, length: location - lineStart))
                ink = (max(ink?.ascent ?? 0, line.ascent), max(ink?.overhang ?? 0, line.overhang))
            }
            lineStart = location + 1
            holdsMark = false
        }
        withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { characters in
            var location = range.location
            while location < NSMaxRange(range) {
                let count = min(chunkLength, NSMaxRange(range) - location)
                string.getCharacters(characters.baseAddress!, range: NSRange(location: location, length: count))
                for index in 0..<count {
                    let character = characters[index]
                    switch character {
                    case 0x0A, 0x0D, 0x2028, 0x2029:
                        endLine(at: location + index)
                    case 0x0300... where !holdsMark:
                        holdsMark = isMark(character, after: previous)
                    default:
                        break
                    }
                    previous = character
                }
                location += count
            }
        }
        endLine(at: NSMaxRange(range))
        return ink
    }

    /// Whether the UTF-16 unit `character`, after `previous`, ends a combining mark.
    private static func isMark(_ character: unichar, after previous: unichar) -> Bool {
        var value = UInt32(character)
        if UTF16.isTrailSurrogate(character) {
            guard UTF16.isLeadSurrogate(previous) else { return false }
            value = 0x10000 + ((UInt32(previous) - 0xD800) << 10) + (value - 0xDC00)
        }
        return Unicode.Scalar(value).map(CharacterSet.nonBaseCharacters.contains) ?? false
    }

    /// The height from the lowest point of a run to the highest.
    var height: CGFloat { ascent + descent }
}
