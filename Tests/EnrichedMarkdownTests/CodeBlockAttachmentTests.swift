import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class CodeBlockAttachmentTests: XCTestCase {
    private let python = "```python\ndef f():\n    return 1 + 2  # note\n```"
    private let code = "def f():\n    return 1 + 2  # note"
    private var config: MarkdownStyleConfiguration!
    private var window: UIWindow?

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    private func render(_ markdown: String, layout: MarkdownCodeBlockLayout = .scrollable) -> NSAttributedString {
        renderWithSourceMap(markdown, layout: layout).text
    }

    private func renderWithSourceMap(_ markdown: String, layout: MarkdownCodeBlockLayout = .scrollable) -> RenderedMarkdown {
        MarkdownRenderer.render(
            markdown, config: config, options: .commonMark, imageRequestHeaders: [:], plugins: [], codeBlockLayout: layout
        )
    }

    private func attachments(in rendered: NSAttributedString) -> [CodeBlockAttachment] {
        var found: [CodeBlockAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let code = value as? CodeBlockAttachment { found.append(code) }
        }
        return found
    }

    private func hasCodeBlockAttribute(_ rendered: NSAttributedString) -> Bool {
        var found = false
        rendered.enumerateAttribute(MarkdownAttribute.codeBlock, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if MarkdownAttributeValue.boolValue(from: value) { found = true }
        }
        return found
    }

    // MARK: - Rendering

    func testWrappingIsTheDefault() {
        let rendered = MarkdownRenderer.render(python, config: config)
        XCTAssertTrue(attachments(in: rendered).isEmpty)
        XCTAssertTrue(hasCodeBlockAttribute(rendered))
    }

    func testScrollableRendersOneAttachmentWithoutTheCodeBlockAttribute() {
        let rendered = render("before\n\n\(python)\n\nafter")
        let found = attachments(in: rendered)

        XCTAssertEqual(found.count, 1)
        XCTAssertFalse(hasCodeBlockAttribute(rendered))
        XCTAssertTrue(rendered.string.contains("before"))
        XCTAssertTrue(rendered.string.contains("after"))
        XCTAssertFalse(rendered.string.contains("def f()"))

        let attachment = found[0]
        XCTAssertEqual(attachment.code, code)
        XCTAssertEqual(attachment.language, "python")
        XCTAssertEqual(attachment.displayLanguage, "Python")
        XCTAssertEqual(attachment.fenceCharacter, "`")
        XCTAssertEqual(attachment.attributedCode.string, code)
    }

    func testAttributedCodeCarriesTheBlockFontAndColorOnFixedLines() {
        config = MarkdownStyleConfiguration.resolve(layers: [.default, MarkdownTheme {
            CodeBlock()
                .font(size: 13, design: .monospaced)
                .foregroundStyle(.red)
                .lineHeight(22)
                .padding(10)
        }], traitCollection: UITraitCollection(userInterfaceStyle: .light))
        guard let attachment = attachments(in: render(python)).first else { return XCTFail("no attachment") }

        let attributes = attachment.attributedCode.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual((attributes[.font] as? UIFont)?.pointSize, 13)
        XCTAssertEqual(attributes[.foregroundColor] as? UIColor, config.codeBlock.foregroundColor)
        let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
        XCTAssertEqual(paragraph?.minimumLineHeight, 22)
        XCTAssertEqual(paragraph?.maximumLineHeight, 22)
        XCTAssertEqual(paragraph?.lineBreakMode, .byClipping)
        XCTAssertEqual(paragraph?.baseWritingDirection, .leftToRight)

        let layout = attachment.layout
        XCTAssertLessThanOrEqual(layout.codeSize.height, 44, "measured, not 2 x 22: a baseline offset shortens TextKit 2 fragments")
        XCTAssertGreaterThanOrEqual(layout.codeSize.height, 2 * attachment.style.font.lineHeight)
        XCTAssertEqual(layout.contentInset, 10 + attachment.style.borderWidth)
        XCTAssertEqual(layout.totalHeight, layout.headerHeight + layout.contentInset * 2 + layout.codeSize.height)
    }

    func testHeaderForegroundStyleTintsTheLabelAndButton() throws {
        config = MarkdownStyleConfiguration.resolve(layers: [.default, MarkdownTheme {
            CodeBlock().headerForegroundStyle(.red)
        }], traitCollection: UITraitCollection(userInterfaceStyle: .light))
        let attachment = try XCTUnwrap(attachments(in: render(python)).first)
        XCTAssertEqual(attachment.style.headerTextColor, config.codeBlock.headerForegroundColor)
        let textView = laidOutTextView(showing: render(python))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        XCTAssertEqual(try XCTUnwrap(view.firstSubview(of: UILabel.self)).textColor, config.codeBlock.headerForegroundColor)
        XCTAssertEqual(try XCTUnwrap(view.firstSubview(of: UIButton.self)).tintColor, config.codeBlock.headerForegroundColor)
    }

    func testLongLinesAreNotWrapped() {
        let longLine = String(repeating: "x", count: 400)
        guard let attachment = attachments(in: render("```\n\(longLine)\n```")).first else {
            return XCTFail("no attachment")
        }
        XCTAssertLessThan(attachment.layout.codeSize.height, attachment.style.font.lineHeight * 2)
        XCTAssertGreaterThan(attachment.layout.codeSize.width, 1000)
    }

    func testNaturalLineHeightsFollowTheTallestGlyph() throws {
        let plain = try XCTUnwrap(attachments(in: render("```\nabc\nabc\n```")).first)
        let emoji = try XCTUnwrap(attachments(in: render("```\nabc\n\u{1F600}\u{1F600}\n```")).first)
        let paragraph = plain.attributedCode.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.maximumLineHeight, 0)
        XCTAssertGreaterThanOrEqual(emoji.layout.codeSize.height, plain.layout.codeSize.height)
    }

    func testEmptyBlockHasNoCodeRowAndNoVoiceOverElement() throws {
        let rendered = render("before\n\n```\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        XCTAssertEqual(attachment.code, "")
        XCTAssertEqual(attachment.layout.codeSize.height, 0)
        XCTAssertEqual(attachment.layout.totalHeight, attachment.layout.headerHeight + attachment.layout.contentInset * 2)
        XCTAssertEqual(MarkdownAccessibilityElementBuilder.specs(for: rendered).map(\.label), ["before"])
    }

    func testTrailingBlankLinesAreDropped() {
        XCTAssertEqual(attachments(in: render("```\nx\n\n\n```")).first?.code, "x")
    }

    func testIndentedBlockHasNoLanguageAndRefencesWithBackticks() throws {
        let attachment = try XCTUnwrap(attachments(in: render("para\n\n    let a = 1\n    let b = 2\n")).first)
        XCTAssertNil(attachment.language)
        XCTAssertEqual(attachment.code, "let a = 1\nlet b = 2")
        XCTAssertEqual(attachment.markdownText(), "```\nlet a = 1\nlet b = 2\n```")
    }

    func testBlockInsideABlockquoteKeepsTheQuoteContext() throws {
        let rendered = render("> quote\n>\n> ```js\n> let a = 1;\n> ```")
        let location = (rendered.string as NSString).range(of: "\u{FFFC}").location
        XCTAssertNotEqual(location, NSNotFound)
        let attrs = rendered.attributes(at: location, effectiveRange: nil)
        XCTAssertNotNil(attrs[MarkdownAttribute.blockquoteDepth])
        XCTAssertEqual(attachments(in: rendered).first?.code, "let a = 1;")
    }

    func testUnknownLanguageIsCapitalizedAndMissingLanguageIsNil() {
        XCTAssertEqual(attachments(in: render("```foo\nx\n```")).first?.displayLanguage, "Foo")
        XCTAssertEqual(attachments(in: render("```TSX\nx\n```")).first?.displayLanguage, "TSX")
        XCTAssertEqual(attachments(in: render("```sh\nx\n```")).first?.displayLanguage, "Shell")
        let bare = attachments(in: render("```\nx\n```")).first
        XCTAssertNil(bare?.language)
        XCTAssertNil(bare?.displayLanguage)
    }

    func testDisplayNamesComeFromTheSharedTable() {
        XCTAssertEqual(CodeBlockLanguageNames.displayName(for: "cs"), "C#")
        XCTAssertEqual(CodeBlockLanguageNames.displayName(for: "objectivec"), "Objective-C")
        XCTAssertEqual(CodeBlockLanguageNames.displayName(for: "YML"), "YAML")
        XCTAssertEqual(CodeBlockLanguageNames.displayName(for: "zig"), "Zig")
        XCTAssertEqual(CodeBlockLanguageNames.displayName(for: ""), "")
    }

    func testBlockInsideAListItemStaysAnAttachment() {
        let rendered = render("- item\n\n  ```js\n  let a = 1;\n  ```\n- next")
        XCTAssertEqual(attachments(in: rendered).first?.code, "let a = 1;")
        XCTAssertTrue(rendered.string.contains("next"))
        let location = (rendered.string as NSString).range(of: "\u{FFFC}").location
        let attrs = rendered.attributes(at: location, effectiveRange: nil)
        XCTAssertNil(attrs[MarkdownAttribute.listItemNumber])
        XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.headIndent ?? 0, 0)
    }

    // MARK: - Copy

    func testMarkdownTextRestoresTheFence() {
        XCTAssertEqual(attachments(in: render(python)).first?.markdownText(), python)
        XCTAssertEqual(attachments(in: render("~~~\nx\n~~~")).first?.markdownText(), "~~~\nx\n~~~")
        XCTAssertEqual(attachments(in: render("```\n```")).first?.markdownText(), "```\n```")
        XCTAssertEqual(
            attachments(in: render("````md\n```js\nx\n```\n````")).first?.markdownText(),
            "````md\n```js\nx\n```\n````"
        )
    }

    func testCopyAsMarkdownReconstructsTheBlock() {
        let rendered = renderWithSourceMap("before\n\n\(python)\n\nafter")
        let markdown = MarkdownExtractor.markdown(
            for: NSRange(location: 0, length: rendered.text.length),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: nil
        )
        XCTAssertEqual(markdown?.trimmingCharacters(in: .newlines), "before\n\n\(python)\n\nafter")
    }

    func testPartialSelectionSpanningTheBlockSlicesTheSource() {
        let source = "first line\n\n\(python)\n\nlast line"
        let rendered = renderWithSourceMap(source)
        let string = rendered.text.string as NSString
        let start = string.range(of: "line").location
        let end = NSMaxRange(string.range(of: "last"))
        let markdown = MarkdownExtractor.markdown(
            for: NSRange(location: start, length: end - start),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source
        )
        XCTAssertEqual(markdown, "line\n\n\(python)\n\nlast")
    }

    func testPlainTextAndHTMLFlavorsCarryTheCode() {
        let rendered = renderWithSourceMap("before\n\n```html\n<b>&</b>\n```\n\nafter")
        let full = NSRange(location: 0, length: rendered.text.length)
        let plain = MarkdownTextView.plainText(of: rendered.text, in: full)
        XCTAssertTrue(plain.hasPrefix("before\n"), plain)
        XCTAssertTrue(plain.contains("\n<b>&</b>\n"), plain)
        XCTAssertFalse(plain.contains("\u{FFFC}"), plain)

        let html = MarkdownHTMLGenerator.generateHTML(from: rendered.text, sourceMap: rendered.sourceMap, in: full, config: config)
        XCTAssertTrue(html.contains("<pre dir=\"ltr\""), html)
        XCTAssertTrue(html.contains("&lt;b&gt;&amp;&lt;/b&gt;</code></pre>"), html)
    }

    // MARK: - Accessibility

    func testBlockIsOneElementWithTheCopyActionAndLanguage() {
        let specs = MarkdownAccessibilityElementBuilder.specs(for: render("before\n\n\(python)"))
        XCTAssertEqual(specs.count, 2)
        XCTAssertEqual(specs[1].kind, .codeBlock(copyAction: "Copy code", language: "python"))
        XCTAssertEqual(specs[1].label, code)
    }

    func testVoiceOverCopyActionCopiesAndReportsTheLanguage() throws {
        let textView = MarkdownTextView()
        let pasteboard = UIPasteboard.withUniqueName()
        textView.pasteboard = pasteboard
        var copies: [CodeBlockCopy] = []
        textView.onCodeBlockCopy = { copies.append($0) }
        textView.setMarkdownAttributedText(render(python))

        let element = try XCTUnwrap(textView.accessibilityElements?.first as? UIAccessibilityElement)
        let action = try XCTUnwrap(element.accessibilityCustomActions?.first)
        XCTAssertEqual(action.name, "Copy code")
        XCTAssertTrue(action.actionHandler?(action) ?? false)
        XCTAssertEqual(pasteboard.string, code)
        XCTAssertEqual(copies, [CodeBlockCopy(code: code, language: "python")])
    }

    // MARK: - View

    private func laidOutTextView(showing rendered: NSAttributedString) -> MarkdownTextView {
        let textView = MarkdownTextView()
        textView.styleConfig = config
        textView.frame = CGRect(x: 0, y: 0, width: 380, height: 10)
        textView.setMarkdownAttributedText(rendered)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 1000))
        window.addSubview(textView)
        window.makeKeyAndVisible()
        self.window = window
        let fitted = textView.sizeThatFits(CGSize(width: 380, height: CGFloat.greatestFiniteMagnitude))
        textView.frame.size.height = fitted.height
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        textView.layoutIfNeeded()
        return textView
    }

    func testProviderViewIsInstalledAndSizedToTheLayout() throws {
        let rendered = render("before\n\n\(python)\n\nafter")
        let textView = laidOutTextView(showing: rendered)
        let view = try XCTUnwrap(
            textView.firstSubview(of: CodeBlockAttachmentView.self),
            "an undeclared UTI, nil contents or a viewProvider override breaks the install silently"
        )
        let attachment = try XCTUnwrap(attachments(in: rendered).first)

        XCTAssertEqual(view.bounds.width, 380)
        XCTAssertEqual(view.bounds.height, attachment.layout.totalHeight)
        let label = try XCTUnwrap(view.firstSubview(of: UILabel.self))
        XCTAssertEqual(label.text, "Python")
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        XCTAssertFalse(scrollView.isScrollEnabled)
    }

    func testTheSameViewSurvivesALayoutPass() throws {
        let textView = laidOutTextView(showing: render(python))
        let before = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        textView.setNeedsLayout()
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        let after = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        XCTAssertTrue(before === after)
    }

    func testLongPressLiftsADrawnCopyAndHidesThePanel() throws {
        let textView = laidOutTextView(showing: render(python))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let interaction = try XCTUnwrap(view.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
        let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil, actionProvider: nil)
        let preview = try XCTUnwrap(view.contextMenuInteraction(interaction, previewForHighlightingMenuWithConfiguration: configuration))
        XCTAssertTrue(preview.view is CodeBlockLiftView)
        XCTAssertEqual(preview.view.bounds.size, view.bounds.size)
        XCTAssertNotNil(preview.parameters.visiblePath)

        view.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: nil)
        XCTAssertEqual(view.alpha, 0)
        let image = UIGraphicsImageRenderer(bounds: preview.view.bounds).image { preview.view.layer.render(in: $0.cgContext) }
        XCTAssertNotNil(image.cgImage)

        view.removeFromSuperview()
        XCTAssertNil(view.contextMenuInteraction(interaction, previewForDismissingMenuWithConfiguration: configuration))
    }

    // MARK: - Highlighting

    /// Coloring the first letter of each `ffi` splits its ligature.
    func testLastGlyphOfPartlyColoredLigaturesIsReachable() throws {
        try assertLastGlyphIsReachable(
            Array(repeating: "ffi", count: 20).joined(separator: " "),
            font: XCTUnwrap(UIFont(name: "HoeflerText-Regular", size: 30)),
            colored: (0..<20).map { NSRange(location: $0 * 4, length: 1) }
        )
    }

    /// Coloring only the digit puts a color boundary inside each keycap sequence.
    func testLastGlyphOfKeycapsWithColoredDigitsIsReachable() throws {
        try assertLastGlyphIsReachable(
            Array(repeating: "1\u{FE0F}\u{20E3}", count: 20).joined(separator: " "),
            colored: (0..<20).map { NSRange(location: $0 * 4, length: 1) }
        )
    }

    func testLastGlyphOfColoredDidotTimestampsIsReachable() throws {
        try assertLastGlyphIsReachable(
            Array(repeating: "11:11", count: 20).joined(separator: " "),
            font: XCTUnwrap(UIFont(name: "Didot", size: 30)),
            colored: (0..<20).map { NSRange(location: $0 * 6, length: 5) }
        )
    }

    /// Coloring the alef of each word splits the ligature the word forms.
    func testLastGlyphOfPartlyColoredArabicIsReachable() throws {
        try assertLastGlyphIsReachable(
            "// " + Array(repeating: "\u{0627}\u{0644}\u{0644}\u{0647}", count: 20).joined(separator: " "),
            colored: (0..<20).map { NSRange(location: 3 + $0 * 5, length: 1) }
        )
    }

    func testUnhighlightedArabicKeepsTheFontsShaping() throws {
        let comment = "// " + Array(repeating: "\u{0627}\u{0644}\u{0644}\u{0647}", count: 20).joined(separator: " ")
        let attachment = try XCTUnwrap(attachments(in: render("```\n\(comment)\n```")).first)
        let shaped = NSAttributedString(string: comment, attributes: [.font: attachment.style.font]).size()
        XCTAssertEqual(attachment.layout.codeSize.width, ceil(shaped.width), accuracy: 1)
    }

    private func assertLastGlyphIsReachable(
        _ code: String,
        font: UIFont? = nil,
        colored ranges: [NSRange],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        if let font { config.codeBlock.font = font }
        let rendered = MarkdownRenderer.render(
            "```swift\n\(code)\n```",
            config: config,
            codeBlockLayout: .scrollable,
            codeHighlighter: RangeHighlighter(ranges: ranges)
        )
        let attachment = try XCTUnwrap(attachments(in: rendered).first, file: file, line: line)
        XCTAssertEqual(redRuns(in: attachment.attributedCode), ranges.count, file: file, line: line)

        let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self), file: file, line: line)
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self), file: file, line: line)
        let codeView = try XCTUnwrap(view.firstSubview(of: CodeBlockContentView.self), file: file, line: line)
        scrollView.contentOffset.x = max(scrollView.contentSize.width - scrollView.bounds.width, 0)

        let lastGlyphEnd = expectedCodeOrigin(of: attachment).x + selectionEnd(of: codeView.textLayout)
        XCTAssertLessThanOrEqual(lastGlyphEnd, scrollView.bounds.maxX, "beyond the scroll limit", file: file, line: line)
        assertPaneShowsTheText(of: attachment, in: scrollView, file: file, line: line)
    }

    private func redRuns(in text: NSAttributedString) -> Int {
        var count = 0
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value as? UIColor == .systemRed { count += 1 }
        }
        return count
    }

    private func selectionEnd(of textLayout: CodeBlockTextLayout) -> CGFloat {
        let layoutManager = textLayout.layoutManager
        layoutManager.ensureLayout(for: layoutManager.documentRange)
        var end: CGFloat = 0
        layoutManager.enumerateTextSegments(in: layoutManager.documentRange, type: .standard, options: []) { _, frame, _, _ in
            end = max(end, frame.maxX)
            return true
        }
        return end
    }

    // MARK: - Overhanging glyphs

    func testTrailingItalicOverhangIsPainted() throws {
        try assertPaintsWhatTheTextPaints("// f", font: XCTUnwrap(UIFont(name: "TimesNewRomanPS-ItalicMT", size: 30)))
    }

    func testAccentAboveTheFirstLineIsPainted() throws {
        try assertPaintsWhatTheTextPaints("// \u{1EA4}", font: XCTUnwrap(UIFont(name: "HoeflerText-Regular", size: 30)))
    }

    func testTrailingItalicOverhangIsPaintedAtTheScrollEnd() throws {
        try assertPaintsWhatTheTextPaints(
            "// " + Array(repeating: "italic", count: 8).joined(separator: " ") + " f",
            font: XCTUnwrap(UIFont(name: "TimesNewRomanPS-ItalicMT", size: 30)),
            scrolledToEnd: true
        )
    }

    func testTrailingItalicOverhangPaintsPastThePadding() throws {
        config.codeBlock.padding = 1
        try assertPaintsWhatTheTextPaints("// f", font: XCTUnwrap(UIFont(name: "TimesNewRomanPS-ItalicMT", size: 30)))
    }

    func testLongSecondLinePaintsAtTheScrollEnd() throws {
        try assertPaintsWhatTheTextPaints(
            "x\n" + String(repeating: "w", count: 120) + "Z",
            font: .monospacedSystemFont(ofSize: 14, weight: .regular),
            scrolledToEnd: true
        )
    }

    func testNarrowBlockDrawsOnlyItsCode() throws {
        let digits = Array(repeating: "1", count: 39).joined(separator: "\n")
        let spaces = String(repeating: " ", count: 80)
        let fixtures = [
            Array(repeating: "1", count: 100).joined(separator: "\n"),
            "\(digits)\n\(spaces)",
            "\(digits)\n1\(spaces)",
            "\(digits)\u{2028}\(spaces)",
            "\(digits)\n\u{6771}\u{4EAC}\(spaces)"
        ]
        for code in fixtures {
            let rendered = render("~~~\n\(code)\n~~~")
            let attachment = try XCTUnwrap(attachments(in: rendered).first)
            let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self))
            let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
            let codeView = try XCTUnwrap(view.firstSubview(of: CodeBlockContentView.self))
            XCTAssertLessThan(attachment.layout.codeSize.width * 4, scrollView.bounds.width)
            XCTAssertLessThanOrEqual(codeView.frame.width, attachment.layout.codeSize.width + attachment.layout.contentInset * 2)
            assertPaneShowsTheText(of: attachment, in: scrollView)
        }
    }

    func testWideLineBelowTheTileLeavesItNarrow() throws {
        let narrow = try XCTUnwrap(attachments(in: render("~~~\n1\n~~~")).first).layout.codeSize.width
        let lines = Array(repeating: "1", count: 199) + [String(repeating: "W", count: 160)]
        for separator in ["\n", "\u{2028}"] {
            let rendered = render("~~~\n\(lines.joined(separator: separator))\n~~~")
            let attachment = try XCTUnwrap(attachments(in: rendered).first)
            let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self))
            let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
            let codeView = try XCTUnwrap(view.firstSubview(of: CodeBlockContentView.self))
            XCTAssertTrue(scrollView.isScrollEnabled)
            XCTAssertLessThan(codeView.frame.maxY, attachment.layout.codeSize.height)
            XCTAssertLessThanOrEqual(codeView.frame.width, narrow + attachment.layout.contentInset * 2)
            assertPaneShowsTheText(of: attachment, in: scrollView)
        }
    }

    func testThousandsOfBrokenLinesReachTextKitAsParagraphs() throws {
        for line in ["1", "\u{05D0}"] {
            for lineBreak in ["\u{2028}", "\u{0085}", "\u{000C}"] {
                let code = Array(repeating: line, count: 3000).joined(separator: lineBreak)
                let attachment = try XCTUnwrap(attachments(in: render("~~~\n\(code)\n~~~")).first)
                XCTAssertEqual(attachment.attributedCode.string, code)
                let textLayout = CodeBlockTextLayout(attributedCode: attachment.attributedCode)
                var paragraphs = 0
                textLayout.layoutManager.textContentManager?.enumerateTextElements(from: nil) { _ in
                    paragraphs += 1
                    return true
                }
                XCTAssertEqual(paragraphs, 3000)
            }
        }
    }

    func testAddingALineLeavesTheLinesAboveInPlace() throws {
        config.codeBlock.lineHeight = 20
        let word = "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"
        let comment = "  " + Array(repeating: word, count: 8).joined(separator: " ")
        let lines = ["    \(word)", " 123 - \(word)"] + Array(repeating: comment, count: 18)
        let shorter = try secondLineInk(of: lines.joined(separator: "\u{2028}"))
        let longer = try secondLineInk(of: (lines + [comment]).joined(separator: "\u{2028}"))
        XCTAssertFalse(shorter.isNull)
        XCTAssertEqual(longer, shorter, accuracy: 0.5)
    }

    /// What the pane shows on the second line of the code.
    private func secondLineInk(of code: String) throws -> CGRect {
        let rendered = render("~~~\n\(code)\n~~~")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        scrollView.firstSubview(of: CodeBlockContentView.self)?.layer.displayIfNeeded()
        let lineHeight = try XCTUnwrap(config.codeBlock.lineHeight)
        let line = CGRect(x: 0, y: expectedCodeOrigin(of: attachment).y + lineHeight, width: scrollView.bounds.width, height: lineHeight)
        return inkBounds(size: line.size, scale: scrollView.contentScaleFactor) { context in
            context.translateBy(x: -line.minX, y: -line.minY)
            scrollView.layer.render(in: context)
        }
    }

    func testTrailingWhitespaceAddsNoWidth() throws {
        let digits = Array(repeating: "1", count: 39).joined(separator: "\n")
        let spaces = String(repeating: " ", count: 80)
        let fixtures = [
            ("\(digits)\n\(spaces)", "\(digits)\n1"),
            ("\(digits)\n1\(spaces)", "\(digits)\n1"),
            ("\(digits)\u{2028}\(spaces)", "\(digits)\u{2028}1")
        ]
        for (code, reference) in fixtures {
            let block = try XCTUnwrap(attachments(in: render("~~~\n\(code)\n~~~")).first)
            let expected = try XCTUnwrap(attachments(in: render("~~~\n\(reference)\n~~~")).first)
            XCTAssertEqual(block.layout.codeSize, expected.layout.codeSize)
            let size = CodeBlockTextLayout(attributedCode: block.attributedCode).size
            let expectedSize = CodeBlockTextLayout(attributedCode: expected.attributedCode).size
            XCTAssertEqual(size.width, expectedSize.width, accuracy: 0.5)
            XCTAssertEqual(size.height, expectedSize.height)
        }
    }

    func testOghamSpaceMarksArePainted() throws {
        try assertPaintsWhatTheTextPaints(String(repeating: "\u{1680}", count: 12), font: .monospacedSystemFont(ofSize: 14, weight: .regular))
    }

    /// Menlo has no `你`, so another font draws it.
    func testSubstitutedGlyphIsPainted() throws {
        try assertPaintsWhatTheTextPaints("你", font: XCTUnwrap(UIFont(name: "Menlo-Regular", size: 40)))
    }

    /// The line height is shorter than the font, so the quote paints above its own line.
    func testQuoteAboveItsOwnLineIsPainted() throws {
        config.codeBlock.lineHeight = 16
        try assertPaintsWhatTheTextPaints("    \n\"", font: XCTUnwrap(UIFont(name: "Menlo-Regular", size: 30)))
    }

    /// The digits on the second line take their direction from the Arabic above,
    /// so the second line reads from right to left.
    func testArabicAboveALineSeparatorOrdersTheLineBelow() throws {
        let word = "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"
        try assertPaintsWhatTheTextPaints("    \(word)\u{2028} 123 - \(word)", font: .monospacedSystemFont(ofSize: 14, weight: .regular))
    }

    func testHebrewLinesJoinedByALineSeparatorArePainted() throws {
        let line = String(repeating: " ", count: 20) + "\u{05D0}"
        try assertPaintsWhatTheTextPaints("\(line)\u{2028}\(line)", font: .monospacedSystemFont(ofSize: 14, weight: .regular))
    }

    /// Checks that the block has room for every pixel of the text, and that
    /// the pane shows it.
    private func assertPaintsWhatTheTextPaints(
        _ code: String,
        font: UIFont,
        scrolledToEnd: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        config.codeBlock.font = font
        let rendered = render("```\n\(code)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first, file: file, line: line)
        let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self), file: file, line: line)
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self), file: file, line: line)
        XCTAssertEqual(scrollView.isScrollEnabled, scrolledToEnd, file: file, line: line)
        if scrolledToEnd {
            scrollView.contentOffset.x = scrollView.contentSize.width - scrollView.bounds.width
        }

        let content = CGRect(origin: .zero, size: scrollView.contentSize)
        let painted = ink(of: attachment, within: content.insetBy(dx: -100, dy: -100), scale: scrollView.contentScaleFactor)
        XCTAssertTrue(content.insetBy(dx: -1, dy: -1).contains(painted), "\(painted) outside \(content)", file: file, line: line)
        assertPaneShowsTheText(of: attachment, in: scrollView, file: file, line: line)
    }

    /// Compares the four outer edges of the ink in the part of the pane that
    /// the window shows with those of the unclipped text in the same part.
    private func assertPaneShowsTheText(
        of attachment: CodeBlockAttachment,
        in scrollView: UIScrollView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        scrollView.firstSubview(of: CodeBlockContentView.self)?.layer.displayIfNeeded()
        let scale = scrollView.contentScaleFactor
        var visible = scrollView.bounds
        if let window = scrollView.window {
            visible = visible.intersection(scrollView.convert(window.bounds, from: window))
        }
        let shown = inkBounds(size: visible.size, scale: scale) { context in
            context.translateBy(x: -visible.minX, y: -visible.minY)
            scrollView.layer.render(in: context)
        }
        .offsetBy(dx: visible.minX, dy: visible.minY)

        let drawn = ink(of: attachment, within: visible, scale: scale)
        XCTAssertFalse(drawn.isNull, "no text in the pane", file: file, line: line)
        XCTAssertEqual(shown.minX, drawn.minX, accuracy: 1, "left edge", file: file, line: line)
        XCTAssertEqual(shown.minY, drawn.minY, accuracy: 1, "top edge", file: file, line: line)
        XCTAssertEqual(shown.maxX, drawn.maxX, accuracy: 1, "right edge", file: file, line: line)
        XCTAssertEqual(shown.maxY, drawn.maxY, accuracy: 1, "bottom edge", file: file, line: line)
    }

    private func expectedCodeOrigin(of attachment: CodeBlockAttachment) -> CGPoint {
        let inset = attachment.style.padding + attachment.style.borderWidth
        return CGPoint(x: max(inset - ceil(attachment.style.borderWidth), 0), y: inset)
    }

    /// Draws the code as written with a TextKit 2 stack of its own.
    private func ink(of attachment: CodeBlockAttachment, within area: CGRect, scale: CGFloat) -> CGRect {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byClipping
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = attachment.attributedCode
        let origin = expectedCodeOrigin(of: attachment)
        return inkBounds(size: area.size, scale: scale) { context in
            context.translateBy(x: origin.x - area.minX, y: origin.y - area.minY)
            layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
                return true
            }
        }
        .offsetBy(dx: area.minX, dy: area.minY)
    }

    /// The smallest rectangle, in points, around the pixels that `draw` covers.
    private func inkBounds(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGRect {
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        guard width > 0, height > 0, let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return .null }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return .null }
        var minX = width, minY = height, maxX = -1, maxY = -1
        for row in 0..<height {
            for column in 0..<width where data[(row * width + column) * 4 + 3] > 0 {
                minX = min(minX, column)
                maxX = max(maxX, column)
                minY = min(minY, row)
                maxY = max(maxY, row)
            }
        }
        guard maxX >= 0 else { return .null }
        return CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX + 1), height: CGFloat(maxY - minY + 1))
            .applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    }

    func testWideCodeScrollsSideways() throws {
        let longLine = String(repeating: "x", count: 400)
        let textView = laidOutTextView(showing: render("```\n\(longLine)\n```"))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        XCTAssertTrue(scrollView.isScrollEnabled)
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width)
    }

    func testLongBlockDrawsATileThatFollowsTheScrollView() throws {
        let code = (1...400).map { "line \($0)" }.joined(separator: "\n")
        let rendered = render("```\n\(code)\n```")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let scrollView = UIScrollView(frame: window.bounds)
        window.addSubview(scrollView)
        window.makeKeyAndVisible()
        self.window = window
        let textView = MarkdownTextView()
        textView.styleConfig = config
        textView.frame = CGRect(x: 0, y: 0, width: 390, height: 10)
        textView.setMarkdownAttributedText(rendered)
        scrollView.addSubview(textView)
        let height = textView.sizeThatFits(CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
        textView.frame.size.height = height
        scrollView.contentSize = CGSize(width: 390, height: height)
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))

        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let pane = try XCTUnwrap(view.firstSubview(of: CodeBlockContentView.self))
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        XCTAssertGreaterThan(attachment.layout.codeSize.height, 4000)
        XCTAssertLessThanOrEqual(pane.frame.height, 844 + CodeBlockAttachmentView.tileMargin * 2)
        XCTAssertLessThan(pane.frame.minY, attachment.layout.contentInset + attachment.style.font.lineHeight)
        XCTAssertEqual(pane.frame.minY - pane.bounds.minY, attachment.layout.contentInset)

        scrollView.contentOffset = CGPoint(x: 0, y: 3000)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertGreaterThan(pane.frame.minY, 1000)
        XCTAssertEqual(pane.bounds.origin.y, pane.frame.minY - attachment.layout.contentInset)
    }

    func testScrollOffsetSurvivesARerender() throws {
        let longLine = String(repeating: "x", count: 400)
        let textView = laidOutTextView(showing: render("```\n\(longLine)\n```"))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        scrollView.contentOffset = CGPoint(x: 120, y: 0)
        scrollView.delegate?.scrollViewDidScroll?(scrollView)

        let rerendered = render("```\n\(longLine)\n```")
        textView.setMarkdownAttributedText(rerendered)
        XCTAssertEqual(attachments(in: rerendered).first?.preservedContentOffset.x, 120)
    }

    func testScrollOffsetsCarryBetweenBlocksOfTheSameKind() throws {
        let longLine = String(repeating: "x", count: 400)
        let first = render("```\n\(longLine)\n```")
        let scrolled = try XCTUnwrap(attachments(in: first).first)
        scrolled.preservedContentOffset = CGPoint(x: 120, y: 0)
        let textView = MarkdownTextView()
        textView.setMarkdownAttributedText(first)

        let second = render("| A | B |\n|---|---|\n| 1 | 2 |\n\n```\n\(longLine)\n```")
        textView.setMarkdownAttributedText(second)
        XCTAssertEqual(attachments(in: second).first?.preservedContentOffset.x, 120)
        var table: TableAttachment?
        second.enumerateAttribute(.attachment, in: NSRange(location: 0, length: second.length)) { value, _, _ in
            if let found = value as? TableAttachment { table = found }
        }
        XCTAssertEqual(try XCTUnwrap(table).preservedContentOffset, .zero)
    }

    func testOutwardPanYieldsOnlyWhenSettledAtTheLeadingEdge() {
        let yield = HorizontalBlockScrollView.shouldYieldOutwardPan
        XCTAssertTrue(yield(0, 0, false, CGPoint(x: 10, y: 2)))
        XCTAssertFalse(yield(0, 0, false, CGPoint(x: -10, y: 2)))
        XCTAssertFalse(yield(0, 0, false, CGPoint(x: 3, y: 10)))
        XCTAssertFalse(yield(40, 0, false, CGPoint(x: 10, y: 0)))
        XCTAssertFalse(yield(0, 0, true, CGPoint(x: 10, y: 0)))
    }

    func testCopyButtonCopiesThroughTheHostTextView() throws {
        let textView = laidOutTextView(showing: render(python))
        let pasteboard = UIPasteboard.withUniqueName()
        textView.pasteboard = pasteboard
        var copies: [CodeBlockCopy] = []
        textView.onCodeBlockCopy = { copies.append($0) }

        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        XCTAssertTrue(view.enclosingMarkdownTextView() === textView)
        let button = try XCTUnwrap(view.firstSubview(of: UIButton.self))
        let action = try XCTUnwrap(button.actions(forTarget: view, forControlEvent: .touchUpInside)?.first)
        _ = view.perform(NSSelectorFromString(action))

        XCTAssertEqual(pasteboard.string, code)
        XCTAssertEqual(copies, [CodeBlockCopy(code: code, language: "python")])
    }

    func testCopyButtonAcceptsTapsAroundItsIcon() throws {
        let textView = laidOutTextView(showing: render(python))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let button = try XCTUnwrap(view.firstSubview(of: UIButton.self))
        XCTAssertLessThan(button.bounds.width, CodeBlockCopyButton.minimumTapTarget)
        let beside = CGPoint(x: button.frame.minX - 4, y: button.frame.midY)
        let below = CGPoint(x: button.frame.midX, y: button.frame.maxY + 4)
        let far = CGPoint(x: button.frame.minX - 40, y: button.frame.midY)
        XCTAssertTrue(view.hitTest(beside, with: nil) === button)
        XCTAssertTrue(view.hitTest(below, with: nil) === button)
        XCTAssertFalse(view.hitTest(far, with: nil) === button)
    }
}

private struct RangeHighlighter: MarkdownCodeHighlighter {
    var ranges: [NSRange]

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        ranges.map { MarkdownCodeHighlight(range: $0, color: .systemRed) }
    }
}
