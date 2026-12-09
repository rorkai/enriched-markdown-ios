import UIKit

public struct ElementStyle: Equatable, Sendable {
    public var font: UIFont?
    /// The text style that `font` grows with under Dynamic Type, if the theme made the font
    /// from one. A monospaced font made from a text style does not keep the text style itself.
    package var textStyle: UIFont.TextStyle?
    public var foregroundColor: UIColor?
    public var backgroundColor: UIColor?
    public var marginTop: CGFloat?
    public var marginBottom: CGFloat?
    /// The distance from one baseline to the next at the default text size. If the font grows
    /// with Dynamic Type, the lines grow by the same factor.
    public var lineHeight: CGFloat?
    public var textAlignment: NSTextAlignment?
    public var underline: Bool?

    public init(
        font: UIFont? = nil,
        foregroundColor: UIColor? = nil,
        backgroundColor: UIColor? = nil,
        marginTop: CGFloat? = nil,
        marginBottom: CGFloat? = nil,
        lineHeight: CGFloat? = nil,
        textAlignment: NSTextAlignment? = nil,
        underline: Bool? = nil
    ) {
        self.font = font
        self.foregroundColor = foregroundColor
        self.backgroundColor = backgroundColor
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.lineHeight = lineHeight
        self.textAlignment = textAlignment
        self.underline = underline
    }

    public mutating func merge(_ other: ElementStyle) {
        if let font = other.font {
            self.font = font
            textStyle = other.textStyle
        }
        foregroundColor = other.foregroundColor ?? foregroundColor
        backgroundColor = other.backgroundColor ?? backgroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        lineHeight = other.lineHeight ?? lineHeight
        textAlignment = other.textAlignment ?? textAlignment
        underline = other.underline ?? underline
    }
}
