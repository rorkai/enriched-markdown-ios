import UIKit

public struct CodeBlockStyle: Equatable, Sendable {
    public var font: UIFont? {
        didSet { fontAtDefaultSize = nil }
    }
    public var foregroundColor: UIColor?
    public var backgroundColor: UIColor?
    public var marginTop: CGFloat?
    public var marginBottom: CGFloat?
    /// The distance from one baseline to the next at the default text size. The renderer keeps
    /// it as a multiple of the font's height, so the lines grow with the font under Dynamic Type.
    public var lineHeight: CGFloat? {
        didSet { lineHeightAtDefaultSize = nil }
    }
    /// Whether the renderer scales `lineHeight` with the font. If your theme gives a different
    /// line height at the default text size, the renderer takes the value as already scaled and
    /// uses it as it is. Set this to false to use the value as it is at every size.
    public var scalesLineHeightWithFont = true
    public var padding: CGFloat?
    public var borderColor: UIColor?
    public var cornerRadius: CGFloat?
    public var borderWidth: CGFloat?
    /// Code blocks always lay out left-to-right; nil aligns to the left.
    public var textAlignment: NSTextAlignment?
    /// The scrollable panel's label and copy button; nil derives them from `foregroundColor`.
    public var headerForegroundColor: UIColor?

    package var fontAtDefaultSize: DefaultSizeValue<UIFont>?
    package var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>?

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
        mergeScaledText(from: other)
        foregroundColor = other.foregroundColor ?? foregroundColor
        backgroundColor = other.backgroundColor ?? backgroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        padding = other.padding ?? padding
        borderColor = other.borderColor ?? borderColor
        cornerRadius = other.cornerRadius ?? cornerRadius
        borderWidth = other.borderWidth ?? borderWidth
        textAlignment = other.textAlignment ?? textAlignment
        headerForegroundColor = other.headerForegroundColor ?? headerForegroundColor
    }
}
