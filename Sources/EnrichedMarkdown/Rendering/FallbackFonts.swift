import CoreText
import UIKit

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
    private static let firstChunkLength = 64
    /// How far a substitute may reach past its run's font and still count as fitting. Apple Color
    /// Emoji reaches up to 0.03 pt past the system font at some sizes.
    private static let tolerance: CGFloat = 0.05

    /// Writes into `text` the substitute fonts that reach past their run's font.
    ///
    /// A quick scan finds the words where a font may reach past. Text keeps its fonts everywhere
    /// else, even where it lacks glyphs, because a fitting substitute changes nothing on screen.
    /// The fonts of a word are picked by `fixAttributes(in:)` on a copy of the whole word, because
    /// Core Text picks a substitute from the characters around it, and only the fonts that reach
    /// past are copied back. Words found close together are fixed in one call, because each call
    /// costs about as much as fixing a few hundred characters. A call joins two words only across
    /// ASCII text, which the fonts cover and the call passes quickly.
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
                        let word = wordRange(around: found, in: string)
                        if let last = spans.last, isASCIIGap(between: last, and: word, of: string, buffer: characters.baseAddress!) {
                            spans[spans.count - 1].length = NSMaxRange(word) - last.location
                        } else {
                            spans.append(word)
                        }
                        location = NSMaxRange(word)
                    }
                }
            }
        }
        for span in spans {
            resolve(span, in: text)
        }
    }

    /// The most characters between two words that are resolved in one call.
    private static let joinedGap = 1_024

    /// The characters around `location` up to a space, a tab or a line break on each side.
    private static func wordRange(around location: Int, in string: CFString) -> NSRange {
        let length = CFStringGetLength(string)
        var start = location
        while start > 0, !endsWord(CFStringGetCharacterAtIndex(string, start - 1)) {
            start -= 1
        }
        var end = location + 1
        while end < length, !endsWord(CFStringGetCharacterAtIndex(string, end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    private static func endsWord(_ character: UniChar) -> Bool {
        switch character {
        case 0x09, 0x0A, 0x0D, 0x20, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }

    /// Whether fewer than ``joinedGap`` characters lie between `first` and `second`, all of them
    /// ASCII. Reads the characters into `buffer`, which holds ``chunkLength`` of them.
    private static func isASCIIGap(
        between first: NSRange,
        and second: NSRange,
        of string: CFString,
        buffer: UnsafeMutablePointer<UniChar>
    ) -> Bool {
        let end = second.location
        guard end - NSMaxRange(first) < joinedGap else { return false }
        var location = NSMaxRange(first)
        while location < end {
            let count = min(chunkLength, end - location)
            CFStringGetCharacters(string, CFRange(location: location, length: count), buffer)
            for index in 0..<count where buffer[index] >= 0x80 {
                return false
            }
            location += count
        }
        return true
    }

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
        if reachesPast, CFStringFind(fixed.mutableString, textSelector, []).location != kCFNotFound {
            keepTextPresentation(in: fixedText, from: original, at: span.location)
        }
        if reachesPast {
            text.replaceCharacters(in: span, with: fixed)
        }
    }

    /// Sets the fonts of `original` back over each character of `fixed` that a text presentation
    /// selector follows, with the selector, if the font that `original` asks for has a glyph for
    /// the character. `fixAttributes(in:)` gives such a character a font that has the selector
    /// too, although the selector paints nothing and Core Text draws the character in the asked
    /// font. Other attributes stay as they are, so a link on the selector keeps it. `fixed` is a
    /// copy of `original` from `location` on.
    private static func keepTextPresentation(in fixed: CFMutableAttributedString, from original: CFAttributedString, at location: Int) {
        guard let string = CFAttributedStringGetString(fixed) else { return }
        let length = CFStringGetLength(string)
        var characters = [UniChar](repeating: 0, count: length)
        CFStringGetCharacters(string, CFRange(location: 0, length: length), &characters)
        var glyphs: [CGGlyph] = [0, 0]
        for index in characters.indices where characters[index] == 0xFE0E && index > 0 {
            let isPair = index >= 2 && UTF16.isTrailSurrogate(characters[index - 1]) && isHighSurrogate(characters[index - 2])
            let base = isPair ? index - 2 : index - 1
            guard let asked = CFAttributedStringGetAttributes(original, location + base, nil),
                  let askedFont = (asked as NSDictionary).object(forKey: fontKey) as? UIFont,
                  let picked = CFAttributedStringGetAttribute(fixed, base, fontKey, nil) as? UIFont,
                  picked != askedFont
            else { continue }
            let covers = characters.withUnsafeBufferPointer { buffer in
                CTFontGetGlyphsForCharacters(askedFont, buffer.baseAddress! + base, &glyphs, index - base)
            }
            guard covers else { continue }
            var offset = base
            while offset <= index {
                var run = CFRange()
                let font = CFAttributedStringGetAttribute(original, location + offset, fontKey, &run)
                let end = min(run.location + run.length - location, index + 1)
                let range = CFRange(location: offset, length: end - offset)
                if let font {
                    CFAttributedStringSetAttribute(fixed, range, fontKey, font)
                } else {
                    CFAttributedStringRemoveAttribute(fixed, range, fontKey)
                }
                offset = end
            }
        }
    }

    private static let textSelector = "\u{FE0E}" as CFString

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
        /// past `font`, or nil if there is none. The scan restarts after each word it finds, and
        /// the next such word is often near, so the first chunk it reads is short.
        mutating func firstReach(
            past font: UIFont,
            in range: NSRange,
            characters: UnsafeMutablePointer<UniChar>,
            glyphs: UnsafeMutablePointer<CGGlyph>
        ) -> Int? {
            var location = range.location
            let end = NSMaxRange(range)
            var length = firstChunkLength
            while location < end {
                var count = min(length, end - location)
                length = chunkLength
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
                var selector: Int?
                while end < count, characters[end] >= 0x80 {
                    if characters[end] == 0xFE0F, emojiReaches(past: font) {
                        selector = end
                        break
                    }
                    end += 1
                }
                defer { start = end }
                let base = selector.map { max($0 - 1, 0) }
                let word = start..<max(start, base ?? end)
                if let index = firstReach(past: font, coverage: coverage, in: word, at: location, characters: characters, glyphs: glyphs) {
                    return index
                }
                if let base {
                    return base
                }
            }
            return nil
        }

        /// The index of the first character of `word` that takes a substitute reaching past `font`.
        private mutating func firstReach(
            past font: UIFont,
            coverage: Int,
            in word: Range<Int>,
            at location: Int,
            characters: UnsafeMutablePointer<UniChar>,
            glyphs: UnsafeMutablePointer<CGGlyph>
        ) -> Int? {
            guard !word.isEmpty, !coverages[coverage].covers(characters + word.lowerBound, count: word.count, glyphs: glyphs) else {
                return nil
            }
            let end = word.upperBound
            var index = word.lowerBound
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
