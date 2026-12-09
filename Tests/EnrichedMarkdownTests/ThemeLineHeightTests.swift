import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class ThemeLineHeightTests: XCTestCase {
    private let words = Array(repeating: "The line wraps here", count: 8).joined(separator: " ")

    func testBodyLinesAreTheThemeLineHeightApart() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.body).lineHeight(24).marginBottom(0)
            List().font(.body).lineHeight(24).marginBottom(0)
        }
        let config = resolve([theme], at: .large)
        XCTAssertGreaterThan(try XCTUnwrap(config.paragraph.font).leading, 1)

        let paragraphs = try lines(of: "\(words)\n\n- \(words)", config: config)

        XCTAssertEqual(paragraphs.count, 2)
        for lines in paragraphs {
            XCTAssertGreaterThan(lines.count, 2)
            for line in lines {
                XCTAssertEqual(line.height, 24, accuracy: 0.01)
            }
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.minY - upper.minY, 24, accuracy: 0.01)
            }
        }
    }

    func testLinesGrowWithTheLargestAccessibilityTextSoTheyNeverOverlap() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.body).lineHeight(22)
            CodeBlock().font(.system(.footnote, design: .monospaced)).lineHeight(17)
        }
        let config = resolve([.default, theme], at: .accessibilityExtraExtraExtraLarge)
        let body = try XCTUnwrap(config.paragraph.font)
        let code = try XCTUnwrap(config.codeBlock.font)
        let bodyLineHeight = 22 * body.pointSize / standardSize(of: .body)
        let codeLineHeight = 17 * code.pointSize / standardSize(of: .footnote)
        XCTAssertGreaterThan(bodyLineHeight, body.lineHeight)
        XCTAssertGreaterThan(codeLineHeight, code.lineHeight)

        let markdown = "\(words)\n\n```\nlet a = 1\nlet b = 2\nlet c = 3\n```"
        let lines = try XCTUnwrap(lines(of: markdown, config: config).first)
        XCTAssertGreaterThan(lines.count, 4)
        for line in lines {
            XCTAssertEqual(line.height, bodyLineHeight, accuracy: 0.01)
        }
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertEqual(lower.minY - upper.minY, bodyLineHeight, accuracy: 0.01)
        }
        let rendered = MarkdownRenderer.render(markdown, config: config, codeBlockLayout: .scrollable)
        let attachment = try XCTUnwrap(attachments(of: CodeBlockAttachment.self, in: rendered).first)
        XCTAssertEqual(attachment.layout.codeSize.height, ceil(3 * codeLineHeight), accuracy: 0.01)
    }

    func testLinesGrowWhenTheThemeLeavesTheFontToUIKit() throws {
        let theme = MarkdownTheme {
            Paragraph().lineHeight(22)
        }
        let config = resolve([theme], at: .accessibilityExtraExtraExtraLarge)
        XCTAssertNil(config.paragraph.font)
        let body = UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        )

        let lines = try XCTUnwrap(lines(of: words, config: config).first)

        XCTAssertGreaterThan(lines.count, 2)
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertEqual(lower.minY - upper.minY, 22 * body.pointSize / standardSize(of: .body), accuracy: 0.01)
        }
    }

    func testInlineCodeThatGrowsWithTheTextGetsRoomInAFixedSizeParagraph() throws {
        let theme = MarkdownTheme {
            Paragraph().font(size: 17).lineHeight(22)
            Code().font(.body)
        }
        let config = resolve([.default, theme], at: .accessibilityExtraExtraExtraLarge)
        let code = try XCTUnwrap(config.code.font)
        XCTAssertGreaterThan(code.pointSize, 40)
        let text = Array(repeating: "a `b` c", count: 12).joined(separator: " ")

        let lines = try XCTUnwrap(lines(of: text, config: config).first)

        XCTAssertGreaterThan(lines.count, 2)
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertGreaterThanOrEqual(lower.minY - upper.minY, code.ascender - code.descender)
        }
    }

    func testAQuoteWithAFixedSizeFontKeepsTheLineHeightItInherits() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.body).lineHeight(22)
            Blockquote().font(size: 17)
        }
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let config = resolve([.default, theme], at: size)

            let lines = try XCTUnwrap(lines(of: "> \(words)", config: config).first)

            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.minY - upper.minY, 22, accuracy: 0.01)
            }
        }
    }

    func testATableHeaderWithAFixedSizeFontKeepsTheThemeLineHeight() throws {
        let theme = MarkdownTheme {
            Table().font(.body).headerFont(custom: "Helvetica", size: 17).lineHeight(22)
        }
        let size = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
        let config = resolve([.default, theme], at: size)
        let body = try XCTUnwrap(config.table.font)

        let rendered = MarkdownRenderer.render("| A |\n|---|\n| b |", config: config)

        let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
        let header = try XCTUnwrap(table.model.rows.first?.first)
        let cell = try XCTUnwrap(table.model.rows.last?.first)
        XCTAssertEqual(try minimumLineHeight(of: header.attributedText), 22, accuracy: 0.01)
        XCTAssertEqual(
            try minimumLineHeight(of: cell.attributedText),
            22 * body.pointSize / standardSize(of: .body),
            accuracy: 0.01
        )
    }

    func testAFixedSizeFontKeepsItsLineHeightAtEveryTextSize() throws {
        let theme = MarkdownTheme {
            Paragraph().font(size: 15.3).lineHeight(24)
        }
        for size in [UIContentSizeCategory.extraSmall, .large, .accessibilityExtraExtraExtraLarge] {
            let config = resolve([.default, theme], at: size)

            let lines = try XCTUnwrap(lines(of: words, config: config).first)

            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.minY - upper.minY, 24, accuracy: 0.001)
            }
        }
    }

    func testTheDefaultThemeKeepsItsLineSpacing() throws {
        let config = resolve([.default], at: .large)

        let lines = try XCTUnwrap(lines(of: words, config: config).first)

        XCTAssertGreaterThan(lines.count, 2)
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertEqual(lower.minY - upper.minY, 24.713, accuracy: 0.001)
        }
    }

    private func resolve(_ layers: [MarkdownTheme], at size: UIContentSizeCategory) -> MarkdownStyleConfiguration {
        MarkdownStyleConfiguration.resolve(
            layers: layers,
            traitCollection: UITraitCollection(preferredContentSizeCategory: size)
        )
    }

    private func standardSize(of style: UIFont.TextStyle) -> CGFloat {
        UIFont.preferredFont(
            forTextStyle: style,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
    }

    /// The typographic bounds of each line in the text view, grouped by paragraph. A paragraph
    /// of one line is left out, because a spacer between blocks is one too.
    private func lines(of markdown: String, config: MarkdownStyleConfiguration) throws -> [[CGRect]] {
        let textView = MarkdownTextView()
        textView.styleConfig = config
        textView.frame = CGRect(x: 0, y: 0, width: 300, height: 10)
        textView.setMarkdownAttributedText(MarkdownRenderer.render(markdown, config: config, codeBlockLayout: .scrollable))
        textView.frame.size.height = textView.sizeThatFits(
            CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        ).height

        var paragraphs: [[CGRect]] = []
        try XCTUnwrap(textView.textLayoutManager).enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) {
            let origin = $0.layoutFragmentFrame.origin
            let lines = $0.textLineFragments.map { $0.typographicBounds.offsetBy(dx: origin.x, dy: origin.y) }
            if lines.count > 1 {
                paragraphs.append(lines)
            }
            return true
        }
        return paragraphs
    }

    private func attachments<Attachment: NSTextAttachment>(
        of type: Attachment.Type,
        in text: NSAttributedString
    ) -> [Attachment] {
        var found: [Attachment] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? Attachment {
                found.append(attachment)
            }
        }
        return found
    }

    private func minimumLineHeight(of text: NSAttributedString) throws -> CGFloat {
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        return style.minimumLineHeight
    }
}
