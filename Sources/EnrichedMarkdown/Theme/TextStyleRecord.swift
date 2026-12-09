import UIKit

/// The text properties every block or inline style record shares, so a
/// `MarkdownThemeElement` writes them with one generic `applyTextStyle`.
package protocol TextStyleRecord {
    var font: UIFont? { get set }
    var foregroundColor: UIColor? { get set }
    var marginTop: CGFloat? { get set }
    var marginBottom: CGFloat? { get set }
    var lineHeight: CGFloat? { get set }
    var scalesLineHeightWithFont: Bool { get set }
    /// The font that the theme gave at the default text size. It is nil if the configuration
    /// resolved at that size or the font changed after it resolved.
    var fontAtDefaultSize: DefaultSizeValue<UIFont>? { get set }
    /// The line height that the theme gave at the default text size. It is nil if the
    /// configuration resolved at that size or the line height changed after it resolved.
    var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>? { get set }
}

extension TextStyleRecord {
    /// Takes the font and line height that `other` sets, with the font the theme gave at the
    /// default text size and whether the line height scales.
    mutating func mergeScaledText(from other: Self) {
        if let font = other.font {
            self.font = font
            fontAtDefaultSize = other.fontAtDefaultSize
        }
        if let lineHeight = other.lineHeight {
            self.lineHeight = lineHeight
            lineHeightAtDefaultSize = other.lineHeightAtDefaultSize
            scalesLineHeightWithFont = other.scalesLineHeightWithFont
        }
    }

    /// Keeps the font and line height of `standard`, the same style resolved at the default
    /// text size.
    mutating func recordDefaultSize(from standard: Self) {
        fontAtDefaultSize = DefaultSizeValue(standard.font)
        lineHeightAtDefaultSize = DefaultSizeValue(standard.lineHeight)
    }

    /// Sets the font back to the one the theme gave at the default text size, even if it is the
    /// font the style has now. If the style keeps no such font because its font changed after
    /// the theme resolved at `category`, a text style's font stands in at the default size.
    mutating func useFontAtDefaultSize(from category: UIContentSizeCategory) {
        if let record = fontAtDefaultSize {
            font = record.value
        } else {
            font = font?.atDefaultTextSize(from: category)
        }
    }
}

/// A record whose renderer honors a paragraph alignment.
package protocol AlignableTextStyleRecord: TextStyleRecord {
    var textAlignment: NSTextAlignment? { get set }
}

extension ElementStyle: AlignableTextStyleRecord {}
extension CodeBlockStyle: AlignableTextStyleRecord {}
extension BlockquoteStyle: TextStyleRecord {}
extension ListStyle: TextStyleRecord {}
extension TableStyle: TextStyleRecord {}
