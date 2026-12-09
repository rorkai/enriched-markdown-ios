import UIKit

final class TextRenderer: NodeRenderer {
    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        guard !node.content.isEmpty else { return }
        context.append(node.content, attributes: context.getTextAttributes(), of: node, to: output)
    }
}
