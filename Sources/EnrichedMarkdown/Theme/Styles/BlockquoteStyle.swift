import UIKit

public struct BlockquoteStyle: Equatable, Sendable {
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
    public var borderColor: UIColor?
    public var borderWidth: CGFloat?
    public var gapWidth: CGFloat?
    /// Per-type colors for `> [!NOTE]`-style alerts (`MarkdownParsingOptions(admonitions: true)`).
    public var admonitions: [AdmonitionType: AdmonitionStyle]

    package var fontAtDefaultSize: DefaultSizeValue<UIFont>?
    package var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>?

    public init(
        font: UIFont? = nil,
        foregroundColor: UIColor? = nil,
        backgroundColor: UIColor? = nil,
        marginTop: CGFloat? = nil,
        marginBottom: CGFloat? = nil,
        lineHeight: CGFloat? = nil,
        borderColor: UIColor? = nil,
        borderWidth: CGFloat? = nil,
        gapWidth: CGFloat? = nil,
        admonitions: [AdmonitionType: AdmonitionStyle] = [:]
    ) {
        self.font = font
        self.foregroundColor = foregroundColor
        self.backgroundColor = backgroundColor
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.lineHeight = lineHeight
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.gapWidth = gapWidth
        self.admonitions = admonitions
    }

    public mutating func merge(_ other: BlockquoteStyle) {
        mergeScaledText(from: other)
        foregroundColor = other.foregroundColor ?? foregroundColor
        backgroundColor = other.backgroundColor ?? backgroundColor
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        borderColor = other.borderColor ?? borderColor
        borderWidth = other.borderWidth ?? borderWidth
        gapWidth = other.gapWidth ?? gapWidth
        for (type, style) in other.admonitions {
            admonitions[type, default: AdmonitionStyle()].merge(style)
        }
    }

    var resolvedBorderColor: UIColor {
        borderColor ?? BlockDecorationConfig.defaultBlockquoteBorderColor
    }

    func admonitionTint(for type: AdmonitionType) -> UIColor {
        admonitions[type]?.color ?? resolvedBorderColor
    }
}
