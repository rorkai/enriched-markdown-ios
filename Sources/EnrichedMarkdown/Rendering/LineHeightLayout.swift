import UIKit

/// How TextKit sets the lines of a block whose theme gives a line height.
///
/// Each line is at least `minimum` tall, the theme's line height for the block's font at the
/// current text size. A line that holds a taller font, a raised or lowered run, or an attachment
/// grows to fit them. TextKit then adds the leading of the line's first font below the line.
struct LineHeightLayout: Equatable {
    /// The theme's line height as a multiple of the ascent and descent of the block's font. It is
    /// less than 1 if the theme sets lines closer than the font's own height.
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
    /// Whether the value holds at the default text size, so it scales with the block's font.
    let isForStandardSize: Bool
    /// Whether the lines are a table cell's. A table cell adds the leading that TextKit adds
    /// below each line on top of `value`, and sets no line closer than its font's height.
    let isForTableCells: Bool

    /// The layout that sets lines of the block's font `value` apart at the size the value
    /// holds, or nil if the font has no height.
    func layout(for fonts: BlockFonts) -> LineHeightLayout? {
        let reference = isForStandardSize ? fonts.standardFont : fonts.font
        let height = LineHeightLayout.height(of: reference)
        guard height > 0 else { return nil }
        let leading = isForTableCells ? 0 : max(reference.leading, 0)
        let given = max(value - leading, 0) / height
        let multiple = isForTableCells ? max(given, 1) : given
        let fontHeight = LineHeightLayout.height(of: fonts.font)
        return LineHeightLayout(
            multiple: multiple,
            minimum: multiple * fontHeight,
            fontHeight: fontHeight,
            leading: isForTableCells ? nil : max(fonts.font.leading, 0)
        )
    }
}

extension MarkdownStyleConfiguration {
    /// The line height of the element whose style is at `path`, or nil if its theme gives none.
    ///
    /// - Parameters:
    ///   - unset: The line height of an element whose theme gives none.
    ///   - forTableCells: Whether the line height is for table cells. Table cells add the leading
    ///     that TextKit adds below each line on top of the line height, as they always did, and
    ///     grow every line to fit its font.
    func themeLineHeight(
        of path: KeyPath<MarkdownStyleConfiguration, some TextStyleRecord>,
        whenUnset unset: CGFloat? = nil,
        forTableCells: Bool = false
    ) -> ThemeLineHeight? {
        let style = self[keyPath: path]
        guard let value = style.lineHeight ?? unset, value > 0 else { return nil }
        let variesWithTextSize = style.lineHeightAtDefaultSize.map { $0.value != style.lineHeight } ?? false
        let isForStandardSize = style.lineHeight == nil || (style.scalesLineHeightWithFont && !variesWithTextSize)
        return ThemeLineHeight(value: value, isForStandardSize: isForStandardSize, isForTableCells: forTableCells)
    }

    /// The fonts of a block whose text `font` returns in a configuration.
    ///
    /// If the block's style changed its font after the theme resolved, the style keeps no
    /// default-size font. A text style's font then stands in at the default size.
    func blockFonts(_ font: (MarkdownStyleConfiguration) -> UIFont) -> BlockFonts {
        let current = font(self)
        guard hasDefaultSizeRecords else {
            return BlockFonts(font: current, standardFont: current)
        }
        return BlockFonts(font: current, standardFont: font(defaultSizeStyles))
    }

    /// Keeps the fonts of `standard`, the same theme resolved at the default text size.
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
        let category = preferredContentSizeCategory
        var styles = self
        styles.preferredContentSizeCategory = .large
        styles.paragraph.useFontAtDefaultSize(from: category)
        styles.heading1.useFontAtDefaultSize(from: category)
        styles.heading2.useFontAtDefaultSize(from: category)
        styles.heading3.useFontAtDefaultSize(from: category)
        styles.heading4.useFontAtDefaultSize(from: category)
        styles.heading5.useFontAtDefaultSize(from: category)
        styles.heading6.useFontAtDefaultSize(from: category)
        styles.code.useFontAtDefaultSize(from: category)
        styles.codeBlock.useFontAtDefaultSize(from: category)
        styles.blockquote.useFontAtDefaultSize(from: category)
        styles.list.useFontAtDefaultSize(from: category)
        styles.table.useFontAtDefaultSize(from: category)
        if let record = table.headerFontAtDefaultSize {
            styles.table.headerFont = record.value
        } else {
            styles.table.headerFont = table.headerFont?.atDefaultTextSize(from: category)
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
