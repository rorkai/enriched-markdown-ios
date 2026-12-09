import UIKit

/// Renders a GFM table as a view-provider attachment; cell content goes
/// through the regular renderer factory.
final class TableRenderer: NodeRenderer {
    private unowned let factory: RendererFactory
    private let config: MarkdownStyleConfiguration
    private lazy var lineHeight = config.themeLineHeight(of: \.table, whenUnset: 20, includesLeading: false)
    private lazy var cellFonts = config.blockFonts {
        Self.cellFont(isHeader: false, style: TableAttachmentStyle(config: $0), config: $0)
    }
    private lazy var headerFonts = config.blockFonts {
        Self.cellFont(isHeader: true, style: TableAttachmentStyle(config: $0), config: $0)
    }
    private lazy var cellLayout = lineHeight?.layout(for: cellFonts)
    private lazy var headerLayout = lineHeight?.layout(for: headerFonts)

    init(factory: RendererFactory, config: MarkdownStyleConfiguration) {
        self.factory = factory
        self.config = config
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let style = TableAttachmentStyle(config: config)
        let model = buildModel(from: node, style: style)
        guard !model.rows.isEmpty, model.columnCount > 0 else { return }

        ParagraphStyleHelpers.ensureStartingOnNewLine(in: output)
        if style.marginTop > 0 {
            _ = ParagraphStyleHelpers.applyBlockSpacingBefore(
                to: output,
                at: output.length,
                marginTop: style.marginTop,
                context: context
            )
        }
        let attachment = TableAttachment(model: model, style: style)
        context.append("\u{FFFC}", attributes: [.attachment: attachment], of: node, to: output)
        output.append(NSAttributedString(string: "\n"))
        ParagraphStyleHelpers.applyBlockSpacingAfter(to: output, marginBottom: style.marginBottom)
    }

    private func buildModel(from node: MarkdownASTNode, style: TableAttachmentStyle) -> TableModel {
        var rows: [[TableCellModel]] = []
        var rowStarts: [Int?] = []
        var columnCount = 0
        let recordsSourceSpans = !node.sourceSpans.isEmpty
        var columnAlignments: [String?] = []

        for section in node.children where section.type == .tableHead || section.type == .tableBody {
            let sectionIsHead = section.type == .tableHead
            for rowNode in section.children where rowNode.type == .tableRow {
                var cells: [TableCellModel] = []
                for cellNode in rowNode.children
                where cellNode.type == .tableHeaderCell || cellNode.type == .tableCell {
                    let isHeader = sectionIsHead || cellNode.type == .tableHeaderCell
                    let rendered = renderCell(cellNode, isHeader: isHeader, style: style)
                    cells.append(TableCellModel(
                        attributedText: rendered.text,
                        plainText: rendered.text.string,
                        markdownText: MarkdownExtractor.inlineMarkdown(for: rendered.text, sourceMap: rendered.sourceMap),
                        isHeader: isHeader,
                        sourceMap: recordsSourceSpans ? rendered.sourceMap : SourceMap(),
                        sourceStart: cellNode.sourceSpans.first?.sourceStart
                    ))
                    if sectionIsHead, columnAlignments.count < cells.count {
                        columnAlignments.append(cellNode.attribute("align"))
                    }
                }
                columnCount = max(columnCount, cells.count)
                rows.append(cells)
                rowStarts.append(rowNode.sourceSpans.first?.sourceStart)
            }
        }

        while columnAlignments.count < columnCount {
            columnAlignments.append(nil)
        }
        return TableModel(rows: rows, rowStarts: rowStarts, columnCount: columnCount, columnAlignments: columnAlignments)
    }

    private func renderCell(
        _ cellNode: MarkdownASTNode,
        isHeader: Bool,
        style: TableAttachmentStyle
    ) -> RenderedMarkdown {
        let cellOutput = NSMutableAttributedString()
        let cellContext = RenderContext()
        let fonts = isHeader ? headerFonts : cellFonts
        cellContext.setBlockStyle(fonts: fonts, color: isHeader ? style.headerTextColor : style.textColor)
        factory.renderChildren(of: cellNode, into: cellOutput, context: cellContext)
        trimTrailingWhitespace(in: cellOutput, context: cellContext)
        applyParagraphStyle(
            align: cellNode.attribute("align"),
            lineHeight: isHeader ? headerLayout : cellLayout,
            to: cellOutput,
            context: cellContext
        )
        BaselineShiftRenderer.applyShifts(to: cellOutput, context: cellContext, config: config)
        cellContext.resolveLineHeights(in: cellOutput)
        factory.applyWritingDirection(to: cellOutput)
        return RenderedMarkdown(text: cellOutput, sourceMap: cellContext.sourceMap)
    }

    private static func cellFont(isHeader: Bool, style: TableAttachmentStyle, config: MarkdownStyleConfiguration) -> UIFont {
        let base = style.font
            ?? (config.paragraph.font ?? config.bodyFont).withSize(style.fontSize)
        guard isHeader else { return base }
        let headerBase = style.headerFont ?? base
        guard let boldDescriptor = headerBase.fontDescriptor.withSymbolicTraits(.traitBold) else {
            return headerBase
        }
        return UIFont(descriptor: boldDescriptor, size: headerBase.pointSize)
    }

    private func applyParagraphStyle(
        align: String?,
        lineHeight: LineHeightLayout?,
        to cellOutput: NSMutableAttributedString,
        context: RenderContext
    ) {
        guard cellOutput.length > 0 else { return }
        let paragraphStyle = NSMutableParagraphStyle()
        let range = NSRange(location: 0, length: cellOutput.length)
        switch align {
        case "center": paragraphStyle.alignment = .center
        case "right": paragraphStyle.alignment = .right
        default: break
        }
        cellOutput.addAttribute(.paragraphStyle, value: paragraphStyle, range: range)
        if let lineHeight {
            context.setLineHeight(lineHeight, ofParagraphsIn: range, of: cellOutput)
        }
    }

    private func trimTrailingWhitespace(in cellOutput: NSMutableAttributedString, context: RenderContext) {
        while cellOutput.length > 0,
              let scalar = Unicode.Scalar((cellOutput.string as NSString).character(at: cellOutput.length - 1)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            context.deleteCharacters(of: cellOutput, from: cellOutput.length - 1)
        }
    }
}
