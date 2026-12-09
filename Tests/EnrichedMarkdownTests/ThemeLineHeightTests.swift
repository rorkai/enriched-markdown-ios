import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class ThemeLineHeightTests: XCTestCase {
    private let words = Array(repeating: "The line wraps here", count: 8).joined(separator: " ")
    private let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    /// Lines of lowered text and raised text in turn, so that a mark below one line meets an
    /// accent above the next.
    private let alternatingShiftedLines = ["~g\u{0323}~ ~g\u{0323}~", "^\u{1EAE}^ ^\u{1EAE}^", "~g\u{0323}~ ~g\u{0323}~", "^\u{1EAE}^ ^\u{1EAE}^"]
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
        let theme = [MarkdownTheme(content: ScaledHelveticaParagraph()), MarkdownTheme { Paragraph().lineHeight(24) }]
        let standardFont = try XCTUnwrap(UIFont(name: "Helvetica", size: 16))
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve(theme, at: size)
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

    func testTallerInlineCodeKeepsItsHeightUnderACompactLineHeight() throws {
        let theme = MarkdownTheme {
            Paragraph().font(size: 17).lineHeight(17)
            Heading(2).font(size: 17).lineHeight(17).marginBottom(0)
            Blockquote().font(size: 17).lineHeight(17)
            List().font(size: 17).lineHeight(17)
            Table().font(size: 17).lineHeight(17)
            Code().font(.body)
        }
        let config = resolve([.default, flush, theme], at: largest)
        XCTAssertGreaterThan(try XCTUnwrap(config.code.font).pointSize, 40)
        let text = Array(repeating: "Åg `Åg` Åg", count: 8).joined(separator: " ")

        for markdown in [text, "## \(text)", "> \(text)", "- \(text)"] {
            let rendered = MarkdownRenderer.render(markdown, config: config)
            for lines in [textKit1Lines(of: rendered), textKit2Lines(of: rendered)] {
                XCTAssertGreaterThan(lines.count, 2, markdown)
                assertRoom(in: lines, of: rendered, markdown)
            }
        }

        let table = MarkdownRenderer.render("| A |\n|---|\n| \(text) |", config: config)
        let cell = try XCTUnwrap(attachments(of: TableAttachment.self, in: table).first?.model.rows.last?.first).attributedText
        let cellLines = textKit2Lines(of: cell, width: 200)
        XCTAssertGreaterThan(cellLines.count, 2)
        assertRoom(in: cellLines, of: cell)
    }

    func testAParagraphInAQuoteOrAListTakesTheQuoteOrListLineHeight() throws {
        let theme = MarkdownTheme {
            Paragraph().font(size: 17).lineHeight(20)
            Blockquote().font(size: 17).lineHeight(30)
            List().font(size: 17).lineHeight(30)
        }
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush, theme], at: size)
            for markdown in ["> \(words)", "- \(words)"] {
                let rendered = MarkdownRenderer.render(markdown, config: config)
                for lines in [textKit1Lines(of: rendered), textKit2Lines(of: rendered)] {
                    XCTAssertGreaterThan(lines.count, 2, "\(markdown.prefix(1)) \(size.rawValue)")
                    for (upper, lower) in zip(lines, lines.dropFirst()) {
                        XCTAssertEqual(lower.baseline - upper.baseline, 30, accuracy: 0.01, "\(markdown.prefix(1)) \(size.rawValue)")
                    }
                }
            }
        }
    }

    func testAQuoteOrAListKeepsTheLineHeightOfAHeadingOrCodeInIt() throws {
        let theme = MarkdownTheme {
            Blockquote().font(.body).lineHeight(24)
            List().font(.body).lineHeight(24)
            Heading(2).font(size: 15).lineHeight(18).marginBottom(0)
            CodeBlock().font(size: 13, design: .monospaced).lineHeight(17)
        }
        let heading = Array(repeating: "Heading", count: 16).joined(separator: " ")
        let code = (1...4).map { "let value\($0) = \($0)" }
        struct Case {
            let markdown: String
            let key: NSAttributedString.Key
            let pitch: CGFloat
        }
        let cases = [
            Case(markdown: "> ## \(heading)", key: MarkdownAttribute.headingLevel, pitch: 18),
            Case(markdown: "- ## \(heading)", key: MarkdownAttribute.headingLevel, pitch: 18),
            Case(
                markdown: "> ```\n" + code.map { "> \($0)" }.joined(separator: "\n") + "\n> ```",
                key: MarkdownAttribute.codeBlock,
                pitch: 17
            ),
            Case(
                markdown: "- item\n\n  ```\n" + code.map { "  \($0)" }.joined(separator: "\n") + "\n  ```",
                key: MarkdownAttribute.codeBlock,
                pitch: 17
            )
        ]
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush, theme], at: size)
            for testCase in cases {
                let rendered = MarkdownRenderer.render(testCase.markdown, config: config)
                for lines in [textKit1Lines(of: rendered), textKit2Lines(of: rendered)] {
                    let own = lines.filter { rendered.attribute(testCase.key, at: $0.range.location, effectiveRange: nil) != nil }
                    XCTAssertGreaterThan(own.count, 2, "\(testCase.markdown) \(size.rawValue)")
                    for (upper, lower) in zip(own, own.dropFirst()) {
                        XCTAssertEqual(lower.baseline - upper.baseline, testCase.pitch, accuracy: 0.01, "\(testCase.markdown) \(size.rawValue)")
                    }
                }
            }
        }
    }

    func testAParagraphOfInlineCodeKeepsTheThemeLineHeight() throws {
        let themes = [
            (flush, CGFloat(24.713)),
            (MarkdownTheme { Paragraph().lineHeight(23.713).marginBottom(0) }, CGFloat(23.713))
        ]
        for (theme, pitch) in themes {
            let config = resolve([.default, flush, theme], at: .large)
            let text = MarkdownRenderer.render("`\(words)`", config: config)
            let textKit2 = textKit2Lines(of: text)
            for lines in [textKit1Lines(of: text), textKit2] {
                XCTAssertGreaterThan(lines.count, 2)
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, pitch, accuracy: 0.01)
                }
            }
            XCTAssertEqual(drawnHeight(of: text), CGFloat(textKit2.count) * pitch, accuracy: 0.01)
        }
    }

    func testLinesWithSuperscriptsKeepTheThemeLineHeight() throws {
        let standardBody = UIFont.preferredFont(forTextStyle: .body, at: .large)
        let markdown = words.split(separator: " ").enumerated().map { $0.offset.isMultiple(of: 3) ? "^\($0.element)^" : String($0.element) }
            .joined(separator: " ")
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush], at: size)
            let pitch = expectedLines(value: 24.713, font: config.bodyFont, standardFont: standardBody).pitch
            let text = MarkdownRenderer.render(markdown, config: config, options: MarkdownParsingOptions(superscript: true))
            XCTAssertNotNil(text.attribute(MarkdownAttribute.superscript, at: 0, effectiveRange: nil))

            for (engine, lines) in [("TextKit 1", textKit1Lines(of: text)), ("TextKit 2", textKit2Lines(of: text))] {
                XCTAssertGreaterThan(lines.count, 2, "\(engine) \(size.rawValue)")
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, pitch, accuracy: 0.01, "\(engine) \(size.rawValue)")
                }
            }
        }
    }

    func testBothTextKitsSpaceAParagraphOfSuperscriptAlike() throws {
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush], at: size)
            let text = MarkdownRenderer.render("^\(words)^", config: config, options: MarkdownParsingOptions(superscript: true))
            let textKit1 = textKit1Lines(of: text)
            let textKit2 = textKit2Lines(of: text)
            XCTAssertGreaterThan(textKit1.count, 2, size.rawValue)
            XCTAssertEqual(textKit1.map(\.range), textKit2.map(\.range), size.rawValue)
            for (first, second) in zip(textKit1, textKit2) {
                XCTAssertEqual(first.baseline, second.baseline, accuracy: 0.01, size.rawValue)
            }
            let pitches = zip(textKit1, textKit1.dropFirst()).map { $1.baseline - $0.baseline }
            for pitch in pitches.dropFirst() {
                XCTAssertEqual(pitch, pitches[0], accuracy: 0.01, size.rawValue)
            }
        }
    }

    func testALineInAScriptItsFontLacksKeepsRoomForTheSubstituteInBothTextKits() throws {
        let hindi = Array(repeating: "\u{0939}\u{093F}\u{0928}\u{094D}\u{0926}\u{0940} \u{0915}\u{094D}\u{0937}\u{093F}", count: 12)
            .joined(separator: " ")
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush], at: size)
            let substitute = CTFontCreateForString(config.bodyFont, hindi as CFString, CFRange(location: 0, length: 1))
            let substituteHeight = CTFontGetAscent(substitute) + CTFontGetDescent(substitute)
            XCTAssertGreaterThan(substituteHeight, naturalHeight(of: config.bodyFont) + 0.5, size.rawValue)
            let text = MarkdownRenderer.render(hindi, config: config)

            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2, size.rawValue)
                for line in lines {
                    XCTAssertGreaterThanOrEqual(line.height, substituteHeight - 0.01, size.rawValue)
                }
            }
        }
    }

    func testBurmeseAfterSmallInlineCodeKeepsItsLinesApart() throws {
        let smallCode = MarkdownTheme { Code().font(.system(size: 10, design: .monospaced)) }
        let burmese = Array(repeating: "\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}", count: 30).joined(separator: " ")
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush, smallCode], at: size)
            let text = MarkdownRenderer.render("`\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}` \(burmese)", config: config)

            assertLinesPaintApart(text, size.rawValue)
            let textKit1 = textKit1Lines(of: text)
            let textKit2 = textKit2Lines(of: text)
            XCTAssertEqual(textKit1.count, textKit2.count, size.rawValue)
            for (first, second) in zip(textKit1, textKit2) {
                XCTAssertEqual(first.baseline, second.baseline, accuracy: 0.01, size.rawValue)
            }
        }
    }

    /// The substitutes were written into every character from the first Burmese paragraph to the
    /// last, so a paragraph of Chinese, emoji and Hebrew between two Burmese ones lost its body
    /// font to PingFang, Apple Color Emoji and SF Hebrew, and rich-text export grew by a third.
    func testAParagraphBetweenBurmeseParagraphsKeepsItsFonts() throws {
        let config = resolve([.default, flush], at: .large)
        let middle = "\u{4E2D} \u{1F338} \u{05E9}\u{05DC}\u{05D5}\u{05DD}"
        let burmese = Array(repeating: "\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}", count: 3).joined(separator: " ")
        let alone = MarkdownRenderer.render(middle, config: config)
        let between = MarkdownRenderer.render("\(burmese)\n\n\(middle)\n\n\(burmese)", config: config)
        let start = (between.string as NSString).range(of: middle).location
        XCTAssertNotEqual(start, NSNotFound)
        func fonts(of text: NSAttributedString, from location: Int) -> [UIFont?] {
            (0..<(middle as NSString).length).map { text.attribute(.font, at: location + $0, effectiveRange: nil) as? UIFont }
        }

        XCTAssertEqual(fonts(of: between, from: start), fonts(of: alone, from: 0))
        XCTAssertNotEqual(between.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, config.bodyFont)
    }

    /// A substitute that lacked a character of a chunk was asked about the rest of the chunk at
    /// each later character, so a paragraph of 4,030 Japanese characters took 28.55 ms to render
    /// instead of 0.13 ms.
    func testAParagraphOfJapaneseRendersAboutAsFastAsOneOfEnglish() {
        let config = resolve([.default, flush], at: .large)
        let sentence = "\u{4ECA}\u{65E5}\u{306F}\u{516C}\u{5712}\u{3092}\u{6563}\u{6B69}\u{3057}\u{307E}\u{3057}\u{305F}\u{3002}"
            + "\u{685C}\u{304C}\u{54B2}\u{3044}\u{3066}\u{3044}\u{3066}\u{3001}"
            + "\u{3068}\u{3066}\u{3082}\u{304D}\u{308C}\u{3044}\u{3067}\u{3057}\u{305F}\u{3002}"
        let japanese = String(repeating: sentence, count: 130)
        let english = String(String(repeating: "Today I took a walk in the park. ", count: 130).prefix((japanese as NSString).length))

        let ratio = fastestRender(japanese, config: config) / fastestRender(english, config: config)
        XCTAssertLessThan(ratio, 4, "Japanese took \(ratio) times as long as English")
    }

    /// Each emoji between Burmese words ended a range of substitutes, and each range took its
    /// own call to fix, so 1,200 Burmese words with a flower after each took four times as long
    /// to render as with spaces after them.
    func testBurmeseWordsBetweenEmojiRenderAboutAsFastAsBetweenSpaces() {
        let config = resolve([.default, flush], at: .large)
        let word = "\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}"
        let flowers = String(repeating: word + "\u{1F338}", count: 1_200)
        let spaces = String(repeating: word + "  ", count: 1_200)

        let ratio = fastestRender(flowers, config: config) / fastestRender(spaces, config: config)
        XCTAssertLessThan(ratio, 2, "Flowers took \(ratio) times as long as spaces")
    }

    /// The font repair took whole paragraphs and joined paragraphs up to 1,024 characters apart.
    /// Japanese next to a Hindi paragraph, or before a Burmese word in its own paragraph, then
    /// went through the repair too and rendered about ten times slower.
    func testJapaneseNextToAWordThatNeedsASubstituteRendersAboutAsFastAsAlone() {
        let config = resolve([.default, flush], at: .large)
        let sentence = "\u{65E5}\u{672C}\u{8A9E}\u{306E}\u{30C6}\u{30AD}\u{30B9}\u{30C8}\u{3067}\u{3059}\u{3002}"
        let japanese = String(repeating: sentence, count: 367)
        let hindi = "\u{0939}\u{093F}\u{0928}\u{094D}\u{0926}\u{0940}"
        let burmese = "\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}"
        let paragraphs = { (word: String) in (0..<40).map { _ in "\(japanese.prefix(800))\n\n\(word)" }.joined(separator: "\n\n") }
        let afterLongParagraph = { (word: String) in "\(japanese.prefix(4_030)) \(word)" }

        for (label, compose, word) in [("paragraphs", paragraphs, hindi), ("one paragraph", afterLongParagraph, burmese)] {
            let ratio = fastestRender(compose(word), config: config) / fastestRender(compose("word"), config: config)
            XCTAssertLessThan(ratio, 1.5, "\(label) took \(ratio) times as long as with an English word")
        }
    }

    /// A heart with an emoji selector sent its whole paragraph to `fixAttributes(in:)`, which gave
    /// a snowman with a text presentation selector Hiragino Sans, because Menlo lacks the
    /// selector. Core Text draws that snowman in Menlo, and Hiragino Sans widened it from 10.23 to
    /// 17 pt.
    func testACharacterWithATextSelectorKeepsTheFontThatDrawsIt() throws {
        let menlo = MarkdownTheme { Paragraph().font(custom: "Menlo-Regular", size: 17) }
        let config = resolve([.default, flush, menlo], at: .large)
        for markdown in ["\u{2603}\u{FE0E} | X \u{2764}\u{FE0F}", "\u{2603}\u{FE0E}\u{2764}\u{FE0F} | X"] {
            let text = MarkdownRenderer.render(markdown, config: config)
            let bar = (text.string as NSString).range(of: "|").location
            let asked = try XCTUnwrap(text.attribute(.font, at: bar, effectiveRange: nil) as? UIFont)
            let heart = (text.string as NSString).range(of: "\u{2764}", options: .literal).location

            XCTAssertEqual((text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.fontName, asked.fontName, markdown)
            XCTAssertNotEqual((text.attribute(.font, at: heart, effectiveRange: nil) as? UIFont)?.fontName, asked.fontName, markdown)
        }
    }

    /// Keeping the snowman's font copied all of its attributes over the selector after it, so a
    /// link that held only the selector lost it.
    func testATextSelectorInALinkKeepsTheLink() throws {
        let menlo = MarkdownTheme { Paragraph().font(custom: "Menlo-Regular", size: 17) }
        let config = resolve([.default, flush, menlo], at: .large)
        let text = MarkdownRenderer.render("\u{2603}[\u{FE0E}](https://example.com)\u{2764}\u{FE0F}", config: config)
        let selector = (text.string as NSString).range(of: "\u{FE0E}", options: .literal).location

        XCTAssertNotNil(text.attribute(.link, at: selector, effectiveRange: nil))
        XCTAssertEqual((text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.fontName, "Menlo-Regular")
    }

    /// Menlo covers a bare arrow, so the scan skipped an arrow with an emoji presentation
    /// selector, which Core Text draws in Apple Color Emoji. Four such lines in 17 pt Menlo then
    /// sat 19.79 pt apart in TextKit 2 and painted over each other.
    func testAnArrowWithAnEmojiSelectorKeepsItsLinesApart() {
        let menlo = MarkdownTheme { Paragraph().font(custom: "Menlo-Regular", size: 17).lineHeight(19) }
        let config = resolve([.default, flush, menlo], at: .large)
        for first in ["", "\u{1F338} "] {
            let lines = Array(repeating: "\u{2194}\u{FE0F} Resize", count: 4)
            let text = MarkdownRenderer.render(first + lines.joined(separator: "\\\n"), config: config)

            assertLinesPaintApart(text, first)
        }
    }

    /// The scan returned the base of an emoji presentation selector before it looked at the
    /// characters in front of it, so Burmese paragraphs before a heart kept Menlo and their lines
    /// shrank to 19 pt in TextKit 2.
    func testBurmeseBeforeAnEmojiSelectorKeepsItsLinesApart() {
        let menlo = MarkdownTheme { Paragraph().font(custom: "Menlo-Regular", size: 17).lineHeight(19) }
        let config = resolve([.default, flush, menlo], at: .large)
        let burmese = "\u{1019}\u{103C}\u{1014}\u{103A}\u{1019}\u{102C}"
        let markdown = [burmese, burmese, burmese, "\u{2764}\u{FE0F}"].joined(separator: "\u{2029}") + "\n\nNext"
        let text = MarkdownRenderer.render(markdown, config: config)

        assertLinesPaintApart(text, "Burmese before a heart")
    }

    /// Substitutes were picked for the characters that needed them alone. After a heart with a
    /// text presentation selector, a snowman then got a monochrome font, while Core Text draws
    /// it in Apple Color Emoji with the rest of the paragraph around it.
    func testASubstituteIsPickedWithItsParagraphAroundIt() throws {
        let sangam = MarkdownTheme { Paragraph().font(custom: "MyanmarSangamMN", size: 17) }
        let config = resolve([.default, flush, sangam], at: .large)
        let markdown = "\u{1019}\u{1004}\u{103A}\u{1039}\u{1002}\u{101C}\u{102C}\u{1015}\u{102B} \u{2665}\u{FE0E}\u{2603}"
        let text = MarkdownRenderer.render(markdown, config: config)
        let snowman = (text.string as NSString).range(of: "\u{2603}").location
        let asked = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text.string, attributes: [.font: asked]))
        let run = try XCTUnwrap((CTLineGetGlyphRuns(line) as? [CTRun])?.first { run in
            let range = CTRunGetStringRange(run)
            return range.location <= snowman && snowman < range.location + range.length
        })
        let drawn = try XCTUnwrap((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? UIFont)

        let written = try XCTUnwrap(text.attribute(.font, at: snowman, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(written == asked || written.fontName == drawn.fontName, "\(written.fontName) \(drawn.fontName)")
    }

    func testRaisedAndLoweredTextPaintsInsideItsLines() throws {
        let options = MarkdownParsingOptions(superscript: true, subscript: true)
        let shifted = Array(repeating: "~g\u{0323}~ ^\u{1EAE}^ bC", count: 16).joined(separator: " ")
        let hardBroken = alternatingShiftedLines.joined(separator: "\\\n")
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, flush], at: size)
            for markdown in [shifted, hardBroken, "^\(words)^"] {
                assertLinesPaintApart(MarkdownRenderer.render(markdown, config: config, options: options), "\(markdown.prefix(8)) \(size.rawValue)")
            }
        }
    }

    func testRaisedAndLoweredTextPaintsInsideTheLinesOfATableCell() throws {
        let options = MarkdownParsingOptions(superscript: true, subscript: true)
        let cellLines = alternatingShiftedLines.joined(separator: "\u{2028}")
        let config = resolve([.default, MarkdownTheme { Table().font(.body).lineHeight(22) }], at: largest)
        let rendered = MarkdownRenderer.render("| A |\n|---|\n| \(cellLines) |", config: config, options: options)

        let table = try XCTUnwrap(attachments(of: TableAttachment.self, in: rendered).first)
        let cell = try XCTUnwrap(table.model.rows.last?.first).attributedText
        let width = table.layout.columnWidths[0] - table.style.cellPaddingHorizontal * 2
        assertLinesPaintApart(cell, width: width, in: [.stringDrawing], "table cell \(width) pt wide")
    }

    func testPlainLinesBeforeInlineCodeKeepTheThemeLineHeight() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.body).lineHeight(24).marginBottom(0)
            Code().font(.system(.callout, design: .monospaced))
        }
        let config = resolve([.default, theme], at: .large)
        let code = Array(repeating: "code", count: 100).joined(separator: " ")
        let text = MarkdownRenderer.render("\(words) `\(code)`", config: config)

        for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
            let plain = lines.prefix { text.attribute(MarkdownAttribute.inlineCode, at: NSMaxRange($0.range) - 1, effectiveRange: nil) == nil }
            XCTAssertGreaterThan(plain.count, 2)
            for (upper, lower) in zip(plain, plain.dropFirst()) {
                XCTAssertEqual(lower.baseline - upper.baseline, 24, accuracy: 0.01)
            }
        }
    }

    func testALineHeightThemeCodeSetsDirectlyGrowsWithTheFont() throws {
        let config = resolve([.default, MarkdownTheme(content: DirectLineHeightParagraph())], at: largest)
        let expected = expectedLines(
            value: 24,
            font: config.bodyFont,
            standardFont: UIFont.preferredFont(forTextStyle: .body, at: .large)
        )
        XCTAssertGreaterThan(expected.pitch, 60)
        let text = MarkdownRenderer.render(words, config: config)

        for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.baseline - upper.baseline, expected.pitch, accuracy: 0.01)
            }
        }
    }

    func testSubstitutedGlyphsStayInsideTheirLineOfCode() throws {
        let theme = MarkdownTheme {
            CodeBlock().font(.system(.footnote, design: .monospaced)).lineHeight(17)
        }
        let config = resolve([.default, theme], at: largest)
        let codeFont = try XCTUnwrap(config.codeBlock.font)
        let tibetan = "\u{0F67}\u{0F71}\u{0F74}\u{0F83}"
        let substitute = CTFontCreateForString(codeFont, tibetan as CFString, CFRange(location: 0, length: 1))
        let substituteHeight = CTFontGetAscent(substitute) + CTFontGetDescent(substitute)
        XCTAssertGreaterThan(substituteHeight, naturalHeight(of: codeFont))
        let code = (1...6).map { $0.isMultiple(of: 2) ? "\(tibetan) \(tibetan)" : "let a = \($0)" }.joined(separator: "\n")

        let wrapping = MarkdownRenderer.render("```\n\(code)\n```", config: config)
        for lines in [textKit1Lines(of: wrapping), textKit2Lines(of: wrapping)] {
            let codeLines = lines.filter { wrapping.attribute(MarkdownAttribute.codeBlock, at: $0.range.location, effectiveRange: nil) != nil }
            XCTAssertEqual(codeLines.count, 6)
            for (upper, lower) in zip(codeLines, codeLines.dropFirst()) {
                XCTAssertGreaterThanOrEqual(lower.baseline - upper.baseline, substituteHeight - 0.01)
            }
        }

        let scrollable = MarkdownRenderer.render("```\n\(code)\n```", config: config, codeBlockLayout: .scrollable)
        let attachment = try XCTUnwrap(attachments(of: CodeBlockAttachment.self, in: scrollable).first)
        let lines = textKit2Lines(of: attachment.attributedCode, width: 10_000)
        let last = try XCTUnwrap(lines.last)
        let lastText = attachment.attributedCode.attributedSubstring(from: last.range)
        let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(lastText), .useGlyphPathBounds)
        XCTAssertLessThanOrEqual(last.baseline - ink.minY, attachment.layout.codeSize.height + 0.01)
    }

    /// The grid of code took only its fonts' heights, so the dot below a g in the code's own font
    /// painted into the next line.
    func testACombiningMarkInCodePaintsInsideItsLine() throws {
        let theme = MarkdownTheme { CodeBlock().lineHeight(19) }
        let code = ["g\u{0323}", "let", "g\u{0323}"].joined(separator: "\n")
        for size in [UIContentSizeCategory.large, largest] {
            let config = resolve([.default, theme], at: size)
            let scrollable = MarkdownRenderer.render("```\n\(code)\n```", config: config, codeBlockLayout: .scrollable)
            let attachment = try XCTUnwrap(attachments(of: CodeBlockAttachment.self, in: scrollable).first)
            assertLinesPaintApart(attachment.attributedCode, "code at \(size.rawValue)")
        }
    }

    func testMergingAResolvedConfigurationKeepsHowItsLineHeightsScale() throws {
        let theme = MarkdownTheme {
            Paragraph().font(.title2).lineHeight(28).marginBottom(0)
        }
        let resolved = resolve([theme], at: largest)
        var merged = resolve([.default], at: largest)
        merged.merge(resolved)

        let alone = textKit2Lines(of: MarkdownRenderer.render(words, config: resolved))
        let combined = textKit2Lines(of: MarkdownRenderer.render(words, config: merged))
        XCTAssertGreaterThan(alone.count, 2)
        XCTAssertEqual(alone.count, combined.count)
        XCTAssertGreaterThan(alone[1].baseline - alone[0].baseline, 60)
        for (one, other) in zip(alone, combined) {
            XCTAssertEqual(one.baseline, other.baseline, accuracy: 0.01)
        }
    }

    func testAFontSetAfterTheThemeResolvesKeepsTheThemeLineHeight() throws {
        let theme = [MarkdownTheme(content: ScaledHelveticaParagraph()), MarkdownTheme { Paragraph().lineHeight(24) }]
        let helvetica = try XCTUnwrap(resolve(theme, at: .extraExtraExtraLarge).paragraph.font)
        for size in [UIContentSizeCategory.large, .extraExtraLarge, .extraExtraExtraLarge, largest] {
            var config = resolve(theme, at: size)
            config.paragraph.font = helvetica
            let text = MarkdownRenderer.render(words, config: config)

            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2)
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, 24, accuracy: 0.01, size.rawValue)
                }
            }
        }
    }

    func testAPreferredFontSetAfterTheThemeResolvesScalesTheLineHeight() throws {
        let body = UIFont.preferredFont(forTextStyle: .body, at: largest)
        let expected = expectedLines(value: 24, font: body, standardFont: UIFont.preferredFont(forTextStyle: .body, at: .large))
        XCTAssertGreaterThan(expected.pitch, 60)
        var built = resolve([.default], at: largest)
        built.paragraph = ElementStyle(font: body, marginBottom: 0, lineHeight: 24)
        var assigned = resolve([.default, MarkdownTheme { Paragraph().lineHeight(24).marginBottom(0) }], at: largest)
        assigned.paragraph.font = body

        for (name, config) in [("built", built), ("assigned", assigned)] {
            let text = MarkdownRenderer.render(words, config: config)
            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2, name)
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, expected.pitch, accuracy: 0.01, name)
                }
            }
        }
    }

    func testAFontTheThemeGivesAtEveryTextSizeKeepsTheLineHeightItGives() {
        let body = UIFont.preferredFont(forTextStyle: .body, at: largest)
        let expected = expectedLines(value: 72, font: body, standardFont: body)
        let config = resolve([MarkdownTheme(content: SameFontParagraph(font: body, lineHeight: 72))], at: largest)
        let text = MarkdownRenderer.render(words, config: config)

        for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
            XCTAssertGreaterThan(lines.count, 2)
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                XCTAssertEqual(lower.baseline - upper.baseline, expected.pitch, accuracy: 0.01)
            }
        }
    }

    func testALineHeightAThemeWorksOutForEachTextSizeAppliesAsGiven() throws {
        let theme = MarkdownTheme(content: FlooredLineHeightParagraph())
        for size in [UIContentSizeCategory.large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge] {
            let config = resolve([theme], at: size)
            let lineHeight = try XCTUnwrap(config.paragraph.lineHeight)
            let text = MarkdownRenderer.render(words, config: config)

            for lines in [textKit1Lines(of: text), textKit2Lines(of: text)] {
                XCTAssertGreaterThan(lines.count, 2)
                for (upper, lower) in zip(lines, lines.dropFirst()) {
                    XCTAssertEqual(lower.baseline - upper.baseline, lineHeight, accuracy: 0.01, size.rawValue)
                }
            }
        }
    }

    func testADiscardedRenderKeepsNothingTheThemeMadeAlive() {
        let made = MadeObjects()
        let theme = MarkdownTheme(content: TrackedColorParagraph(made: made))
        autoreleasepool {
            for _ in 0..<3 {
                let config = resolve([.default, theme], at: largest)
                _ = MarkdownRenderer.render(words, config: config)
            }
        }
        XCTAssertGreaterThanOrEqual(made.objects.count, 6)
        XCTAssertTrue(made.objects.allSatisfy { $0.value == nil })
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
            config.paragraph.marginBottom = 0
        }
    }

    /// A paragraph whose line height the theme derives from the body font at each text size, as
    /// themes did before the renderer scaled line heights.
    private struct TraitLineHeightParagraph: MarkdownThemeContent {
        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
            config.paragraph.font = font
            config.paragraph.lineHeight = ceil(font.lineHeight) + 2
            config.paragraph.marginBottom = 0
        }
    }

    /// A paragraph whose line height theme code sets directly, as a value at the default text size.
    private struct DirectLineHeightParagraph: MarkdownThemeContent {
        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            config.paragraph.lineHeight = 24
            config.paragraph.marginBottom = 0
        }
    }

    /// A paragraph whose line height the theme works out for each text size, with a floor that
    /// holds at the smaller sizes, so it equals the value at the default size at several sizes.
    /// A paragraph in one font and line height at every text size.
    private struct SameFontParagraph: MarkdownThemeContent {
        let font: UIFont
        let lineHeight: CGFloat

        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            config.paragraph.font = font
            config.paragraph.lineHeight = lineHeight
            config.paragraph.marginBottom = 0
        }
    }

    private struct FlooredLineHeightParagraph: MarkdownThemeContent {
        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
            config.paragraph.font = font
            config.paragraph.lineHeight = max(30, ceil(font.lineHeight) + 2)
            config.paragraph.scalesLineHeightWithFont = false
            config.paragraph.marginBottom = 0
        }
    }

    /// The objects that a theme made, held weakly.
    private final class MadeObjects {
        var objects: [WeakObject] = []
    }

    private struct WeakObject {
        weak var value: AnyObject?
    }

    private final class Token {}

    /// A paragraph whose color holds an object the theme makes each time it resolves.
    private struct TrackedColorParagraph: MarkdownThemeContent {
        let made: MadeObjects

        func apply(to config: inout MarkdownStyleConfiguration, traitCollection: UITraitCollection) {
            let token = Token()
            made.objects.append(WeakObject(value: token))
            config.paragraph.foregroundColor = UIColor { _ in
                withExtendedLifetime(token) { .label }
            }
            config.paragraph.lineHeight = 24
            config.paragraph.marginBottom = 0
        }
    }

    /// The ascent and descent of `font`, the height a line of it needs to keep its glyphs apart.
    private func naturalHeight(of font: UIFont) -> CGFloat {
        font.ascender - font.descender
    }

    /// The shortest of seven renders of `markdown`, in seconds.
    private func fastestRender(_ markdown: String, config: MarkdownStyleConfiguration) -> Double {
        (0..<7).map { _ in
            let start = CFAbsoluteTimeGetCurrent()
            _ = MarkdownRenderer.render(markdown, config: config)
            return CFAbsoluteTimeGetCurrent() - start
        }.min() ?? 0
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

    /// The ways the library draws text.
    private enum TextDrawing: String {
        case textKit1 = "TextKit 1"
        case textKit2 = "TextKit 2"
        /// The way a table cell draws its text.
        case stringDrawing = "string drawing"
    }

    /// Asserts that no two adjacent lines of `text` paint the same pixel. In a text engine, it also
    /// asserts that the first line paints nothing above the top of the text, where a text view
    /// clips it. A table cell draws into its padding there instead.
    private func assertLinesPaintApart(
        _ text: NSAttributedString,
        width: CGFloat = 300,
        in drawings: [TextDrawing] = [.textKit1, .textKit2],
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for drawing in drawings {
            let lines = paintedLines(of: text, width: width, drawnWith: drawing)
            let label = "\(drawing.rawValue) \(message)"
            XCTAssertGreaterThan(lines.count, 2, label, file: file, line: line)
            if drawing != .stringDrawing {
                XCTAssertGreaterThanOrEqual(lines.first?.top ?? 0, -0.01, label, file: file, line: line)
            }
            for (upper, lower) in zip(lines, lines.dropFirst()) {
                let shared = zip(upper.alpha, lower.alpha).reduce(0) { $0 + ($1.0 > 0 && $1.1 > 0 ? 1 : 0) }
                XCTAssertEqual(shared, 0, label, file: file, line: line)
            }
        }
    }

    /// The pixels that one line of text paints.
    private struct PaintedLine {
        /// The alpha of each pixel, row by row, at 2x scale.
        let alpha: [UInt8]
        /// The topmost painted point, in the coordinates of the text.
        let top: CGFloat
    }

    /// The pixels that each line of `text` paints at `width`, except lines that hold only a line
    /// break. A layout manager holds its text storage weakly, so each drawing keeps the storage
    /// alive. String drawing has no line of its own to draw, so it draws the whole text with every
    /// other line clear, and takes the lines that TextKit 1 breaks.
    private func paintedLines(of text: NSAttributedString, width: CGFloat, drawnWith drawing: TextDrawing) -> [PaintedLine] {
        let margin: CGFloat = 100
        let scale: CGFloat = 2
        var draws: [(NSRange, (CGContext) -> Void)] = []
        var height: CGFloat = 0
        if drawing == .textKit2 {
            let storage = NSTextContentStorage()
            let manager = NSTextLayoutManager()
            let container = NSTextContainer(size: CGSize(width: width, height: 0))
            container.lineFragmentPadding = 0
            manager.textContainer = container
            storage.addTextLayoutManager(manager)
            storage.attributedString = text
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                height = max(height, fragment.layoutFragmentFrame.maxY)
                let start = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
                for line in fragment.textLineFragments {
                    let origin = CGPoint(
                        x: fragment.layoutFragmentFrame.minX + line.typographicBounds.minX,
                        y: fragment.layoutFragmentFrame.minY + line.typographicBounds.minY
                    )
                    let range = NSRange(location: start + line.characterRange.location, length: line.characterRange.length)
                    draws.append((range, { context in withExtendedLifetime(storage) { line.draw(at: origin, in: context) } }))
                }
                return true
            }
        } else {
            let storage = NSTextStorage(attributedString: text)
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            height = manager.usedRect(for: container).height
            manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, _, _, glyphs, _ in
                let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                guard drawing == .stringDrawing else {
                    draws.append((range, { _ in withExtendedLifetime(storage) { manager.drawGlyphs(forGlyphRange: glyphs, at: .zero) } }))
                    return
                }
                let alone = NSMutableAttributedString(attributedString: text)
                alone.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: 0, length: range.location))
                let after = NSRange(location: range.upperBound, length: text.length - range.upperBound)
                alone.addAttribute(.foregroundColor, value: UIColor.clear, range: after)
                let bounds = CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
                draws.append((range, { _ in alone.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil) }))
            }
        }
        let pixelWidth = Int(width * scale)
        let pixelHeight = Int((height + margin * 2) * scale)
        return draws.filter { Self.holdsText($0.0, in: text) }.map { _, draw in
            var pixels = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
            pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: pixelWidth * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return }
                context.translateBy(x: 0, y: CGFloat(pixelHeight))
                context.scaleBy(x: scale, y: -scale)
                context.translateBy(x: 0, y: margin)
                UIGraphicsPushContext(context)
                draw(context)
                UIGraphicsPopContext()
            }
            let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
            let firstRow = alpha.firstIndex { $0 > 0 }.map { $0 / pixelWidth } ?? pixelHeight
            return PaintedLine(alpha: alpha, top: CGFloat(firstRow) / scale - margin)
        }
    }

    /// The lines that TextKit 1 lays out at `width`, except lines that hold only a line break.
    /// TextKit 1 places a raised glyph above the baseline, so the baseline adds back the
    /// first glyph's baseline offset.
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
            let first = manager.characterIndexForGlyph(at: lineGlyphs.location)
            let offset = (text.attribute(.baselineOffset, at: first, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0
            let baseline = rect.minY + manager.location(forGlyphAt: lineGlyphs.location).y + offset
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
