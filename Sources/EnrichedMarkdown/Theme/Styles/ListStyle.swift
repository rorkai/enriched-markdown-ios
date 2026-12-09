import UIKit

public struct ListStyle: Equatable, Sendable {
    public var font: UIFont? {
        didSet { fontAtDefaultSize = nil }
    }
    public var foregroundColor: UIColor?
    public var marginTop: CGFloat?
    public var marginBottom: CGFloat?
    /// The distance from one baseline to the next. A value from the theme's `lineHeight(_:)`
    /// holds at the default text size, and the lines grow with their font under Dynamic Type.
    /// If theme code sets the value here directly, or you set it on a resolved configuration, it
    /// holds at the text size that the configuration resolved for.
    public var lineHeight: CGFloat? {
        didSet { lineHeightAtDefaultSize = nil }
    }
    public var marginLeading: CGFloat?
    public var gapWidth: CGFloat?
    public var bulletColor: UIColor?
    public var bulletSize: CGFloat?
    public var markerMinWidth: CGFloat?
    public var markerColor: UIColor?

    package var fontAtDefaultSize: DefaultSizeValue<UIFont>?
    package var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>?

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
        mergeScaledText(from: other)
        foregroundColor = other.foregroundColor ?? foregroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        marginLeading = other.marginLeading ?? marginLeading
        gapWidth = other.gapWidth ?? gapWidth
        bulletColor = other.bulletColor ?? bulletColor
        bulletSize = other.bulletSize ?? bulletSize
        markerMinWidth = other.markerMinWidth ?? markerMinWidth
        markerColor = other.markerColor ?? markerColor
    }
}
