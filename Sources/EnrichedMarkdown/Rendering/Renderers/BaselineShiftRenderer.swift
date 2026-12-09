import UIKit

/// Renders superscript (`^text^`) and subscript (`~text~`) spans by shrinking
/// the font and shifting the baseline relative to the surrounding text size.
///
/// The tree walk only marks the affected ranges. `applyShifts(to:context:config:)` scales the
/// fonts and shifts the baselines once the whole string is built, so each shift starts from the
/// final font of its run. Strong text, for example, sets its bold font after its children render.
final class BaselineShiftRenderer: NodeRenderer {
    static let defaultFontScale: CGFloat = 0.75
    static let defaultSuperscriptBaselineOffsetScale: CGFloat = 0.35
    static let defaultSubscriptBaselineOffsetScale: CGFloat = 0.20

    private unowned let factory: RendererFactory
    private let attributeKey: NSAttributedString.Key

    init(factory: RendererFactory, attributeKey: NSAttributedString.Key) {
        self.factory = factory
        self.attributeKey = attributeKey
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let start = output.length
        factory.renderChildren(of: node, into: output, context: context)

        let range = RenderContext.rangeForRenderedContent(in: output, start: start)
        guard range.length > 0 else { return }

        output.addAttribute(attributeKey, value: true, range: range)
        context.hasBaselineShifts = true
    }

    /// Call exactly once per assembled attributed string, after all block
    /// styling (line heights, margins) is in place. A no-op unless `context`
    /// rendered a superscript or subscript, so most documents skip the two
    /// full attribute walks.
    static func applyShifts(
        to output: NSMutableAttributedString,
        context: RenderContext,
        config: MarkdownStyleConfiguration
    ) {
        guard context.hasBaselineShifts else { return }
        applyShift(
            to: output,
            key: MarkdownAttribute.superscript,
            fontScale: config.superscript.fontScale ?? defaultFontScale,
            baselineOffsetScale: config.superscript.baselineOffsetScale
                ?? defaultSuperscriptBaselineOffsetScale
        )
        applyShift(
            to: output,
            key: MarkdownAttribute.subscript,
            fontScale: config.subscript.fontScale ?? defaultFontScale,
            baselineOffsetScale: -(config.subscript.baselineOffsetScale
                ?? defaultSubscriptBaselineOffsetScale)
        )
    }

    /// Spaces in a span shrink with it but keep their baseline. A line that wraps inside a
    /// raised span then still holds a glyph at the baseline. TextKit 2 shortens a line by up to
    /// its descent when every glyph on it is raised, so such lines were closer together than in
    /// TextKit 1 (iOS 26.5, 2026-12-09).
    private static func applyShift(
        to output: NSMutableAttributedString,
        key: NSAttributedString.Key,
        fontScale: CGFloat,
        baselineOffsetScale: CGFloat
    ) {
        let fullRange = NSRange(location: 0, length: output.length)
        output.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
            guard MarkdownAttributeValue.boolValue(from: attributes[key]),
                  let font = attributes[.font] as? UIFont
            else { return }

            output.addAttribute(.font, value: font.withSize(font.pointSize * fontScale), range: range)

            let currentOffset = (attributes[.baselineOffset] as? NSNumber)?.doubleValue ?? 0
            output.addAttribute(
                .baselineOffset,
                value: currentOffset + font.pointSize * baselineOffsetScale,
                range: range
            )
            guard baselineOffsetScale > 0 else { return }
            var location = range.location
            while location < NSMaxRange(range) {
                let space = output.mutableString.rangeOfCharacter(
                    from: .whitespaces,
                    options: [],
                    range: NSRange(location: location, length: NSMaxRange(range) - location)
                )
                guard space.location != NSNotFound else { break }
                output.addAttribute(.baselineOffset, value: currentOffset, range: space)
                location = NSMaxRange(space)
            }
        }
    }
}
