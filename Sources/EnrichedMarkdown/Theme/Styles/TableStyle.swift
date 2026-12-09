import SwiftUI
import UIKit

public enum TableAlignment: String, Equatable, Sendable {
    case leading
    case center
    case trailing

    /// nil for alignments a table cannot take (`.listRowSeparatorLeading`, custom ones).
    public init?(_ alignment: HorizontalAlignment) {
        switch alignment {
        case .leading: self = .leading
        case .center: self = .center
        case .trailing: self = .trailing
        default: return nil
        }
    }
}

public struct TableStyle: Equatable, Sendable {
    public var font: UIFont? {
        didSet { fontAtDefaultSize = nil }
    }
    public var foregroundColor: UIColor?
    /// The distance from one baseline to the next at the default text size, before the font's
    /// leading. A cell adds the leading below each line, so `lineHeight(20)` sets the default
    /// 14 pt lines 21.41 pt apart. The renderer keeps the value as a multiple of the font's
    /// height, so the lines grow with the font under Dynamic Type, and no line is set closer than
    /// its font's height.
    public var lineHeight: CGFloat? {
        didSet { lineHeightAtDefaultSize = nil }
    }
    /// Whether the renderer scales `lineHeight` with the font. If your theme gives a different
    /// line height at the default text size, the renderer takes the value as already scaled and
    /// uses it as it is. Set this to false to use the value as it is at every size.
    public var scalesLineHeightWithFont = true
    public var headerFont: UIFont? {
        didSet { headerFontAtDefaultSize = nil }
    }
    public var headerTextColor: UIColor?
    public var headerBackgroundColor: UIColor?
    public var rowEvenBackgroundColor: UIColor?
    public var rowOddBackgroundColor: UIColor?
    public var borderColor: UIColor?
    public var borderWidth: CGFloat?
    public var cornerRadius: CGFloat?
    public var cellPaddingHorizontal: CGFloat?
    public var cellPaddingVertical: CGFloat?
    public var marginTop: CGFloat?
    public var marginBottom: CGFloat?
    public var alignment: TableAlignment?

    package var fontAtDefaultSize: DefaultSizeValue<UIFont>?
    package var lineHeightAtDefaultSize: DefaultSizeValue<CGFloat>?
    /// The header font that the theme gave at the default text size, kept like `fontAtDefaultSize`.
    package var headerFontAtDefaultSize: DefaultSizeValue<UIFont>?

    public init(
        font: UIFont? = nil,
        foregroundColor: UIColor? = nil,
        lineHeight: CGFloat? = nil,
        headerFont: UIFont? = nil,
        headerTextColor: UIColor? = nil,
        headerBackgroundColor: UIColor? = nil,
        rowEvenBackgroundColor: UIColor? = nil,
        rowOddBackgroundColor: UIColor? = nil,
        borderColor: UIColor? = nil,
        borderWidth: CGFloat? = nil,
        cornerRadius: CGFloat? = nil,
        cellPaddingHorizontal: CGFloat? = nil,
        cellPaddingVertical: CGFloat? = nil,
        marginTop: CGFloat? = nil,
        marginBottom: CGFloat? = nil,
        alignment: TableAlignment? = nil
    ) {
        self.font = font
        self.foregroundColor = foregroundColor
        self.lineHeight = lineHeight
        self.headerFont = headerFont
        self.headerTextColor = headerTextColor
        self.headerBackgroundColor = headerBackgroundColor
        self.rowEvenBackgroundColor = rowEvenBackgroundColor
        self.rowOddBackgroundColor = rowOddBackgroundColor
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.cornerRadius = cornerRadius
        self.cellPaddingHorizontal = cellPaddingHorizontal
        self.cellPaddingVertical = cellPaddingVertical
        self.marginTop = marginTop
        self.marginBottom = marginBottom
        self.alignment = alignment
    }

    public mutating func merge(_ other: TableStyle) {
        mergeScaledText(from: other)
        foregroundColor = other.foregroundColor ?? foregroundColor
        if let headerFont = other.headerFont {
            self.headerFont = headerFont
            headerFontAtDefaultSize = other.headerFontAtDefaultSize
        }
        headerTextColor = other.headerTextColor ?? headerTextColor
        headerBackgroundColor = other.headerBackgroundColor ?? headerBackgroundColor
        rowEvenBackgroundColor = other.rowEvenBackgroundColor ?? rowEvenBackgroundColor
        rowOddBackgroundColor = other.rowOddBackgroundColor ?? rowOddBackgroundColor
        borderColor = other.borderColor ?? borderColor
        borderWidth = other.borderWidth ?? borderWidth
        cornerRadius = other.cornerRadius ?? cornerRadius
        cellPaddingHorizontal = other.cellPaddingHorizontal ?? cellPaddingHorizontal
        cellPaddingVertical = other.cellPaddingVertical ?? cellPaddingVertical
        marginTop = other.marginTop ?? marginTop
        marginBottom = other.marginBottom ?? marginBottom
        alignment = other.alignment ?? alignment
    }
}
