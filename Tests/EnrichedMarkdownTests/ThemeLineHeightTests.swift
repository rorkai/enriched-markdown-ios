import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class ThemeLineHeightTests: XCTestCase {
    private let words = Array(repeating: "The line wraps here", count: 8).joined(separator: " ")
    private let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    private let flush = MarkdownTheme {
        Paragraph().marginBottom(0)
    }

    func testTheDefaultThemeKeepsItsLinesInBothTextEnginesAndInStringDrawing() throws {
        let standardBody = UIFont.preferredFont(forTextStyle: .body, at: .large)
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush], at: size)
            let expected = expectedLines(value: 24.713, font: config.bodyFont, standardFont: standardBody)
            if size == .large {
                XCTAssertEqual(expected.pitch, 24.713, accuracy: 0.001)
                XCTAssertEqual(expected.baseline, 18.9, accuracy: 0.01)
            }

            for markdown in [words, "> \(words)"] {
                let text = MarkdownRenderer.render(markdown, config: config)
                let textKit1 = textKit1Lines(of: text)
                let textKit2 = textKit2Lines(of: text)

                for lines in [textKit1, textKit2] {
                    XCTAssertGreaterThan(lines.count, 2, "\(markdown) \(size.rawValue)")
                    assert(lines, pitch: expected.pitch, baseline: expected.baseline, at: size)
                }
                if markdown == words {
                    XCTAssertEqual(drawnHeight(of: text), CGFloat(textKit2.count) * expected.pitch, accuracy: 0.01)
                }
            }
        }
    }

    func testBoldItalicAndCodeParagraphsGrowWithTheirFontAtTheLargestTextSize() throws {
        let config = resolve([.default, flush], at: largest)
        for markdown in ["**\(words)**", "*\(words)*", "`\(words)`"] {
            let text = MarkdownRenderer.render(markdown, config: config)
            let font = try XCTUnwrap(text.attribute(.font, at: 4, effectiveRange: nil) as? UIFont)
            XCTAssertGreaterThan(font.pointSize, 40, markdown)

            let textKit1 = textKit1Lines(of: text)
            let textKit2 = textKit2Lines(of: text)

            XCTAssertGreaterThan(textKit2.count, 2, markdown)
            assertRoom(in: textKit1, of: text, markdown)
            assertRoom(in: textKit2, of: text, markdown)
            XCTAssertEqual(textKit1.count, textKit2.count, markdown)
            for (one, two) in zip(textKit1, textKit2) {
                XCTAssertEqual(one.baseline, two.baseline, accuracy: 0.01, markdown)
            }
        }
    }

    func testAMonospacedQuoteAndTableHeaderGrowWithTheirFont() throws {
        let theme = MarkdownTheme {
            Blockquote().font(.system(.body, design: .monospaced))
            Table().font(.body).headerFont(.system(.body, design: .monospaced)).lineHeight(22)
        }
        let config = resolve([.default, flush, theme], at: largest)

        let quote = MarkdownRenderer.render("> \(words)", config: config)
        let quoteFont = try XCTUnwrap(quote.attribute(.font, at: 4, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(quoteFont.pointSize, 40)
        let quoteLines = textKit2Lines(of: quote)
        XCTAssertGreaterThan(quoteLines.count, 2)
        assertRoom(in: quoteLines, of: quote)

        let rendered = MarkdownRenderer.render("| \(words) |\n|---|\n| b |", config: config)
        let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
        let header = try XCTUnwrap(table.model.rows.first?.first).attributedText
        let headerFont = try XCTUnwrap(header.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(headerFont.pointSize, 40)
        let headerLines = textKit2Lines(of: header, width: 200)
        XCTAssertGreaterThan(headerLines.count, 2)
        assertRoom(in: headerLines, of: header)
    }

    func testInlineCodeTallerThanAFixedSizeParagraphGetsRoom() throws {
        let theme = MarkdownTheme {
            Paragraph().font(size: 17).lineHeight(22)
            Code().font(.body)
        }
        let config = resolve([.default, flush, theme], at: largest)
        XCTAssertGreaterThan(try XCTUnwrap(config.code.font).pointSize, 40)
        let minority = Array(repeating: "a `b` c", count: 12).joined(separator: " ")
        let majority = "a `\(words)` c"

        for markdown in [minority, majority] {
            let text = MarkdownRenderer.render(markdown, config: config)

            let textKit1 = textKit1Lines(of: text)
            let textKit2 = textKit2Lines(of: text)

            XCTAssertGreaterThan(textKit2.count, 2, markdown)
            assertRoom(in: textKit1, of: text, markdown)
            assertRoom(in: textKit2, of: text, markdown)
        }
    }

    func testATableCellOfFixedSizeCodeAndOneLargeWordGrowsToHoldTheWord() throws {
        let theme = MarkdownTheme {
            Table().font(.body).lineHeight(22)
            Code().font(size: 17, design: .monospaced)
        }
        let config = resolve([.default, theme], at: largest)
        let code = Array(repeating: "`let a = 1`", count: 6).joined(separator: " ")
        let rendered = MarkdownRenderer.render("| A |\n|---|\n| \(code) word \(code) |", config: config)

        let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
        let cell = try XCTUnwrap(table.model.rows.last?.first).attributedText
        let word = (cell.string as NSString).range(of: "word")
        let wordFont = try XCTUnwrap(cell.attribute(.font, at: word.location, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(wordFont.pointSize, 40)

        let lines = textKit2Lines(of: cell, width: 200)

        XCTAssertGreaterThan(lines.count, 2)
        assertRoom(in: lines, of: cell)
    }

    func testAFontTheThemeScalesItselfKeepsItsLinesInProportion() throws {
        let theme = MarkdownTheme(content: ScaledHelveticaParagraph())
        let standardFont = try XCTUnwrap(UIFont(name: "Helvetica", size: 16))
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([theme], at: size)
            let font = try XCTUnwrap(config.paragraph.font)
            let expected = expectedLines(value: 24, font: font, standardFont: standardFont)
            if size == .large {
                XCTAssertEqual(expected.pitch, 24, accuracy: 0.001)
            } else {
                XCTAssertGreaterThan(font.pointSize, 40)
            }
            let text = MarkdownRenderer.render(words, config: config)

            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2)
                assert(lines, pitch: expected.pitch, baseline: expected.baseline, at: size)
            }
        }
    }

    func testAFixedSizeFontKeepsItsLineHeightAtEveryTextSize() throws {
        let helvetica = try XCTUnwrap(UIFont(name: "Helvetica", size: 23))
        let themes = [
            (MarkdownTheme { Paragraph().font(custom: "Helvetica", size: 23).lineHeight(32) }, CGFloat(32)),
            (MarkdownTheme { Paragraph().font(size: 15.3).lineHeight(24) }, CGFloat(24)),
            (flush, CGFloat(32))
        ]
        for (index, (theme, lineHeight)) in themes.enumerated() {
            for size in [UIContentSizeCategory.extraSmall, .large, .extraExtraExtraLarge, largest] {
                var config = resolve([.default, flush, theme], at: size)
                if index == 2 {
                    config.paragraph.font = helvetica
                    config.paragraph.lineHeight = 32
                }
                let text = MarkdownRenderer.render(words, config: config)

                for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                    XCTAssertGreaterThan(lines.count, 2)
                    for (upper, lower) in zip(lines, lines.dropFirst()) {
                        XCTAssertEqual(lower.baseline - upper.baseline, lineHeight, accuracy: 0.001, size.rawValue)
                    }
                }
            }
        }
    }

    func testTheDefaultTableKeepsItsCellLineHeightAtEveryTextSize() throws {
        for size in [UIContentSizeCategory.extraSmall, .large, largest] {
            let config = resolve([.default], at: size)
            let rendered = MarkdownRenderer.render("| A |\n|---|\n| \(words) |", config: config)

            let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
            let cell = try XCTUnwrap(table.model.rows.last?.first).attributedText
            let font = try XCTUnwrap(cell.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            let lines = textKit2Lines(of: cell, width: 200)

            XCTAssertEqual(try minimumLineHeight(of: cell), 20, accuracy: 0.001, size.rawValue)
            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.baseline - upper.baseline, 20 + max(font.leading, 0), accuracy: 0.001, size.rawValue)
            }
        }
    }

    func testALineHeightTheThemeGivesForTheCurrentTextSizeAppliesAsGiven() throws {
        let theme = MarkdownTheme(content: TraitLineHeightParagraph())
        let config = resolve([theme], at: largest)
        XCTAssertEqual(config.paragraph.lineHeight, 66)
        let text = MarkdownRenderer.render(words, config: config)

        for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.baseline - upper.baseline, 66, accuracy: 0.001)
            }
        }
    }

    func testLinesGrowWhenTheThemeLeavesTheFontToUIKit() throws {
        let theme = MarkdownTheme {
            Paragraph().lineHeight(22).marginBottom(0)
        }
        let config = resolve([theme], at: largest)
        XCTAssertNil(config.paragraph.font)
        let body = UIFont.preferredFont(forTextStyle: .body, at: largest)
        let expected = expectedLines(
            value: 22,
            font: body,
            standardFont: UIFont.preferredFont(forTextStyle: .body, at: .large)
        )
        let text = MarkdownRenderer.render(words, config: config)
        XCTAssertEqual((text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize, body.pointSize)

        for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
            XCTAssertGreaterThan(lines.count, 2)
            assert(lines, pitch: expected.pitch, baseline: expected.baseline, at: largest)
        }
    }

    func testAQuoteWithAFixedSizeFontKeepsTheLineHeightItInherits() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.body).lineHeight(22)
            Blockquote().font(size: 17)
        }
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, theme], at: size)
            let text = MarkdownRenderer.render("> \(words)", config: config)

            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2)
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, 22, accuracy: 0.01, size.rawValue)
                }
            }
        }
    }

    func testATableHeaderWithAFixedSizeFontKeepsTheThemeLineHeight() throws {
        let theme = MarkdownTheme {
            Table().font(.body).headerFont(custom: "Helvetica", size: 17).lineHeight(22)
        }
        let config = resolve([.default, theme], at: largest)
        let body = try XCTUnwrap(config.table.font)
        let standardBody = UIFont.preferredFont(forTextStyle: .body, at: .large)

        let rendered = MarkdownRenderer.render("| A |\n|---|\n| b |", config: config)

        let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
        let header = try XCTUnwrap(table.model.rows.first?.first)
        let cell = try XCTUnwrap(table.model.rows.last?.first)
        XCTAssertEqual(try minimumLineHeight(of: header.attributedText), 22, accuracy: 0.01)
        XCTAssertEqual(
            try minimumLineHeight(of: cell.attributedText),
            22 * naturalHeight(of: body) / naturalHeight(of: standardBody),
            accuracy: 0.01
        )
    }

    func testCodeBlockLinesGrowWithTheirFont() throws {
        let theme = MarkdownTheme {
            CodeBlock().font(.system(.footnote, design: .monospaced)).lineHeight(17)
        }
        let config = resolve([.default, theme], at: largest)
        let code = try XCTUnwrap(config.codeBlock.font)
        let standardCode = try XCTUnwrap(resolve([.default, theme], at: .large).codeBlock.font)
        let expected = expectedLines(value: 17, font: code, standardFont: standardCode)
        XCTAssertGreaterThan(expected.pitch, naturalHeight(of: code))

        let rendered = MarkdownRenderer.render(
            "```\nlet a = 1\nlet b = 2\nlet c = 3\n```",
            config: config,
            codeBlockLayout: .scrollable
        )

        let attachment = try XCTUnwrap(attachments(of: CodeBlockAttachment.self, in: rendered).first)
        XCTAssertEqual(attachment.style.lineHeight, expected.pitch - max(code.leading, 0), accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(attachment.layout.codeSize.height, 3 * naturalHeight(of: code))
    }

    private struct Line {
        let range: NSRange
        let top: CGFloat
        let height: CGFloat
        /// The distance from the top of the text to the line's baseline.
        let baseline: CGFloat
    }

    /// A paragraph in Helvetica that the theme scales with `UIFontMetrics`.
    private struct ScaledHelveticaParagraph: MarkdownThemeContent {
        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            guard let helvetica = UIFont(name: "Helvetica", size: 16) else { return }
            config.paragraph.font = UIFontMetrics(forTextStyle: .body).scaledFont(
                for: helvetica,
                compatibleWith: traitCollection
            )
            config.paragraph.lineHeight = 24
            config.paragraph.marginBottom = 0
        }
    }

    /// A paragraph whose line height the theme derives from the body font at each text size.
    private struct TraitLineHeightParagraph: MarkdownThemeContent {
        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
            config.paragraph.font = font
            config.paragraph.lineHeight = ceil(font.lineHeight) + 2
            config.paragraph.marginBottom = 0
        }
    }

    /// The ascent and descent of `font`, the height a line of it needs to keep its glyphs apart.
    private func naturalHeight(of font: UIFont) -> CGFloat {
        font.ascender - font.descender
    }

    private func resolve(_ layers: [MarkdownTheme], at size: UIContentSizeCategory) -> MarkdownStyleConfiguration {
        MarkdownStyleConfiguration.resolve(
            layers: layers,
            traitCollection: UITraitCollection(preferredContentSizeCategory: size)
        )
    }

    /// The pitch and the baseline within each line of a paragraph in `font` whose theme sets
    /// lines of `standardFont` `value` apart. TextKit multiplies the ascent and descent, puts
    /// the extra space above the ascent, and adds positive leading below the line.
    private func expectedLines(
        value: CGFloat,
        font: UIFont,
        standardFont: UIFont
    ) -> (pitch: CGFloat, baseline: CGFloat) {
        let multiple = (value - max(standardFont.leading, 0)) / naturalHeight(of: standardFont)
        let lineBox = multiple * naturalHeight(of: font)
        return (lineBox + max(font.leading, 0), lineBox + font.descender)
    }

    private func assert(
        _ lines: [Line],
        pitch: CGFloat,
        baseline: CGFloat,
        at size: UIContentSizeCategory,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for text in lines {
            XCTAssertEqual(text.baseline - text.top, baseline, accuracy: 0.01, size.rawValue, file: file, line: line)
        }
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertEqual(lower.baseline - upper.baseline, pitch, accuracy: 0.01, size.rawValue, file: file, line: line)
        }
    }

    /// Asserts that each line is at least as tall as the ascent and descent of every font on it.
    private func assertRoom(
        in lines: [Line],
        of text: NSAttributedString,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for textLine in lines {
            var tallest: CGFloat = 0
            text.enumerateAttribute(.font, in: textLine.range) { value, _, _ in
                if let font = value as? UIFont {
                    tallest = max(tallest, self.naturalHeight(of: font))
                }
            }
            XCTAssertGreaterThanOrEqual(textLine.height, tallest - 0.01, message, file: file, line: line)
        }
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertGreaterThanOrEqual(lower.top, upper.top + upper.height - 0.01, message, file: file, line: line)
        }
    }

    /// The lines that TextKit 1 lays out at `width`, except lines that hold only a line break.
    private func textKit1Lines(of text: NSAttributedString, width: CGFloat = 300) -> [Line] {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var lines: [Line] = []
        let glyphs = NSRange(location: 0, length: manager.numberOfGlyphs)
        manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, lineGlyphs, _ in
            let range = manager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
            let baseline = rect.minY + manager.location(forGlyphAt: lineGlyphs.location).y
            lines.append(Line(range: range, top: rect.minY, height: rect.height, baseline: baseline))
        }
        return lines.filter { Self.holdsText($0.range, in: text) }
    }

    /// The lines that TextKit 2 lays out at `width`, except lines that hold only a line break.
    private func textKit2Lines(of text: NSAttributedString, width: CGFloat = 300) -> [Line] {
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        storage.addTextLayoutManager(manager)
        storage.attributedString = text
        var lines: [Line] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let start = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let top = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY
                lines.append(Line(
                    range: NSRange(location: start + line.characterRange.location, length: line.characterRange.length),
                    top: top,
                    height: line.typographicBounds.height,
                    baseline: top + line.glyphOrigin.y
                ))
            }
            return true
        }
        return lines.filter { Self.holdsText($0.range, in: text) }
    }

    private static func holdsText(_ range: NSRange, in text: NSAttributedString) -> Bool {
        let string = (text.string as NSString).substring(with: range)
        return !string.trimmingCharacters(in: .newlines).isEmpty
    }

    private func drawnHeight(of text: NSAttributedString, width: CGFloat = 300) -> CGFloat {
        text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).height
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
