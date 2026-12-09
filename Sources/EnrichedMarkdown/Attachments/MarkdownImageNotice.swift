import UIKit

/// The notice a resolver shows in place of an image: an image-off symbol and
/// the resolver's text in a dashed frame, drawn in the colors and text size
/// the document rendered with.
struct MarkdownImageNotice {
    let text: String
    let traits: UITraitCollection
    /// Whether the notice sits in a line of text, where it keeps the inline
    /// image's height and takes less padding.
    let isInline: Bool

    /// The first symbol the system has: `photo.slash` arrived in iOS 27 and
    /// `photo.badge.exclamationmark` in iOS 18.
    private static let symbolNames = ["photo.slash", "photo.badge.exclamationmark", "photo"]
    private static let cornerRadius: CGFloat = 8
    private static let spacing: CGFloat = 8

    private var padding: UIEdgeInsets {
        isInline ? UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6) : UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    }

    private var font: UIFont {
        UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
    }

    private var color: UIColor {
        UIColor.secondaryLabel.resolvedColor(with: traits)
    }

    private var symbol: UIImage? {
        let configuration = UIImage.SymbolConfiguration(font: font)
        return Self.symbolNames.lazy
            .compactMap { UIImage(systemName: $0, withConfiguration: configuration) }
            .first?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    /// The notice's size, no wider than `maxWidth`, and `height` tall when
    /// given.
    func size(maxWidth: CGFloat, height: CGFloat?) -> CGSize {
        let font = font
        let symbolSize = symbol?.size ?? .zero
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let width = padding.left + symbolSize.width + Self.spacing + textWidth + padding.right
        let fittedHeight = padding.top + max(ceil(font.lineHeight), ceil(symbolSize.height)) + padding.bottom
        return CGSize(width: min(ceil(width), maxWidth), height: height ?? fittedHeight)
    }

    func image(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = UIScreen.main.scale
        let font = font
        let color = color
        let symbol = symbol
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let frame = UIBezierPath(
                roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5),
                cornerRadius: min(Self.cornerRadius, size.height / 2)
            )
            frame.lineWidth = 1
            frame.setLineDash([4, 3], count: 2, phase: 0)
            UIColor.separator.resolvedColor(with: traits).setStroke()
            frame.stroke()

            var textStart = padding.left
            if let symbol {
                symbol.draw(at: CGPoint(x: textStart, y: (size.height - symbol.size.height) / 2))
                textStart += symbol.size.width + Self.spacing
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let textHeight = ceil(font.lineHeight)
            (text as NSString).draw(
                in: CGRect(
                    x: textStart,
                    y: (size.height - textHeight) / 2,
                    width: max(0, size.width - textStart - padding.right),
                    height: textHeight
                ),
                withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            )
        }
    }
}
