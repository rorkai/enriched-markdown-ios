import UIKit

/// The text properties every block or inline style record shares, so a
/// `MarkdownThemeElement` writes them with one generic `applyTextStyle`.
package protocol TextStyleRecord {
    var font: UIFont? { get set }
    var foregroundColor: UIColor? { get set }
    var marginTop: CGFloat? { get set }
    var marginBottom: CGFloat? { get set }
    var lineHeight: CGFloat? { get set }
    /// The font that the theme gave at the default text size. It is nil if the configuration
    /// resolved at that size or the font changed after it resolved.
    var fontAtDefaultSize: DefaultSizeValue<UIFont>? { get set }
    /// The line height that the theme's `lineHeight(_:)` gave at the default text size. It is nil
    /// if the line height holds at the size the configuration resolved for.
    var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>? { get set }
}

extension TextStyleRecord {
    /// Takes the font and line height that `other` sets, with what the theme gave them at the
    /// default text size.
    mutating func mergeScaledText(from other: Self) {
        if let font = other.font {
            self.font = font
            fontAtDefaultSize = other.fontAtDefaultSize
        }
        if let lineHeight = other.lineHeight {
            self.lineHeight = lineHeight
            lineHeightAtDefaultSize = other.lineHeightAtDefaultSize
        }
    }

    /// Keeps the font and line height of `standard`, the same style resolved at the default text
    /// size. A line height counts as one for the default size only if the theme's
    /// `lineHeight(_:)` gave it at both sizes.
    mutating func recordDefaultSize(from standard: Self) {
        fontAtDefaultSize = DefaultSizeValue(standard.font)
        if lineHeightAtDefaultSize != nil {
            lineHeightAtDefaultSize = standard.lineHeightAtDefaultSize
        }
    }

    /// Sets the font back to the one the theme gave at the default text size, if the style keeps it.
    mutating func useFontAtDefaultSize() {
        if let record = fontAtDefaultSize {
            font = record.value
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
