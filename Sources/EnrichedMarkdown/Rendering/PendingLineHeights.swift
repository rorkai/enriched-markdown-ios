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
    /// taller, so its glyphs never reach into the next line.
    private static func setCodeLineHeight(in text: NSMutableAttributedString, range: NSRange, layout: LineHeightLayout) {
        let fonts = RunMetrics(of: text, in: range)
        var height = layout.minimum
        if fonts.height > layout.fontHeight + 0.5 {
            height = max(height, max(layout.multiple, 1) * fonts.height)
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
    }

    /// The height from the lowest point of a run to the highest.
    var height: CGFloat { ascent + descent }
}

/// The fonts that Core Text substitutes for characters that a string's own fonts lack.
///
/// TextKit 1 substitutes these fonts as it lays out text, but TextKit 2 sizes a line only from
/// the fonts in the string. A taller substitute, such as a Myanmar font, then paints into the next
/// line in TextKit 2. Writing the substitutes into the string lets both engines set the same
/// lines. A substitute that reaches no higher or lower than its run's font and adds no more
/// leading changes no line, so the string keeps the run's font there. The system font's
/// substitutes for emoji, Chinese and Hebrew are of that kind.
enum FallbackFonts {
    private static let chunkLength = 512
    /// How far a substitute may reach past its run's font and still count as fitting. Apple Color
    /// Emoji reaches up to 0.03 pt past the system font at some sizes.
    private static let tolerance: CGFloat = 0.05

    /// Writes into `text` the substitute fonts that reach past their run's font.
    ///
    /// A quick scan finds the paragraphs where a font may reach past. Text keeps its fonts
    /// everywhere else, even where it lacks glyphs, because a fitting substitute changes nothing
    /// on screen. Paragraphs found close together are fixed in one call to `fixAttributes(in:)`,
    /// because each call costs about as much as fixing a few hundred characters. The call runs
    /// on a copy of whole paragraphs, because Core Text picks a substitute from the text around
    /// a character. Only the fonts that reach past are copied back.
    static func write(into text: NSMutableAttributedString) {
        let whole = NSRange(location: 0, length: text.length)
        guard whole.length > 0, let string = CFAttributedStringGetString(text as CFAttributedString) else { return }
        var substitutes = Substitutes(string: string)
        var spans: [NSRange] = []
        withUnsafeTemporaryAllocation(of: UniChar.self, capacity: chunkLength) { characters in
            withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: chunkLength) { glyphs in
                text.enumerateAttribute(.font, in: whole, options: .longestEffectiveRangeNotRequired) { value, range, _ in
                    guard let font = value as? UIFont else { return }
                    var location = max(range.location, NSMaxRange(spans.last ?? NSRange()))
                    while location < NSMaxRange(range) {
                        let rest = NSRange(location: location, length: NSMaxRange(range) - location)
                        guard let found = substitutes.firstReach(
                            past: font, in: rest, characters: characters.baseAddress!, glyphs: glyphs.baseAddress!
                        ) else { break }
                        let paragraph = (string as NSString).paragraphRange(for: NSRange(location: found, length: 0))
                        if let last = spans.last, paragraph.location - NSMaxRange(last) < joinedGap {
                            spans[spans.count - 1].length = NSMaxRange(paragraph) - last.location
                        } else {
                            spans.append(paragraph)
                        }
                        location = NSMaxRange(paragraph)
                    }
                }
            }
        }
        for span in spans {
            resolve(span, in: text)
        }
    }

    /// The most characters between two paragraphs that are resolved in one call.
    private static let joinedGap = 1_024

    /// Writes into `span` of `text` the fonts that `fixAttributes(in:)` picks there and that
    /// reach past the font the text asked for. Every other attribute that the call changed, such
    /// as a paragraph style, is set back.
    private static func resolve(_ span: NSRange, in text: NSMutableAttributedString) {
        let fixed = NSMutableAttributedString(attributedString: text.attributedSubstring(from: span))
        fixed.fixAttributes(in: NSRange(location: 0, length: fixed.length))
        let original = text as CFAttributedString
        let fixedText = fixed as CFMutableAttributedString
        var reachesPast = false
        var offset = 0
        while offset < span.length {
            var originalRun = CFRange()
            var fixedRun = CFRange()
            guard let originalAttributes = CFAttributedStringGetAttributes(original, span.location + offset, &originalRun),
                  let fixedAttributes = CFAttributedStringGetAttributes(fixedText, offset, &fixedRun)
            else { return }
            let end = min(originalRun.location + originalRun.length - span.location, fixedRun.location + fixedRun.length)
            let range = CFRange(location: offset, length: end - offset)
            offset = end
            guard fixedAttributes !== originalAttributes, !CFEqual(fixedAttributes, originalAttributes) else { continue }
            let asked = originalAttributes as NSDictionary
            let picked = fixedAttributes as NSDictionary
            guard let askedFont = asked.object(forKey: fontKey) as? UIFont,
                  let pickedFont = picked.object(forKey: fontKey) as? UIFont,
                  pickedFont != askedFont, reaches(pickedFont, past: askedFont)
            else {
                CFAttributedStringSetAttributes(fixedText, range, originalAttributes, true)
                continue
            }
            reachesPast = true
            let keepsTheRest = asked.count == picked.count
                && asked.object(forKey: paragraphStyleKey) as AnyObject? === picked.object(forKey: paragraphStyleKey) as AnyObject?
                && asked.object(forKey: attachmentKey) as AnyObject? === picked.object(forKey: attachmentKey) as AnyObject?
            if !keepsTheRest {
                CFAttributedStringSetAttributes(fixedText, range, originalAttributes, true)
                CFAttributedStringSetAttribute(fixedText, range, fontKey, pickedFont)
            }
        }
        if reachesPast {
            text.replaceCharacters(in: span, with: fixed)
        }
    }

    private static let fontKey = NSAttributedString.Key.font.rawValue as CFString
    private static let paragraphStyleKey = NSAttributedString.Key.paragraphStyle.rawValue as CFString
    private static let attachmentKey = NSAttributedString.Key.attachment.rawValue as CFString

    /// Whether `substitute` reaches higher or lower than `font`, or adds more leading.
    private static func reaches(_ substitute: CTFont, past font: CTFont) -> Bool {
        CTFontGetAscent(substitute) > CTFontGetAscent(font) + tolerance
            || CTFontGetDescent(substitute) > CTFontGetDescent(font) + tolerance
            || max(CTFontGetLeading(substitute), 0) > max(CTFontGetLeading(font), 0) + tolerance
    }

    /// A character and the font that a substitute stands in for.
    private struct SubstituteKey: Hashable {
        let font: ObjectIdentifier
        let character: UInt32
    }

    /// Which characters of the Basic Multilingual Plane a font has glyphs for, looked up once
    /// each. Core Text takes about as long to look up a character as the rest of the scan takes
    /// for it, and a text repeats few distinct characters.
    private struct Coverage {
        /// How many characters one call to Core Text looks up at most when it meets a character
        /// that it has not looked up yet.
        private static let batchLength = 64
        let font: CTFont
        private var known = [UInt64](repeating: 0, count: 1_024)
        private var covered = [UInt64](repeating: 0, count: 1_024)

        init(font: CTFont) {
            self.font = font
        }

        /// Whether the font has a glyph for each of the `count` characters at `characters`.
        mutating func covers(_ characters: UnsafeMutablePointer<UniChar>, count: Int, glyphs: UnsafeMutablePointer<CGGlyph>) -> Bool {
            var index = 0
            while index < count {
                let character = characters[index]
                guard !isHighSurrogate(character) else {
                    let length = index + 1 < count ? 2 : 1
                    guard CTFontGetGlyphsForCharacters(font, characters + index, glyphs, length) else { return false }
                    index += length
                    continue
                }
                let word = Int(character >> 6)
                let bit = UInt64(1) << UInt64(character & 63)
                if known[word] & bit == 0 {
                    lookUp(characters + index, count: count - index, glyphs: glyphs)
                }
                guard covered[word] & bit != 0 else { return false }
                index += 1
            }
            return true
        }

        /// Looks up the characters at `characters` up to the first surrogate, at most
        /// ``batchLength`` of them, in one call to Core Text.
        private mutating func lookUp(_ characters: UnsafeMutablePointer<UniChar>, count: Int, glyphs: UnsafeMutablePointer<CGGlyph>) {
            var length = 0
            while length < min(count, Self.batchLength), !(0xD800...0xDFFF).contains(characters[length]) {
                length += 1
            }
            CTFontGetGlyphsForCharacters(font, characters, glyphs, length)
            for index in 0..<length {
                let word = Int(characters[index] >> 6)
                let bit = UInt64(1) << UInt64(characters[index] & 63)
                known[word] |= bit
                if glyphs[index] != 0 {
                    covered[word] |= bit
                }
            }
        }
    }

    /// The substitutes that Core Text picks for the characters of one string, with whether each
    /// reaches past the font it stands in for.
    private struct Substitutes {
        let string: CFString
        /// For each font, whether the emoji font that Core Text falls back to reaches past it.
        private var emojiReachesPast: [ObjectIdentifier: Bool] = [:]
        /// For each character and run font, the substitute's index in `coverages` and whether it
        /// reaches past the run font. Japanese switches between two substitutes every few
        /// characters, and hashing the substitute font at each switch took most of the scan.
        private var known: [SubstituteKey: (coverage: Int, reachesPast: Bool)] = [:]
        private var coverages: [Coverage] = []
        private var coverageIndices: [CTFont: Int] = [:]

        init(string: CFString) {
            self.string = string
        }

        /// The location of the first character in `range` that may be set in a font reaching
        /// past `font`, or nil if there is none.
        mutating func firstReach(
            past font: UIFont,
            in range: NSRange,
            characters: UnsafeMutablePointer<UniChar>,
            glyphs: UnsafeMutablePointer<CGGlyph>
        ) -> Int? {
            var location = range.location
            let end = NSMaxRange(range)
            while location < end {
                var count = min(chunkLength, end - location)
                CFStringGetCharacters(string, CFRange(location: location, length: count), characters)
                if count < end - location, count > 1, isHighSurrogate(characters[count - 1]) {
                    count -= 1
                }
                if let index = firstReach(past: font, at: location, characters: characters, count: count, glyphs: glyphs) {
                    return location + index
                }
                location += count
            }
            return nil
        }

        /// The index of the first character of the chunk at `location` that may be set in a font
        /// reaching past `font`. Every font covers ASCII, so only the other characters are looked
        /// up, a word at a time unless the word holds a character that the font lacks. Core Text
        /// keeps a substitute for the characters after it that it covers, so a substitute is
        /// looked for again only at a character that the last one lacks. Core Text draws a
        /// character with an emoji presentation selector in its emoji font, even if `font` covers
        /// the character.
        private mutating func firstReach(
            past font: UIFont,
            at location: Int,
            characters: UnsafeMutablePointer<UniChar>,
            count: Int,
            glyphs: UnsafeMutablePointer<CGGlyph>
        ) -> Int? {
            let coverage = coverageIndex(of: font as CTFont)
            var start = 0
            while start < count {
                guard characters[start] >= 0x80 else {
                    start += 1
                    continue
                }
                var end = start
                while end < count, characters[end] >= 0x80 {
                    if characters[end] == 0xFE0F, emojiReaches(past: font) {
                        return max(end - 1, 0)
                    }
                    end += 1
                }
                defer { start = end }
                if coverages[coverage].covers(characters + start, count: end - start, glyphs: glyphs) {
                    continue
                }
                var index = start
                while index < end {
                    var length = Self.length(at: index, of: characters, before: end)
                    guard paintsGlyph(characters[index]), !coverages[coverage].covers(characters + index, count: length, glyphs: glyphs) else {
                        index += length
                        continue
                    }
                    let substitute = substitute(for: font, at: location + index, characters: characters + index, length: length)
                    if substitute.reachesPast {
                        return index
                    }
                    index += length
                    while index < end {
                        length = Self.length(at: index, of: characters, before: end)
                        guard !paintsGlyph(characters[index])
                            || coverages[substitute.coverage].covers(characters + index, count: length, glyphs: glyphs)
                        else { break }
                        index += length
                    }
                }
            }
            return nil
        }

        /// A character that only an emoji font draws. For the system font, Core Text falls back to
        /// a variant of Apple Color Emoji that fits it, and for other fonts to a taller one.
        private static let emoji = "\u{1F338}" as CFString

        private mutating func emojiReaches(past font: UIFont) -> Bool {
            if let known = emojiReachesPast[ObjectIdentifier(font)] {
                return known
            }
            let emoji = CTFontCreateForString(font as CTFont, Self.emoji, CFRange(location: 0, length: CFStringGetLength(Self.emoji)))
            let reaches = FallbackFonts.reaches(emoji, past: font as CTFont)
            emojiReachesPast[ObjectIdentifier(font)] = reaches
            return reaches
        }

        /// The length of the character at `index`, which is 2 for a surrogate pair.
        private static func length(at index: Int, of characters: UnsafeMutablePointer<UniChar>, before end: Int) -> Int {
            isHighSurrogate(characters[index]) && index + 1 < end ? 2 : 1
        }

        private mutating func coverageIndex(of font: CTFont) -> Int {
            if let index = coverageIndices[font] {
                return index
            }
            coverages.append(Coverage(font: font))
            coverageIndices[font] = coverages.count - 1
            return coverages.count - 1
        }

        private mutating func substitute(
            for font: UIFont,
            at location: Int,
            characters: UnsafeMutablePointer<UniChar>,
            length: Int
        ) -> (coverage: Int, reachesPast: Bool) {
            var character = UInt32(characters[0])
            if length == 2 {
                character = 0x10000 + ((character - 0xD800) << 10) + (UInt32(characters[1]) - 0xDC00)
            }
            let key = SubstituteKey(font: ObjectIdentifier(font), character: character)
            if let substitute = known[key] {
                return substitute
            }
            let substitute = CTFontCreateForString(font as CTFont, string, CFRange(location: location, length: length))
            let reachesPast = FallbackFonts.reaches(substitute, past: font as CTFont)
            let found = (coverage: coverageIndex(of: substitute), reachesPast: reachesPast)
            known[key] = found
            return found
        }
    }

    private static func isHighSurrogate(_ character: UniChar) -> Bool {
        (0xD800...0xDBFF).contains(character)
    }

    /// Whether a character paints a glyph of its own. Line breaks, joiners, directional marks,
    /// variation selectors, the low half of a surrogate pair and the character that an
    /// attachment draws over do not.
    private static func paintsGlyph(_ character: UniChar) -> Bool {
        switch character {
        case 0x80...0x9F, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0xFE00...0xFE0F, 0xDC00...0xDFFF, 0xFFFC:
            return false
        default:
            return true
        }
    }
}
