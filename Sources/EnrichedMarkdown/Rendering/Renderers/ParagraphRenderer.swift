import UIKit

final class ParagraphRenderer: NodeRenderer {
    private unowned let factory: RendererFactory
    private let config: MarkdownStyleConfiguration
    private lazy var lineHeight = config.themeLineHeight(of: \.paragraph)
    private lazy var fonts = config.paragraphFonts
    /// The layout for the block fonts of the last paragraph, because most paragraphs of a
    /// render share their block's fonts.
    private var lastLayout: (fonts: BlockFonts, layout: LineHeightLayout?)?

    init(factory: RendererFactory, config: MarkdownStyleConfiguration) {
        self.factory = factory
        self.config = config
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let isTopLevel = context.currentBlockType == .none
        let paragraphStyle = config.paragraph

        if isTopLevel {
            let color = paragraphStyle.foregroundColor ?? UIColor.label
            context.setBlockStyle(fonts: fonts, color: color)
        }
        let blockFonts = context.getBlockStyle()?.fonts ?? fonts

        let start = output.length
        let shouldApplyMargin = context.currentBlockType == .none || context.currentBlockType == .paragraph
        let isBlockImage = node.children.count == 1 && node.children[0].type == .image
        let overrides = isBlockImage
            ? BlockMargins(marginTop: config.image.marginTop, marginBottom: config.image.marginBottom)
            : context.pluginBlockMargins ?? BlockMargins()
        let marginTop = overrides.marginTop ?? paragraphStyle.marginTop ?? 0
        let marginBottom = overrides.marginBottom ?? paragraphStyle.marginBottom
        var contentStart = start

        if shouldApplyMargin, start == 0, marginTop > 0 {
            let offset = ParagraphStyleHelpers.applyBlockSpacingBefore(
                to: output,
                at: 0,
                marginTop: marginTop,
                context: context
            )
            contentStart += offset
        }

        if isBlockImage {
            context.rendersBlockImage = true
        }

        if isTopLevel {
            factory.renderChildren(of: node, into: output, context: context)
            context.clearBlockStyle()
        } else {
            factory.renderChildren(of: node, into: output, context: context)
            if context.currentBlockType == .blockquote {
                ParagraphStyleHelpers.ensureTrailingNewline(in: output)
            }
        }

        context.rendersBlockImage = false

        guard output.length > start else { return }

        let range = NSRange(location: start, length: output.length - start)

        let layout = isBlockImage ? nil : layout(for: blockFonts)

        if let alignment = paragraphStyle.textAlignment {
            ParagraphStyleHelpers.applyTextAlignment(to: output, range: range, alignment: alignment)
        }

        var spacingStart = start
        if shouldApplyMargin, contentStart != 0 {
            spacingStart += ParagraphStyleHelpers.applyParagraphSpacingBefore(
                to: output,
                range: range,
                marginTop: marginTop,
                context: context
            )
        }

        if shouldApplyMargin, let marginBottom {
            ParagraphStyleHelpers.applyParagraphSpacingAfter(
                to: output,
                at: spacingStart,
                marginBottom: marginBottom
            )
        }

        if let layout {
            context.setLineHeight(layout, ofParagraphsIn: NSRange(location: spacingStart, length: range.length), of: output)
        }
    }

    private func layout(for blockFonts: BlockFonts) -> LineHeightLayout? {
        guard let lineHeight else { return nil }
        if let lastLayout, lastLayout.fonts.font === blockFonts.font, lastLayout.fonts.standardFont === blockFonts.standardFont {
            return lastLayout.layout
        }
        let layout = lineHeight.layout(for: blockFonts)
        lastLayout = (blockFonts, layout)
        return layout
    }
}
