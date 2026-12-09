import UIKit

public struct CodeBlockStyle: Equatable, Sendable {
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
    public var padding: CGFloat?
    public var borderColor: UIColor?
    public var cornerRadius: CGFloat?
    public var borderWidth: CGFloat?
    /// Code blocks always lay out left-to-right; nil aligns to the left.
    public var textAlignment: NSTextAlignment?
    /// The scrollable panel's label and copy button; nil derives them from `foregroundColor`.
    public var headerForegroundColor: UIColor?

    public init(
        font: UIFont? = nil,
        foregroundColor: UIColor? = nil,
        backgroundColor: UIColor? = nil,
        marginTop: CGFloat? = nil,
        marginBottom: CGFloat? = nil,
        lineHeight: CGFloat? = nil,
        padding: CGFloat? = nil,
        borderColor: UIColor? = nil,
        cornerRadius: CGFloat? = nil,
        borderWidth: CGFloat? = nil,
        textAlignment: NSTextAlignment? = nil,
        headerForegroundColor: UIColor? = nil
    ) {
        self.font = font
        self.foregroundColor = foregroundColor
        self.backgroundColor = backgroundColor
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.lineHeight = lineHeight
        self.padding = padding
        self.borderColor = borderColor
        self.cornerRadius = cornerRadius
        self.borderWidth = borderWidth
        self.textAlignment = textAlignment
        self.headerForegroundColor = headerForegroundColor
    }

    public mutating func merge(_ other: CodeBlockStyle) {
        if let font = other.font {
            self.font = font
            textStyle = other.textStyle
        }
        foregroundColor = other.foregroundColor ?? foregroundColor
        backgroundColor = other.backgroundColor ?? backgroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        lineHeight = other.lineHeight ?? lineHeight
        padding = other.padding ?? padding
        borderColor = other.borderColor ?? borderColor
        cornerRadius = other.cornerRadius ?? cornerRadius
        borderWidth = other.borderWidth ?? borderWidth
        textAlignment = other.textAlignment ?? textAlignment
        headerForegroundColor = other.headerForegroundColor ?? headerForegroundColor
    }
}
