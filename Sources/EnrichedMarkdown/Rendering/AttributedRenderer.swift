import UIKit

final class AttributedRenderer {
    private let config: MarkdownStyleConfiguration
    private let factory: RendererFactory
    private let codeBlockLayout: MarkdownCodeBlockLayout
    /// Root-level plugin block node types and the margins each declares.
    private let rootBlockMargins: [NodeType: BlockMargins]

    init(
        config: MarkdownStyleConfiguration,
        imageRequestHeaders: [String: String] = [:],
        imageSourceResolver: (any MarkdownImageSourceResolver)? = nil,
        plugins: [any MarkdownRenderPlugin] = [],
        writingDirection: MarkdownWritingDirection = .firstStrong,
        layoutDirection: UIUserInterfaceLayoutDirection = .leftToRight,
        codeBlockLayout: MarkdownCodeBlockLayout = .wrapping
    ) {
        self.config = config
        self.codeBlockLayout = codeBlockLayout
        self.factory = RendererFactory(
            config: config,
            imageRequestHeaders: imageRequestHeaders,
            imageSourceResolver: imageSourceResolver,
            plugins: plugins,
            writingDirection: writingDirection,
            layoutDirection: layoutDirection,
            codeBlockLayout: codeBlockLayout
        )
        self.rootBlockMargins = plugins.reduce(into: [:]) { margins, plugin in
            for type in plugin.rootBlockNodeTypes where margins[type] == nil {
                margins[type] = plugin.blockMargins(for: type, config: config)
            }
        }
    }

    /// - Parameter previous: The text that the previous render of the same document made. The
    ///   render reads its code blocks and keeps no reference to it.
    func renderRoot(_ root: MarkdownASTNode, previous: NSAttributedString? = nil) -> RenderedMarkdown {
        let context = RenderContext()
        if codeBlockLayout == .scrollable, let previous {
            context.previousCodeBlocks = CodeBlockAttachment.lines(in: previous)
        }
        let output = NSMutableAttributedString()

        let paragraphColor = config.paragraph.foregroundColor ?? UIColor.label
        context.setBlockStyle(fonts: config.paragraphFonts, color: paragraphColor)

        for child in root.children {
            // A synthetic paragraph gives bare plugin block nodes their
            // block margins and alignment.
            if let margins = rootBlockMargins[child.type] {
                context.pluginBlockMargins = margins
                let paragraph = MarkdownASTNode(type: .paragraph, children: [child])
                factory.renderer(for: .paragraph).render(node: paragraph, into: output, context: context)
                context.pluginBlockMargins = nil
                continue
            }
            factory.renderer(for: child.type).render(node: child, into: output, context: context)
        }

        context.clearBlockStyle()
        TrailingSpacing.strip(from: output, codeBlockPadding: config.codeBlock.padding ?? 0, context: context)
        BaselineShiftRenderer.applyShifts(to: output, context: context, config: config)
        context.resolveLineHeights(in: output)
        SpoilerConcealment.conceal(output, in: NSRange(location: 0, length: output.length))
        factory.applyWritingDirection(to: output)
        return RenderedMarkdown(text: output, sourceMap: context.sourceMap)
    }
}
