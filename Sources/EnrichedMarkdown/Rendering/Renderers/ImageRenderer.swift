import UIKit

final class ImageRenderer: NodeRenderer {
    private let config: MarkdownStyleConfiguration
    private let requestHeaders: [String: String]
    private let sourceResolver: (any MarkdownImageSourceResolver)?

    init(
        config: MarkdownStyleConfiguration,
        requestHeaders: [String: String] = [:],
        sourceResolver: (any MarkdownImageSourceResolver)? = nil
    ) {
        self.config = config
        self.requestHeaders = requestHeaders
        self.sourceResolver = sourceResolver
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        guard let url = node.attribute("url"), !url.isEmpty else { return }

        let isInline = !context.rendersBlockImage && isInlineImage(in: output)
        let altText = node.flattenedText().trimmingCharacters(in: .whitespacesAndNewlines)
        let attachment = MarkdownImageAttachment.attachment(
            for: url,
            config: config,
            isInline: isInline,
            altText: altText,
            requestHeaders: requestHeaders,
            sourceResolver: sourceResolver
        )

        context.append("\u{FFFC}", attributes: [.attachment: attachment], of: node, to: output)
    }

    private func isInlineImage(in output: NSAttributedString) -> Bool {
        guard output.length > 0 else { return false }
        let lastChar = (output.string as NSString).character(at: output.length - 1)
        return lastChar != 10 && lastChar != 0x200B
    }
}
