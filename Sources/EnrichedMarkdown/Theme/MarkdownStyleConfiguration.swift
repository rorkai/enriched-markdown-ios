import UIKit

public struct MarkdownStyleConfiguration: Equatable, Sendable {
    public var paragraph: ElementStyle
    public var heading1: ElementStyle
    public var heading2: ElementStyle
    public var heading3: ElementStyle
    public var heading4: ElementStyle
    public var heading5: ElementStyle
    public var heading6: ElementStyle
    public var link: ElementStyle
    public var strong: ElementStyle
    public var emphasis: ElementStyle
    public var strikethrough: ElementStyle
    public var underline: ElementStyle
    public var superscript: BaselineShiftStyle
    public var `subscript`: BaselineShiftStyle
    public var highlight: ElementStyle
    public var spoiler: SpoilerStyle
    public var code: ElementStyle
    public var image: ImageStyle
    public var inlineImage: InlineImageStyle
    public var thematicBreak: ThematicBreakStyle
    public var codeBlock: CodeBlockStyle
    public var blockquote: BlockquoteStyle
    public var list: ListStyle
    public var taskList: TaskListStyle
    public var table: TableStyle
    /// Styles of optional modules' elements (`EnrichedMarkdownLaTeX`'s math
    /// panel, say), keyed by the module's own record type.
    package var pluginStyles = PluginStyleStorage()
    /// The color scheme, contrast, and text size `resolve(layers:traitCollection:)`
    /// resolved the styles for, which content that bakes a color in, such as
    /// a code highlighter or a rasterized formula, resolves its colors by.
    /// They are plain values because the full trait collection changes
    /// between view updates in traits no style reads.
    package var userInterfaceStyle: UIUserInterfaceStyle = .unspecified
    package var accessibilityContrast: UIAccessibilityContrast = .unspecified
    package var preferredContentSizeCategory: UIContentSizeCategory = .unspecified
    /// The styles that the same theme resolves at the default text size, or nil if these are
    /// those styles. A renderer reads how an element's font grows from them.
    package var standardSize: StandardSizeStyles?

    /// The traits this configuration was resolved for, built from the plain
    /// values above, for content that resolves a dynamic color ahead of
    /// drawing it.
    package var renderTraits: UITraitCollection {
        UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: userInterfaceStyle),
            UITraitCollection(accessibilityContrast: accessibilityContrast),
            UITraitCollection(preferredContentSizeCategory: preferredContentSizeCategory)
        ])
    }

    public init(
        paragraph: ElementStyle = ElementStyle(),
        heading1: ElementStyle = ElementStyle(),
        heading2: ElementStyle = ElementStyle(),
        heading3: ElementStyle = ElementStyle(),
        heading4: ElementStyle = ElementStyle(),
        heading5: ElementStyle = ElementStyle(),
        heading6: ElementStyle = ElementStyle(),
        link: ElementStyle = ElementStyle(),
        strong: ElementStyle = ElementStyle(),
        emphasis: ElementStyle = ElementStyle(),
        strikethrough: ElementStyle = ElementStyle(),
        underline: ElementStyle = ElementStyle(),
        superscript: BaselineShiftStyle = BaselineShiftStyle(),
        subscript subscriptStyle: BaselineShiftStyle = BaselineShiftStyle(),
        highlight: ElementStyle = ElementStyle(),
        spoiler: SpoilerStyle = SpoilerStyle(),
        code: ElementStyle = ElementStyle(),
        image: ImageStyle = ImageStyle(),
        inlineImage: InlineImageStyle = InlineImageStyle(),
        thematicBreak: ThematicBreakStyle = ThematicBreakStyle(),
        codeBlock: CodeBlockStyle = CodeBlockStyle(),
        blockquote: BlockquoteStyle = BlockquoteStyle(),
        list: ListStyle = ListStyle(),
        taskList: TaskListStyle = TaskListStyle(),
        table: TableStyle = TableStyle()
    ) {
        self.paragraph = paragraph
        self.heading1 = heading1
        self.heading2 = heading2
        self.heading3 = heading3
        self.heading4 = heading4
        self.heading5 = heading5
        self.heading6 = heading6
        self.link = link
        self.strong = strong
        self.emphasis = emphasis
        self.strikethrough = strikethrough
        self.underline = underline
        self.superscript = superscript
        self.subscript = subscriptStyle
        self.highlight = highlight
        self.spoiler = spoiler
        self.code = code
        self.image = image
        self.inlineImage = inlineImage
        self.thematicBreak = thematicBreak
        self.codeBlock = codeBlock
        self.blockquote = blockquote
        self.list = list
        self.taskList = taskList
        self.table = table
    }

    public mutating func merge(_ other: MarkdownStyleConfiguration) {
        paragraph.merge(other.paragraph)
        heading1.merge(other.heading1)
        heading2.merge(other.heading2)
        heading3.merge(other.heading3)
        heading4.merge(other.heading4)
        heading5.merge(other.heading5)
        heading6.merge(other.heading6)
        link.merge(other.link)
        strong.merge(other.strong)
        emphasis.merge(other.emphasis)
        strikethrough.merge(other.strikethrough)
        underline.merge(other.underline)
        superscript.merge(other.superscript)
        self.subscript.merge(other.subscript)
        highlight.merge(other.highlight)
        spoiler.merge(other.spoiler)
        code.merge(other.code)
        image.merge(other.image)
        inlineImage.merge(other.inlineImage)
        thematicBreak.merge(other.thematicBreak)
        codeBlock.merge(other.codeBlock)
        blockquote.merge(other.blockquote)
        list.merge(other.list)
        taskList.merge(other.taskList)
        table.merge(other.table)
        pluginStyles.merge(other.pluginStyles)
    }

    public func headingStyle(for level: Int) -> ElementStyle {
        self[keyPath: Self.headingStylePath(for: level)]
    }

    static func headingStylePath(for level: Int) -> KeyPath<MarkdownStyleConfiguration, ElementStyle> {
        switch level {
        case 2: return \.heading2
        case 3: return \.heading3
        case 4: return \.heading4
        case 5: return \.heading5
        case 6: return \.heading6
        default: return \.heading1
        }
    }

    /// The body font at the text size the styles were resolved for. Text that the theme gives
    /// no font draws in it, so its size matches the line heights the renderer scales.
    package var bodyFont: UIFont {
        UIFont.preferredFont(forTextStyle: .body, at: preferredContentSizeCategory)
    }

    public mutating func setHeadingStyle(_ style: ElementStyle, for level: Int) {
        switch level {
        case 1: heading1 = style
        case 2: heading2 = style
        case 3: heading3 = style
        case 4: heading4 = style
        case 5: heading5 = style
        case 6: heading6 = style
        default: heading1 = style
        }
    }

}

/// The styles that one theme resolves at the default text size, beside the styles it resolves at
/// another size. The renderer takes an element's default-size font and line height from
/// `standard`. If the element's font or line height no longer matches `resolved`, a later change
/// replaced it, and the renderer uses the current one.
package final class StandardSizeStyles: Equatable, Sendable {
    package let standard: MarkdownStyleConfiguration
    package let resolved: MarkdownStyleConfiguration

    init(standard: MarkdownStyleConfiguration, resolved: MarkdownStyleConfiguration) {
        self.standard = standard
        self.resolved = resolved
    }

    package static func == (lhs: StandardSizeStyles, rhs: StandardSizeStyles) -> Bool {
        lhs === rhs || (lhs.standard == rhs.standard && lhs.resolved == rhs.resolved)
    }
}
