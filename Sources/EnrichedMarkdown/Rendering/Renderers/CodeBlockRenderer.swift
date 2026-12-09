import UIKit

final class CodeBlockRenderer: NodeRenderer {
    private unowned let factory: RendererFactory
    private let config: MarkdownStyleConfiguration
    private let plugins: [any MarkdownRenderPlugin]
    private let layout: MarkdownCodeBlockLayout

    init(
        factory: RendererFactory,
        config: MarkdownStyleConfiguration,
        plugins: [any MarkdownRenderPlugin],
        layout: MarkdownCodeBlockLayout = .wrapping
    ) {
        self.factory = factory
        self.config = config
        self.plugins = plugins
        self.layout = layout
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        switch layout {
        case .wrapping:
            renderWrapping(node: node, into: output, context: context)
        case .scrollable:
            renderScrollable(node: node, into: output, context: context)
        }
    }

    private func renderScrollable(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let style = CodeBlockAttachmentStyle(config: config)
        var code = node.flattenedText()
        while code.hasSuffix("\n") {
            code.removeLast()
        }
        let language = node.attribute("language").flatMap { $0.isEmpty ? nil : $0 }
        let styledCode = CodeBlockAttachment.attributedCode(code, style: style)
        if let language {
            let range = NSRange(location: 0, length: styledCode.length)
            for plugin in plugins {
                plugin.styleCodeBlock(in: styledCode, range: range, language: language, config: config)
            }
        }
        var lineHeights = PendingLineHeights()
        if let layout = style.lineLayout {
            lineHeights.recordCode(layout, in: NSRange(location: 0, length: styledCode.length))
        }
        lineHeights.resolve(in: styledCode)
        let attributedCode = NSAttributedString(attributedString: styledCode)
        let number = context.scrollableCodeBlockCount
        let previous = number < context.previousCodeBlocks.count ? context.previousCodeBlocks[number] : nil
        context.scrollableCodeBlockCount += 1
        let lines = CodeBlockLines(attributedCode: attributedCode, previous: previous)
        let layout = CodeBlockAttachmentLayout.compute(codeSize: lines.size, style: style)
        let attachment = CodeBlockAttachment(
            code: code,
            language: language,
            fenceCharacter: node.attribute("fenceChar") ?? "`",
            attributedCode: attributedCode,
            lines: lines,
            style: style,
            layout: layout
        )

        ParagraphStyleHelpers.ensureStartingOnNewLine(in: output)
        if style.marginTop > 0 {
            _ = ParagraphStyleHelpers.applyBlockSpacingBefore(
                to: output,
                at: output.length,
                marginTop: style.marginTop,
                context: context
            )
        }
        context.append("\u{FFFC}", attributes: [.attachment: attachment], of: node, to: output)
        output.append(NSAttributedString(string: "\n"))
        ParagraphStyleHelpers.applyBlockSpacingAfter(to: output, marginBottom: style.marginBottom)
    }

    private func renderWrapping(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let blockStyle = config.codeBlock
        let fonts = config.blockFonts { $0.codeBlock.font ?? CodeBlockAttachmentStyle.defaultFont }
        let color = blockStyle.foregroundColor ?? UIColor.label
        context.setBlockStyle(fonts: fonts, color: color, blockType: .codeBlock)

        let padding = blockStyle.padding ?? 0
        let marginTop = blockStyle.marginTop ?? 0
        let marginBottom = blockStyle.marginBottom ?? 0

        ParagraphStyleHelpers.ensureStartingOnNewLine(in: output)

        var blockStart = output.length
        blockStart += ParagraphStyleHelpers.applyBlockSpacingBefore(
            to: output,
            at: blockStart,
            marginTop: marginTop,
            context: context
        )

        if padding > 0 {
            let topSpacerLocation = output.length
            output.append(ParagraphStyleHelpers.newline)
            let topSpacerStyle = ParagraphStyleHelpers.spacerParagraphStyle(height: padding)
            topSpacerStyle.baseWritingDirection = .leftToRight
            output.addAttribute(
                .paragraphStyle,
                value: topSpacerStyle,
                range: NSRange(location: topSpacerLocation, length: 1)
            )
        }

        let contentStart = output.length
        factory.renderChildren(of: node, into: output, context: context)
        context.clearBlockStyle()

        guard output.length > contentStart else { return }

        let contentRange = NSRange(location: contentStart, length: output.length - contentStart)
        let codeFont = fonts.font

        if let codeColor = blockStyle.foregroundColor {
            output.addAttributes(
                [.font: codeFont, .foregroundColor: codeColor],
                range: contentRange
            )
        } else {
            output.addAttribute(.font, value: codeFont, range: contentRange)
        }

        let baseStyle = ParagraphStyleHelpers.getOrCreateParagraphStyle(in: output, at: contentStart)
        baseStyle.baseWritingDirection = .leftToRight
        baseStyle.alignment = blockStyle.textAlignment ?? .left
        baseStyle.firstLineHeadIndent = padding
        baseStyle.headIndent = padding
        baseStyle.tailIndent = -padding
        output.addAttribute(.paragraphStyle, value: baseStyle, range: contentRange)

        if let layout = config.themeLineHeight(of: \.codeBlock)?.layout(for: fonts) {
            context.setCodeLineHeight(layout, in: contentRange)
        }

        if padding > 0 {
            let bottomSpacerLocation = output.length
            output.append(ParagraphStyleHelpers.newline)
            let bottomSpacerStyle = ParagraphStyleHelpers.spacerParagraphStyle(height: padding)
            bottomSpacerStyle.baseWritingDirection = .leftToRight
            output.addAttribute(
                .paragraphStyle,
                value: bottomSpacerStyle,
                range: NSRange(location: bottomSpacerLocation, length: 1)
            )
        }

        let backgroundRange = NSRange(location: blockStart, length: output.length - blockStart)
        output.addAttribute(MarkdownAttribute.codeBlock, value: true, range: backgroundRange)

        if marginBottom > 0 {
            ParagraphStyleHelpers.applyBlockSpacingAfter(to: output, marginBottom: marginBottom)
        }

        guard let language = node.attribute("language") else { return }
        output.addAttribute(MarkdownAttribute.codeBlockLanguage, value: language, range: backgroundRange)
        for plugin in plugins {
            plugin.styleCodeBlock(in: output, range: contentRange, language: language, config: config)
        }
    }
}
