import UIKit

/// A theme's line height for a block, with what it takes to grow with Dynamic Type.
///
/// The value is the distance from one baseline to the next at the default text size. If the
/// font of a line grows with Dynamic Type, the distance grows by the same factor. A font grows
/// with Dynamic Type if it has the size of its text style at the theme's text size. The block's
/// style record keeps the text style its font was made from, because a monospaced font does
/// not report it. On iOS 27.2 it reports a font usage in its place. Other fonts report their
/// own text style. A font of any other size stays as it is.
struct ThemeLineHeight: Equatable {
    var value: CGFloat
    /// The font of the block's style.
    var styleFont: UIFont?
    /// The text style that the theme made `styleFont` from.
    var textStyle: UIFont.TextStyle?
    /// The text size that the theme made its fonts for.
    var contentSizeCategory: UIContentSizeCategory

    init(_ value: CGFloat, styleFont: UIFont?, textStyle: UIFont.TextStyle?, contentSizeCategory: UIContentSizeCategory) {
        self.value = value
        self.styleFont = styleFont
        self.textStyle = textStyle
        self.contentSizeCategory = contentSizeCategory
    }

    /// The line height of `style`, or nil if it sets none.
    init?(_ style: some TextStyleRecord, in config: MarkdownStyleConfiguration) {
        guard let value = style.lineHeight, value > 0 else { return nil }
        self.init(
            value,
            styleFont: style.font,
            textStyle: style.textStyle,
            contentSizeCategory: config.preferredContentSizeCategory
        )
    }

    /// The distance between lines whose font is `font`.
    func value(for font: UIFont) -> CGFloat {
        let reportedStyle = (font.fontDescriptor.object(forKey: .textStyle) as? String).map(UIFont.TextStyle.init(rawValue:))
        guard let style = (font == styleFont ? textStyle : nil) ?? reportedStyle else { return value }
        let size = UIFont.preferredFont(forTextStyle: style, at: contentSizeCategory).pointSize
        let standard = UIFont.preferredFont(forTextStyle: style, at: .large).pointSize
        guard standard > 0, abs(font.pointSize - size) < 0.01 else { return value }
        return value * (size / standard)
    }
}
