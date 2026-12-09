import UIKit

/// How TextKit sets the lines of a block whose theme gives a line height.
///
/// TextKit multiplies the ascent and descent of the fonts on each line by `multiple`, so a line
/// takes its height from the fonts that set it and grows with them under Dynamic Type. Each line
/// is at least `minimum` tall, the height of a line of the block's own font at that multiple.
/// The minimum keeps a line set only in a smaller font, such as inline code, from closing up, and
/// it keeps TextKit 1 and TextKit 2 together when the font has negative leading. TextKit then
/// adds the leading of the line's first font below the line.
struct LineHeightLayout: Equatable {
    let multiple: CGFloat
    let minimum: CGFloat
    /// The ascent and descent of the block's font at the current text size.
    let fontHeight: CGFloat
    /// The leading that TextKit adds below a line of the block's font, or nil if the line height
    /// leaves the leading out, as in table cells. It is 0 if the font's leading is negative,
    /// because TextKit adds no negative leading.
    let leading: CGFloat?

    /// The height that TextKit multiplies, the font's ascent and descent.
    static func height(of font: UIFont) -> CGFloat {
        font.ascender - font.descender
    }
}

/// The font that sets a block's text, at the current text size and at the default one.
struct BlockFonts: Equatable {
    let font: UIFont
    /// The font at the default text size. If the configuration has no styles for that size,
    /// this is `font`.
    let standardFont: UIFont
}

/// A theme's line height for an element.
struct ThemeLineHeight: Equatable {
    /// The distance from one baseline to the next.
    let value: CGFloat
    /// Whether the value holds at the default text size. It does if the theme's `lineHeight(_:)`
    /// gave the same value at the default size and at the current one. A value that the theme
    /// works out for the trait collection, or that changed after the theme resolved, holds at
    /// the current size.
    let isForStandardSize: Bool
    /// Whether `value` includes the leading that TextKit adds below each line.
    let includesLeading: Bool

    /// The layout that sets lines of the block's font `value` apart at the size the value
    /// holds, or nil if the font has no height.
    func layout(for fonts: BlockFonts) -> LineHeightLayout? {
        let reference = isForStandardSize ? fonts.standardFont : fonts.font
        let height = LineHeightLayout.height(of: reference)
        guard height > 0 else { return nil }
        let leading = includesLeading ? max(reference.leading, 0) : 0
        let multiple = max(value - leading, 0) / height
        let fontHeight = LineHeightLayout.height(of: fonts.font)
        return LineHeightLayout(
            multiple: multiple,
            minimum: multiple * fontHeight,
            fontHeight: fontHeight,
            leading: includesLeading ? max(fonts.font.leading, 0) : nil
        )
    }
}

extension MarkdownStyleConfiguration {
    /// The line height of the element whose style is at `path`, or nil if its theme gives none.
    ///
    /// - Parameters:
    ///   - unset: The line height of an element whose theme gives none.
    ///   - includesLeading: Whether the line height includes the leading that TextKit adds below
    ///     each line. Table cells add it on top of the line height, as they always did.
    func themeLineHeight(
        of path: KeyPath<MarkdownStyleConfiguration, some TextStyleRecord>,
        whenUnset unset: CGFloat? = nil,
        includesLeading: Bool = true
    ) -> ThemeLineHeight? {
        let style = self[keyPath: path]
        guard let value = style.lineHeight ?? unset, value > 0 else { return nil }
        let isForStandardSize = style.lineHeight == nil || style.lineHeightAtDefaultSize?.value == style.lineHeight
        return ThemeLineHeight(value: value, isForStandardSize: isForStandardSize, includesLeading: includesLeading)
    }

    /// The fonts of a block whose text `font` returns in a configuration.
    ///
    /// If the block's style changed its font after the theme resolved, the style keeps no
    /// default-size font, and the current font stands in.
    func blockFonts(_ font: (MarkdownStyleConfiguration) -> UIFont) -> BlockFonts {
        let current = font(self)
        guard hasDefaultSizeRecords else {
            return BlockFonts(font: current, standardFont: current)
        }
        return BlockFonts(font: current, standardFont: font(defaultSizeStyles))
    }

    /// Keeps the fonts and line heights of `standard`, the same theme resolved at the default
    /// text size.
    mutating func recordDefaultSize(from standard: MarkdownStyleConfiguration) {
        paragraph.recordDefaultSize(from: standard.paragraph)
        heading1.recordDefaultSize(from: standard.heading1)
        heading2.recordDefaultSize(from: standard.heading2)
        heading3.recordDefaultSize(from: standard.heading3)
        heading4.recordDefaultSize(from: standard.heading4)
        heading5.recordDefaultSize(from: standard.heading5)
        heading6.recordDefaultSize(from: standard.heading6)
        code.recordDefaultSize(from: standard.code)
        codeBlock.recordDefaultSize(from: standard.codeBlock)
        blockquote.recordDefaultSize(from: standard.blockquote)
        list.recordDefaultSize(from: standard.list)
        table.recordDefaultSize(from: standard.table)
        table.headerFontAtDefaultSize = DefaultSizeValue(standard.table.headerFont)
        hasDefaultSizeRecords = true
    }

    /// The styles with the fonts that the theme gave at the default text size, at that size.
    private var defaultSizeStyles: MarkdownStyleConfiguration {
        var styles = self
        styles.preferredContentSizeCategory = .large
        styles.paragraph.useFontAtDefaultSize()
        styles.heading1.useFontAtDefaultSize()
        styles.heading2.useFontAtDefaultSize()
        styles.heading3.useFontAtDefaultSize()
        styles.heading4.useFontAtDefaultSize()
        styles.heading5.useFontAtDefaultSize()
        styles.heading6.useFontAtDefaultSize()
        styles.code.useFontAtDefaultSize()
        styles.codeBlock.useFontAtDefaultSize()
        styles.blockquote.useFontAtDefaultSize()
        styles.list.useFontAtDefaultSize()
        styles.table.useFontAtDefaultSize()
        if let record = table.headerFontAtDefaultSize {
            styles.table.headerFont = record.value
        }
        return styles
    }

    /// The fonts of a paragraph outside any other block.
    var paragraphFonts: BlockFonts {
        blockFonts { $0.paragraph.font ?? $0.bodyFont }
    }

    /// The fonts of a list's text.
    var listFonts: BlockFonts {
        blockFonts { $0.list.font ?? $0.bodyFont }
    }

    /// The layout of a code block's lines, or nil if the theme gives no line height.
    var codeBlockLayout: LineHeightLayout? {
        let fonts = blockFonts { $0.codeBlock.font ?? CodeBlockAttachmentStyle.defaultFont }
        return themeLineHeight(of: \.codeBlock)?.layout(for: fonts)
    }
}

/// The fonts that set a run of text once Core Text substitutes fonts for the characters that
/// the text's own fonts have no glyphs for.
struct ShapingFonts {
    /// The largest ascent among the fonts.
    private(set) var ascent: CGFloat = 0
    /// The largest descent among the fonts, as a distance below the baseline.
    private(set) var descent: CGFloat = 0
    /// The largest descent among the fonts that the text asks for. TextKit 2 sizes a line from
    /// these alone.
    private(set) var requestedDescent: CGFloat = 0
    /// The leading of the font that the text asks for on the most characters, or nil if no
    /// character has a font. It is 0 if that font's leading is negative.
    private(set) var dominantLeading: CGFloat?
    /// Whether the text holds an attachment.
    private(set) var hasAttachment = false

    /// The fonts of `range` in `text`. Every font covers ASCII, so only the other characters are
    /// looked up, a word at a time unless the word's font lacks one of them.
    ///
    /// - Parameter unsetFont: The font of characters that have none, or nil to leave them out.
    init(of text: NSAttributedString, in range: NSRange, unsetFont: UIFont? = nil) {
        guard range.length > 0, let string = CFAttributedStringGetString(text as CFAttributedString) else { return }
        self = withUnsafeTemporaryAllocation(of: UniChar.self, capacity: range.length) { characters in
            CFStringGetCharacters(string, CFRange(location: range.location, length: range.length), characters.baseAddress!)
            return withUnsafeTemporaryAllocation(of: CGGlyph.self, capacity: range.length) { glyphs in
                Self(
                    text,
                    string: string,
                    range: range,
                    characters: UnsafeBufferPointer(characters),
                    glyphs: glyphs.baseAddress!,
                    unsetFont: unsetFont
                )
            }
        }
    }

    private init(
        _ text: NSAttributedString,
        string: CFString,
        range: NSRange,
        characters: UnsafeBufferPointer<UniChar>,
        glyphs: UnsafeMutablePointer<CGGlyph>,
        unsetFont: UIFont?
    ) {
        var substitutes: [CTFont] = []
        var fonts: [(font: UIFont, length: Int)] = []
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var requestedDescent: CGFloat = 0
        var hasAttachment = false
        func add(_ font: CTFont) {
            ascent = max(ascent, CTFontGetAscent(font))
            descent = max(descent, CTFontGetDescent(font))
        }
        func covers(_ font: CTFont, _ start: Int, _ count: Int) -> Bool {
            CTFontGetGlyphsForCharacters(font, characters.baseAddress! + start, glyphs, count)
        }
        text.enumerateAttribute(.font, in: range, options: .longestEffectiveRangeNotRequired) { value, subrange, _ in
            let font = (value as? UIFont) ?? unsetFont
            if let font {
                add(font)
                requestedDescent = max(requestedDescent, CTFontGetDescent(font))
                if let index = fonts.firstIndex(where: { $0.font === font }) ?? fonts.firstIndex(where: { $0.font == font }) {
                    fonts[index].length += subrange.length
                } else {
                    fonts.append((font, subrange.length))
                }
            }
            let end = NSMaxRange(subrange) - range.location
            var start = subrange.location - range.location
            while start < end {
                guard characters[start] >= 0x80 else {
                    start += 1
                    continue
                }
                var wordEnd = start
                var holdsObjectReplacement = false
                while wordEnd < end, characters[wordEnd] >= 0x80 {
                    holdsObjectReplacement = holdsObjectReplacement || characters[wordEnd] == 0xFFFC
                    wordEnd += 1
                }
                defer { start = wordEnd }
                if holdsObjectReplacement, !hasAttachment {
                    hasAttachment = (start..<wordEnd).contains {
                        characters[$0] == 0xFFFC && text.attribute(.attachment, at: range.location + $0, effectiveRange: nil) != nil
                    }
                }
                guard let font, !covers(font, start, wordEnd - start) else { continue }
                for index in start..<wordEnd {
                    guard Self.paintsGlyph(characters[index]) else { continue }
                    let count = Self.isHighSurrogate(characters[index]) && index + 1 < characters.count ? 2 : 1
                    guard !covers(font, index, count), !substitutes.contains(where: { covers($0, index, count) }) else { continue }
                    let substitute = CTFontCreateForString(font, string, CFRange(location: range.location + index, length: count))
                    substitutes.append(substitute)
                    add(substitute)
                }
            }
        }
        self.ascent = ascent
        self.descent = descent
        self.requestedDescent = requestedDescent
        self.dominantLeading = fonts.max { $0.length < $1.length }.map { max($0.font.leading, 0) }
        self.hasAttachment = hasAttachment
    }

    /// The ascent and descent of the tallest font.
    var height: CGFloat { ascent + descent }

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
