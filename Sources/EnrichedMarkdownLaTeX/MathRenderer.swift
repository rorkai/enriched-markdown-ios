import EnrichedMarkdown
import UIKit

/// Renders math nodes as baseline-aligned image attachments: inline math at
/// the surrounding font size, root-level display math as a `MathBlock`
/// panel; unset style values inherit from the surrounding text. Typeset
/// failures fall back to the delimited source text.
final class MathRenderer: NodeRenderer {
    typealias Typeset = (
        _ latex: String,
        _ displayMode: Bool,
        _ fontSize: CGFloat,
        _ color: UIColor
    ) -> MathTypesetResult?

    private let typeset: Typeset
    private let blockStyle: MathBlockStyle
    private let inlineStyle: InlineMathStyle
    private let panel: MathPanelStyle
    /// Produces the attachment's VoiceOver label from the source.
    private let accessibilityLabel: (String) -> String
    /// The traits the formula's color resolves against before it is
    /// rasterized, since a rasterized formula cannot follow the appearance.
    private let traitCollection: UITraitCollection

    init(
        typeset: @escaping Typeset,
        blockStyle: MathBlockStyle,
        inlineStyle: InlineMathStyle,
        accessibilityLabel: @escaping (String) -> String,
        traitCollection: UITraitCollection
    ) {
        self.typeset = typeset
        self.blockStyle = blockStyle
        self.inlineStyle = inlineStyle
        self.panel = MathPanelStyle(
            backgroundColor: blockStyle.backgroundColor,
            padding: blockStyle.padding ?? 0,
            textAlignment: blockStyle.textAlignment ?? .natural
        )
        self.accessibilityLabel = accessibilityLabel
        self.traitCollection = traitCollection
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let latex = node.flattenedText()
        guard !latex.isEmpty else { return }

        let isDisplay = node.type == .latexMathDisplay
        let isBlock = context.rendersPluginBlock
        var attributes = context.getTextAttributes()
        let font = attributes[.font] as? UIFont ?? UIFont.preferredFont(forTextStyle: .body)
        let fontSize = (isBlock ? blockStyle.fontSize : nil) ?? font.pointSize
        let color = (isBlock ? blockStyle.foregroundColor : inlineStyle.foregroundColor)
            ?? attributes[.foregroundColor] as? UIColor ?? UIColor.label

        guard let result = typeset(latex, isDisplay, fontSize, color.resolvedColor(with: traitCollection)) else {
            let delimiter = MathAttachment.delimiter(isDisplay: isDisplay)
            attributes[.font] = font.withSize(fontSize)
            attributes[.foregroundColor] = color
            output.append(NSAttributedString(string: delimiter + latex + delimiter, attributes: attributes))
            return
        }

        attributes[.attachment] = MathAttachment(
            latex: latex,
            isDisplay: isDisplay,
            result: result,
            panel: isBlock ? panel : nil,
            accessibilityLabel: accessibilityLabel(latex)
        )
        context.append("\u{FFFC}", attributes: attributes, of: node, to: output)
    }

    /// Synchronous and thread-safe, so it runs on the render queue; layouts and
    /// rasters are cached because every re-render (each streamed token) would
    /// otherwise repeat the FFI parse and redraw every formula.
    static func raTeXTypeset(
        _ latex: String,
        displayMode: Bool,
        fontSize: CGFloat,
        color: UIColor
    ) -> MathTypesetResult? {
        // One-time font registration, kept off the main thread's first draw.
        _ = RaTeXFontLoader.ensureLoaded()
        let color = colorInEngineRange(color)
        guard let displayList = displayList(for: latex, displayMode: displayMode, color: color) else {
            return nil
        }

        let renderer = RaTeXRenderer(displayList: displayList, fontSize: fontSize)
        var result = MathTypesetResult(
            width: renderer.width,
            ascent: renderer.height,
            descent: renderer.depth
        ) { context in
            renderer.draw(in: context)
        }
        result.image = raster(for: result, key: "\(fontSize)|\(layoutKey(latex, displayMode: displayMode, color: color))")
        return result
    }

    private static let displayListCache: NSCache<NSString, DisplayListBox> = {
        let cache = NSCache<NSString, DisplayListBox>()
        cache.countLimit = 200
        return cache
    }()

    private static let rasterCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    private static func raster(for result: MathTypesetResult, key: String) -> UIImage? {
        if let cached = rasterCache.object(forKey: key as NSString) {
            return cached
        }
        guard let image = result.rasterize(), let cgImage = image.cgImage else { return nil }
        rasterCache.setObject(image, forKey: key as NSString, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }

    /// The layout is font-size independent (em units) but bakes in the
    /// color, so the color joins the key.
    private static func layoutKey(_ latex: String, displayMode: Bool, color: UIColor) -> String {
        let colorKey = color.cgColor.components?.map { "\($0)" }.joined(separator: ",") ?? "?"
        return "\(displayMode)|\(colorKey)|\(latex)"
    }

    private static func displayList(for latex: String, displayMode: Bool, color: UIColor) -> DisplayList? {
        let key = layoutKey(latex, displayMode: displayMode, color: color) as NSString
        if let cached = displayListCache.object(forKey: key) {
            return cached.displayList
        }

        guard let displayList = try? RaTeXEngine.shared.parse(latex, displayMode: displayMode, color: color) else {
            return nil
        }
        displayListCache.setObject(DisplayListBox(displayList), forKey: key)
        return displayList
    }

    /// The engine rejects a formula whose color has an sRGB component outside
    /// 0...1. UIKit reports the white of `UIColor.label` in dark mode as
    /// 1.0000001, and wide-gamut colors lie further outside, so each component
    /// is limited to that range. The cache keys need this color too, because
    /// they compare components without a color space.
    private static func colorInEngineRange(_ color: UIColor) -> UIColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
        func limited(_ component: CGFloat) -> CGFloat { min(max(component, 0), 1) }
        return UIColor(red: limited(red), green: limited(green), blue: limited(blue), alpha: limited(alpha))
    }
}

private final class DisplayListBox {
    let displayList: DisplayList

    init(_ displayList: DisplayList) {
        self.displayList = displayList
    }
}
