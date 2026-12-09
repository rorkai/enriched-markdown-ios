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
    /// Whether the value holds at the default text size. If the theme gives another value at
    /// the current size, or the value changed after the theme resolved, it holds at this size.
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
        return LineHeightLayout(multiple: multiple, minimum: multiple * LineHeightLayout.height(of: fonts.font))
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
        let lineHeight = self[keyPath: path].lineHeight
        guard let value = lineHeight ?? unset, value > 0 else { return nil }
        let isForStandardSize = standardSize.map {
            $0.standard[keyPath: path].lineHeight == lineHeight && $0.resolved[keyPath: path].lineHeight == lineHeight
        } ?? true
        return ThemeLineHeight(value: value, isForStandardSize: isForStandardSize, includesLeading: includesLeading)
    }

    /// The fonts of a block whose text `font` returns in a configuration.
    ///
    /// If the font changed after the theme resolved, the configuration has no default-size
    /// font for it, and the current font stands in.
    func blockFonts(_ font: (MarkdownStyleConfiguration) -> UIFont) -> BlockFonts {
        let current = font(self)
        guard let sizes = standardSize, font(sizes.resolved) == current else {
            return BlockFonts(font: current, standardFont: current)
        }
        return BlockFonts(font: current, standardFont: font(sizes.standard))
    }

    /// The fonts of a paragraph outside any other block.
    var paragraphFonts: BlockFonts {
        blockFonts { $0.paragraph.font ?? $0.bodyFont }
    }

    /// The fonts of a list's text.
    var listFonts: BlockFonts {
        blockFonts { $0.list.font ?? $0.bodyFont }
    }

    /// The height of every line of a code block, or nil if the theme gives no line height. Code
    /// keeps one grid, so each line takes the height of a line of the block's font, and a
    /// taller fallback font does not move the lines below it.
    var codeBlockLineHeight: CGFloat? {
        let fonts = blockFonts { $0.codeBlock.font ?? CodeBlockAttachmentStyle.defaultFont }
        return themeLineHeight(of: \.codeBlock)?.layout(for: fonts)?.minimum
    }
}
