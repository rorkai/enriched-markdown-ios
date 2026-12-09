import UIKit

final class ListRenderer: NodeRenderer {
    private unowned let factory: RendererFactory
    private let config: MarkdownStyleConfiguration
    private let isOrdered: Bool
    private lazy var fonts = config.listFonts

    init(factory: RendererFactory, config: MarkdownStyleConfiguration, isOrdered: Bool) {
        self.factory = factory
        self.config = config
        self.isOrdered = isOrdered
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let prevDepth = context.listDepth
        let prevType = context.listType
        let prevNumber = context.listItemNumber
        let startLocation = output.length

        if prevDepth == 0 {
            ParagraphStyleHelpers.ensureStartingOnNewLine(in: output)
            _ = ParagraphStyleHelpers.applyBlockSpacingBefore(
                to: output,
                at: startLocation,
                marginTop: config.list.marginTop ?? 0,
                context: context
            )
        } else {
            ParagraphStyleHelpers.ensureStartingOnNewLine(in: output)
        }

        context.listDepth = prevDepth + 1
        context.listType = isOrdered ? .ordered : .unordered
        context.listItemNumber = 0

        let color = config.list.foregroundColor ?? UIColor.label
        context.setBlockStyle(
            fonts: fonts,
            color: color,
            blockType: isOrdered ? .orderedList : .unorderedList
        )

        factory.renderChildren(of: node, into: output, context: context)

        context.listDepth = prevDepth
        context.listType = prevType
        context.listItemNumber = prevNumber

        if prevDepth == 0 {
            context.clearBlockStyle()
            if let marginBottom = config.list.marginBottom, marginBottom > 0 {
                ParagraphStyleHelpers.applyBlockSpacingAfter(to: output, marginBottom: marginBottom)
            }
        }
    }
}
