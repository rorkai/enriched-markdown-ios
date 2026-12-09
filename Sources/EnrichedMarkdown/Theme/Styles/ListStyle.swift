import UIKit

public struct ListStyle: Equatable, Sendable {
    public var font: UIFont?
    /// The text style that `font` grows with under Dynamic Type, if the theme made the font
    /// from one. A monospaced font made from a text style does not keep the text style itself.
    package var textStyle: UIFont.TextStyle?
    public var foregroundColor: UIColor?
    public var marginTop: CGFloat?
    public var marginBottom: CGFloat?
    /// The distance from one baseline to the next at the default text size. If the font grows
    /// with Dynamic Type, the lines grow by the same factor.
    public var lineHeight: CGFloat?
    public var marginLeading: CGFloat?
    public var gapWidth: CGFloat?
    public var bulletColor: UIColor?
    public var bulletSize: CGFloat?
    public var markerMinWidth: CGFloat?
    public var markerColor: UIColor?

    public init(
        font: UIFont? = nil,
        foregroundColor: UIColor? = nil,
        marginTop: CGFloat? = nil,
        marginBottom: CGFloat? = nil,
        lineHeight: CGFloat? = nil,
        marginLeading: CGFloat? = nil,
        gapWidth: CGFloat? = nil,
        bulletColor: UIColor? = nil,
        bulletSize: CGFloat? = nil,
        markerMinWidth: CGFloat? = nil,
        markerColor: UIColor? = nil
    ) {
        self.font = font
        self.foregroundColor = foregroundColor
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.lineHeight = lineHeight
        self.marginLeading = marginLeading
        self.gapWidth = gapWidth
        self.bulletColor = bulletColor
        self.bulletSize = bulletSize
        self.markerMinWidth = markerMinWidth
        self.markerColor = markerColor
    }

    public mutating func merge(_ other: ListStyle) {
        if let font = other.font {
            self.font = font
            textStyle = other.textStyle
        }
        foregroundColor = other.foregroundColor ?? foregroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        lineHeight = other.lineHeight ?? lineHeight
        marginLeading = other.marginLeading ?? marginLeading
        gapWidth = other.gapWidth ?? gapWidth
        bulletColor = other.bulletColor ?? bulletColor
        bulletSize = other.bulletSize ?? bulletSize
        markerMinWidth = other.markerMinWidth ?? markerMinWidth
        markerColor = other.markerColor ?? markerColor
    }
}
