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
        XCTAssertEqual(layout.codeSize.height, 44)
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
        XCTAssertNotNil(view.firstSubview(of: CodeBlockContentView.self), file: file, line: line)
        scrollView.contentOffset.x = max(scrollView.contentSize.width - scrollView.bounds.width, 0)

        let lastGlyphEnd = expectedCodeOrigin(of: attachment).x + selectionEnd(of: attachment.attributedCode)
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

    private func selectionEnd(of code: NSAttributedString) -> CGFloat {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = code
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

    /// The tile of indented code starts at its first glyph, so the indentation costs no memory.
    func testTheTileOfIndentedCodeStartsAtItsFirstGlyph() throws {
        let indentation = String(repeating: " ", count: 24)
        let rendered = render("~~~\n\(indentation)let a = 1\n\(indentation)let b = 2\n~~~")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let view = try XCTUnwrap(laidOutTextView(showing: rendered).firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        let codeView = try XCTUnwrap(view.firstSubview(of: CodeBlockContentView.self))
        let indentationWidth = NSAttributedString(string: indentation, attributes: [.font: attachment.style.font]).size().width
        XCTAssertGreaterThan(codeView.frame.minX, expectedCodeOrigin(of: attachment).x + indentationWidth - 2)
        assertPaneShowsTheText(of: attachment, in: scrollView)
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

    func testThousandsOfBrokenLinesAreSeparateLines() throws {
        for line in ["1", "\u{05D0}"] {
            for lineBreak in ["\u{2028}", "\u{0085}", "\u{000C}"] {
                let code = Array(repeating: line, count: 3000).joined(separator: lineBreak)
                let attachment = try XCTUnwrap(attachments(in: render("~~~\n\(code)\n~~~")).first)
                XCTAssertEqual(attachment.attributedCode.string, code)
                XCTAssertEqual(attachment.lines.count, 3000)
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
            let size = block.lines.size
            let expectedSize = expected.lines.size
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
        guard let bitmap = Bitmap(size: size, scale: scale, draw: draw) else { return .null }
        var minX = bitmap.width, minY = bitmap.height, maxX = -1, maxY = -1
        for row in 0..<bitmap.height {
            for column in 0..<bitmap.width where bitmap.alpha(column, row) > 0 {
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

    /// How differently the pane shows `area` than the unclipped text, as
    /// `Bitmap.difference(from:)` counts it.
    private func paneDifference(
        of attachment: CodeBlockAttachment,
        in scrollView: UIScrollView,
        within area: CGRect,
        reference: ReferenceText
    ) -> Double {
        displayAll(scrollView.layer)
        let scale = scrollView.traitCollection.displayScale
        let origin = expectedCodeOrigin(of: attachment)
        guard
            let shown = Bitmap(size: area.size, scale: scale, draw: { context in
                context.translateBy(x: -area.minX, y: -area.minY)
                scrollView.layer.render(in: context)
            }),
            let drawn = Bitmap(size: area.size, scale: scale, draw: { context in
                context.translateBy(x: origin.x - area.minX, y: origin.y - area.minY)
                reference.draw(in: context, from: area.minY - origin.y - 100, to: area.maxY - origin.y + 100)
            })
        else { return 1 }
        return shown.difference(from: drawn)
    }

    private func displayAll(_ layer: CALayer) {
        layer.displayIfNeeded()
        layer.sublayers?.forEach(displayAll)
    }

    /// The code laid out once by a TextKit 2 stack of its own.
    private final class ReferenceText {
        private let contentStorage = NSTextContentStorage()
        private let layoutManager = NSTextLayoutManager()

        init(_ code: NSAttributedString) {
            let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byClipping
            layoutManager.textContainer = container
            contentStorage.addTextLayoutManager(layoutManager)
            contentStorage.attributedString = code
            layoutManager.ensureLayout(for: layoutManager.documentRange)
        }

        var height: CGFloat {
            layoutManager.usageBoundsForTextContainer.height
        }

        /// Draws the lines between `minY` and `maxY` of the code in a context whose origin is the code's top left.
        func draw(in context: CGContext, from minY: CGFloat, to maxY: CGFloat) {
            let start = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: max(minY, 0)))?.rangeInElement.location
            layoutManager.enumerateTextLayoutFragments(from: start, options: []) { fragment in
                guard fragment.layoutFragmentFrame.minY < maxY else { return false }
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
                return true
            }
        }
    }

    /// The premultiplied RGBA pixels of what `draw` paints in `size` points at `scale`.
    private struct Bitmap {
        let width: Int
        let height: Int
        private let pixels: [UInt8]

        init?(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) {
            width = Int(ceil(size.width * scale))
            height = Int(ceil(size.height * scale))
            guard width > 0, height > 0, let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            UIGraphicsPushContext(context)
            draw(context)
            UIGraphicsPopContext()
            guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            pixels = Array(UnsafeBufferPointer(start: data, count: width * height * 4))
        }

        func alpha(_ column: Int, _ row: Int) -> UInt8 {
            pixels[(row * width + column) * 4 + 3]
        }

        /// The number of pixels at which the two bitmaps differ, divided by the
        /// number of the reference's inked pixels, or 1 when the reference has
        /// no ink. A pixel differs unless each bitmap has a pixel within one
        /// pixel of it whose red, green, blue and alpha are each within
        /// `tolerance`, which allows for antialiasing. Ink that only this
        /// bitmap has counts too, so the result can pass 1. A glyph that moves
        /// by more than a pixel, or changes color, does not match.
        func difference(from reference: Bitmap, tolerance: Int = 48) -> Double {
            precondition(width == reference.width && height == reference.height)
            var differing = 0
            var ink = 0
            for row in 0..<height {
                for column in 0..<width {
                    let offset = (row * width + column) * 4
                    let shownAlpha = pixels[offset + 3]
                    let drawnAlpha = reference.pixels[offset + 3]
                    if drawnAlpha > 0 { ink += 1 }
                    guard shownAlpha > 0 || drawnAlpha > 0 else { continue }
                    let isEqual = (0..<4).allSatisfy { pixels[offset + $0] == reference.pixels[offset + $0] }
                    guard !isEqual else { continue }
                    if !reference.hasPixel(near: column, row, like: self, at: offset, tolerance: tolerance)
                        || !hasPixel(near: column, row, like: reference, at: offset, tolerance: tolerance) {
                        differing += 1
                    }
                }
            }
            return ink > 0 ? Double(differing) / Double(ink) : 1
        }

        private func hasPixel(near column: Int, _ row: Int, like other: Bitmap, at offset: Int, tolerance: Int) -> Bool {
            for neighborRow in max(row - 1, 0)...min(row + 1, height - 1) {
                for neighborColumn in max(column - 1, 0)...min(column + 1, width - 1) {
                    let neighbor = (neighborRow * width + neighborColumn) * 4
                    if (0..<4).allSatisfy({ abs(Int(pixels[neighbor + $0]) - Int(other.pixels[offset + $0])) <= tolerance }) {
                        return true
                    }
                }
            }
            return false
        }

        /// The red, green and blue of the first fully opaque pixel.
        var firstOpaqueColor: [UInt8]? {
            stride(from: 0, to: pixels.count, by: 4).first { pixels[$0 + 3] == 255 }.map { Array(pixels[$0..<$0 + 3]) }
        }
    }

    func testWideCodeScrollsSideways() throws {
        let longLine = String(repeating: "x", count: 400)
        let textView = laidOutTextView(showing: render("```\n\(longLine)\n```"))
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        XCTAssertTrue(scrollView.isScrollEnabled)
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width)
    }

    /// A text view in a scroll view the size of the window, the way a chat shows a long message.
    private func scrolledTextView(
        showing rendered: NSAttributedString,
        height: CGFloat = 844,
        clipsToBounds: Bool = true
    ) -> (textView: MarkdownTextView, scrollView: UIScrollView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: height))
        scrollView.clipsToBounds = clipsToBounds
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
        return (textView, scrollView)
    }

    /// The part of the pane that the window shows.
    private func visiblePart(of pane: UIScrollView) throws -> CGRect {
        let window = try XCTUnwrap(pane.window)
        return pane.bounds.intersection(pane.convert(window.bounds, from: window))
    }

    func testLongBlockDrawsATileThatFollowsTheScrollView() throws {
        let code = (1...400).map { "line \($0)" }.joined(separator: "\n")
        let rendered = render("```\n\(code)\n```")
        let (textView, scrollView) = scrolledTextView(showing: rendered)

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

    func testJumpingToTheEndOfALongBlockShowsItsLinesInPlace() throws {
        let words = ["let", "value", "\u{540D}\u{524D}", "\u{0418}\u{043C}\u{044F}", "\u{1F642}", "\"quoted\"", "{", "}", "=>"]
        let code = (1...1000).map { index in
            (0..<(index % 11)).map { words[($0 * 3 + index) % words.count] }.joined(separator: " ")
        }.joined(separator: "\n")
        let rendered = render("```\n\(code)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let (textView, outer) = scrolledTextView(showing: rendered)
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let pane = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))

        outer.contentOffset.y = view.frame.maxY - outer.bounds.height
        let visible = try visiblePart(of: pane)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: visible, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// The line height is shorter than the font, so each quote paints into the
    /// line above. The quotes of the line below a tile paint into the tile.
    func testQuotesBelowTheTileArePaintedWhileScrolling() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 30))
        config.codeBlock.lineHeight = 16
        let rendered = render("```\n\(Array(repeating: "\"\" \"\"", count: 200).joined(separator: "\n"))\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let reference = ReferenceText(attachment.attributedCode)
        let (textView, outer) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))

        var worst = 0.0
        for offset in 0..<450 {
            outer.contentOffset.y = CGFloat(offset)
            let visible = try visiblePart(of: pane)
            let bottom = CGRect(x: visible.minX, y: visible.maxY - 40, width: visible.width, height: 40)
            worst = max(worst, paneDifference(of: attachment, in: pane, within: bottom, reference: reference))
        }
        XCTAssertLessThan(worst, 0.02)
    }

    /// Thousands of lines below a long Hebrew line used to make the block
    /// shape the Hebrew line as left-to-right text and draw its pieces in
    /// the wrong order.
    func testRightToLeftLineKeepsItsOrderAboveThousandsOfLines() throws {
        let letters = Array("\u{05D0}\u{05D1}\u{05D2}\u{05D3}\u{05D4}\u{05D5}\u{05D6}\u{05D7}\u{05D8}\u{05D9}\u{05DB}")
        let hebrew = String((0..<685).map { $0 % 6 == 5 ? " " : letters[($0 * 7 + $0 / 11) % letters.count] })
        let code = hebrew + "\n" + Array(repeating: "let value = 1", count: 1600).joined(separator: "\n")
        let rendered = render("```\n\(code)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        let visible = try visiblePart(of: pane)
        let firstLines = CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: 60)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: firstLines, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// Times New Roman has leading, which TextKit adds below each line after
    /// the line height limits apply.
    func testLinesOfAFontWithLeadingSitWhereTextKitPutsThem() throws {
        let font = try XCTUnwrap(UIFont(name: "TimesNewRomanPSMT", size: 18))
        XCTAssertGreaterThan(font.leading, 0)
        config.codeBlock.font = font
        config.codeBlock.lineHeight = 20
        let rendered = render("```\n\(Array(repeating: "Agx|", count: 12).joined(separator: "\n"))\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let reference = ReferenceText(attachment.attributedCode)
        XCTAssertEqual(attachment.lines.size.height, reference.height, accuracy: 0.01)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        XCTAssertLessThan(try paneDifference(of: attachment, in: pane, within: visiblePart(of: pane), reference: reference), 0.02)
    }

    /// A long line keeps its glyphs from the render, so the tab stops there
    /// must be where TextKit puts them.
    func testTextAfterATabAtTheEndOfALongLineStaysInPlace() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 14))
        let rendered = render("```\n\(String(repeating: "x", count: 1200)) \tXYZ\tABC\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        XCTAssertGreaterThan(attachment.attributedCode.length, CodeBlockLines.longLineLength)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        pane.contentOffset.x = pane.contentSize.width - pane.bounds.width
        let visible = try visiblePart(of: pane)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: visible, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// Core Text raises an accent on a capital above a lowercase letter's
    /// accent, and a long line must keep that height from the render.
    func testACombiningMarkInALongLineDrawsAsTextKitDrawsIt() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 14))
        let line = String(repeating: "a", count: 1200) + "Q\u{0301}" + String(repeating: "a", count: 40)
        let rendered = render("```\n\(line)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let markX = CTLineGetOffsetForStringIndex(CTLineCreateWithAttributedString(attachment.attributedCode), 1200, nil)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        pane.contentOffset.x = markX - 100
        let visible = try visiblePart(of: pane)
        let around = CGRect(x: expectedCodeOrigin(of: attachment).x + markX - 12, y: visible.minY, width: 40, height: 50)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: around, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// A cut at the start of a run used to shape the rest of the line on its
    /// own. In Hoefler Text the joiners after it then moved 152 glyphs by
    /// 1.44 pt.
    func testGlyphsAfterARunStartStayWhereTheWholeLinePutsThem() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "HoeflerText-Regular", size: 30))
        let line = "\u{0915}\u{093F}" + String(repeating: "a", count: 252) + "a\u{200D}ba\u{200D}b" + String(repeating: "a", count: 150)
        let rendered = render("```\n\(line)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let joinerX = CTLineGetOffsetForStringIndex(CTLineCreateWithAttributedString(attachment.attributedCode), 256, nil)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        pane.contentOffset.x = joinerX
        let visible = try visiblePart(of: pane)
        let after = CGRect(x: visible.minX, y: visible.minY, width: min(visible.width, 200), height: min(visible.height, 60))
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: after, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// The `ff` ligature belongs to the first `f`, so measuring only the
    /// glyphs of the last character used to leave the ligature's ink past
    /// the scroll limit.
    func testATrailingLigatureStaysWithinTheScrollRange() throws {
        config.codeBlock.padding = 0
        try assertPaintsWhatTheTextPaints(
            String(repeating: "x", count: 50) + "ff ",
            font: XCTUnwrap(UIFont(name: "HoeflerText-Italic", size: 64)),
            scrolledToEnd: true
        )
    }

    /// Each line of 1,000 that alternate an indented Arabic word and a
    /// number before one takes its direction from the lines around it, so
    /// a cold tile at the end must draw them as the whole paragraph sets
    /// them. Shaping each line on its own moves the numbers.
    func testTheLastTileOfAParagraphThatAlternatesArabicAndNumbersDrawsAsTextKitDrawsIt() throws {
        let word = "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"
        let code = (0..<1000).map { $0.isMultiple(of: 2) ? "    \(word)" : " 123 - \(word)" }.joined(separator: "\u{2028}")
        let rendered = render("```\n\(code)\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let (textView, outer) = scrolledTextView(showing: rendered)
        let view = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let pane = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        outer.contentOffset.y = view.frame.maxY - outer.bounds.height
        let visible = try visiblePart(of: pane)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: visible, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// Core Text reports PingFang's glyph boxes too far right, so a tile that started at the
    /// box cut the left of a CJK glyph after indentation.
    func testAnIndentedPingFangGlyphKeepsItsLeftEdge() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "PingFangSC-Regular", size: 40))
        let rendered = render("```\n    \u{4F60}\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        let visible = try visiblePart(of: pane)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: visible, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// A damma that is the first glyph of its line used to lose its rise
    /// and draw on the baseline.
    func testAMarkThatIsTheFirstGlyphOfItsLineKeepsItsRise() throws {
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 30))
        let rendered = render("```\n\u{0645}\u{064F}\n```")
        let attachment = try XCTUnwrap(attachments(in: rendered).first)
        let (textView, _) = scrolledTextView(showing: rendered)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        let visible = try visiblePart(of: pane)
        XCTAssertLessThan(paneDifference(of: attachment, in: pane, within: visible, reference: ReferenceText(attachment.attributedCode)), 0.02)
    }

    /// A redraw used to shape the tile's short lines again, and a block kept
    /// its last tile's lines after it left the window.
    func testATileReusesItsShortLinesNeverShapesALongOneAndLetsThemGoWithTheWindow() throws {
        let code = (["let a = 1", String(repeating: "b", count: 1200)] + (0..<10).map { "let c\($0) = \($0)" }).joined(separator: "\n")
        let textView = laidOutTextView(showing: render("```\n\(code)\n```"))
        let codeView = try XCTUnwrap(textView.firstSubview(of: CodeBlockContentView.self))
        codeView.layer.displayIfNeeded()
        let first = codeView.shapedLines
        XCTAssertEqual(Set(first.keys), Set([0] + Array(2..<12)))

        let typesetters = CodeBlockShapedText.typesetterCount.withLock { $0 }
        codeView.setNeedsDisplay()
        codeView.layer.displayIfNeeded()
        XCTAssertEqual(CodeBlockShapedText.typesetterCount.withLock { $0 }, typesetters)
        XCTAssertEqual(Set(codeView.shapedLines.keys), Set(first.keys))
        for (index, line) in first {
            XCTAssertTrue(codeView.shapedLines[index]?.line === line.line, "line \(index)")
        }
        XCTAssertTrue(codeView.paintedLines.contains(1))

        textView.removeFromSuperview()
        XCTAssertTrue(codeView.shapedLines.isEmpty)
    }

    /// If the enclosing scroll view had scrolled a block out of sight, the
    /// block kept its tile's lines while the window still covered it.
    func testATileLetsItsLinesGoWhenTheEnclosingScrollViewHidesIt() throws {
        let code = (0..<12).map { "let c\($0) = \($0)" }.joined(separator: "\n")
        let after = Array(repeating: "A paragraph after the block.", count: 40).joined(separator: "\n\n")
        let (textView, scrollView) = scrolledTextView(showing: render("```\n\(code)\n```\n\n\(after)"))
        scrollView.frame.size.height = 160
        let codeView = try XCTUnwrap(textView.firstSubview(of: CodeBlockContentView.self))
        codeView.layer.displayIfNeeded()
        XCTAssertFalse(codeView.shapedLines.isEmpty)

        let block = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let blockBottom = scrollView.convert(block.bounds, from: block).maxY
        scrollView.contentOffset.y = blockBottom + 10
        XCTAssertTrue(codeView.shapedLines.isEmpty)
    }

    /// A draw that was pending when the block scrolled out of sight shaped the tile's lines
    /// again and kept them, and the block drew nothing new when it came back.
    func testAPendingDrawWhileTheBlockIsHiddenShapesNothing() throws {
        let code = (0..<12).map { "let c\($0) = \($0)" }.joined(separator: "\n")
        let after = Array(repeating: "A paragraph after the block.", count: 40).joined(separator: "\n\n")
        let (textView, scrollView) = scrolledTextView(showing: render("```\n\(code)\n```\n\n\(after)"))
        scrollView.frame.size.height = 160
        let codeView = try XCTUnwrap(textView.firstSubview(of: CodeBlockContentView.self))
        codeView.layer.displayIfNeeded()
        let block = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let blockBottom = scrollView.convert(block.bounds, from: block).maxY

        codeView.setNeedsDisplay()
        scrollView.contentOffset.y = blockBottom + 10
        let typesetters = CodeBlockShapedText.typesetterCount.withLock { $0 }
        codeView.layer.displayIfNeeded()
        XCTAssertEqual(CodeBlockShapedText.typesetterCount.withLock { $0 }, typesetters)
        XCTAssertTrue(codeView.shapedLines.isEmpty)

        scrollView.contentOffset.y = 0
        codeView.layer.displayIfNeeded()
        XCTAssertFalse(codeView.shapedLines.isEmpty)
    }

    /// A scroll view that does not clip, as SwiftUI's scrollClipDisabled() makes it, still
    /// shows a block below its bounds, and the block used to draw none of its lines there.
    func testABlockBelowAScrollViewThatDoesNotClipDrawsItsLines() throws {
        let before = Array(repeating: "A paragraph before the block.", count: 8).joined(separator: "\n\n")
        let code = (0..<12).map { "let c\($0) = \($0)" }.joined(separator: "\n")
        let shown = render("\(before)\n\n```\n\(code)\n```")
        let (textView, scrollView) = scrolledTextView(showing: shown, height: 160, clipsToBounds: false)
        let block = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        XCTAssertGreaterThan(scrollView.convert(block.bounds, from: block).minY, 200)

        scrollView.contentOffset.y = 1
        let codeView = try XCTUnwrap(textView.firstSubview(of: CodeBlockContentView.self))
        XCTAssertEqual(codeView.paintedLines.count, 12)
        codeView.setNeedsDisplay()
        codeView.layer.displayIfNeeded()
        let ink = inkBounds(size: codeView.bounds.size, scale: 2) { codeView.layer.render(in: $0) }
        XCTAssertGreaterThan(ink.height, codeView.bounds.height / 2)
    }

    /// Twenty-two stacked accents paint more than a line above their own
    /// line, so a tile that ends above the line still shows them.
    func testStackedMarksPaintIntoATileThatEndsAboveTheirLine() throws {
        try assertStackedMarksPaintAboveTheirLine(after: Array(repeating: " ", count: 30))
    }

    /// By default Core Text limits its work on a long string. A typesetter
    /// over the whole block then stacked the marks lower than TextKit does.
    func testStackedMarksBelowLongLinesPaintIntoATileThatEndsAboveTheirLine() throws {
        let line = String(repeating: " ", count: 40) + String(repeating: "x", count: 360)
        try assertStackedMarksPaintAboveTheirLine(after: Array(repeating: line, count: 50))
    }

    /// A long paragraph with right-to-left text is shaped as one, so its
    /// typesetter needs the same unbounded layout.
    func testStackedMarksAtTheEndOfALongRightToLeftParagraphPaintAboveTheirLine() throws {
        let line = String(repeating: " ", count: 40) + String(repeating: "x", count: 360)
        let lines = [line + "\u{05D0}"] + Array(repeating: line, count: 49)
        try assertStackedMarksPaintAboveTheirLine(after: lines, separator: "\u{2028}")
    }

    /// Printable ASCII in Menlo or the system monospaced font gets the default typesetter, which
    /// sets a long line faster. Its limit on a long string must then move none of the glyphs.
    /// Thonburi passed a check for kerning tables, yet the limit left out its ligatures, so any
    /// other font, a feature setting or an attribute that shapes text gets the unbounded one.
    func testLongPrintableASCIIShapesAsTheUnboundedTypesetterShapesIt() throws {
        let json = "[" + (1...1000).map { "{\"id\":\($0),\"name\":\"Na \($0) Imy\",\"tag\":\"ok\",\"ok\":true}" }.joined(separator: ",") + "]"
        let printable = (0..<24_000).map { index -> String in
            if index % 97 == 96 { return "\n" }
            if index % 37 == 36 { return "\t" }
            return String(UnicodeScalar(UInt8(0x20 + index % 95)))
        }.joined()
        let menlo = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 13))
        let system = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let italic = try XCTUnwrap(UIFont.monospacedSystemFont(ofSize: 13, weight: .bold).fontDescriptor.withSymbolicTraits(.traitItalic))
        let fonts = [menlo, try XCTUnwrap(UIFont(name: "Menlo-BoldItalic", size: 13)), system, UIFont(descriptor: italic, size: 13)]
        for font in fonts {
            for string in [json, printable] {
                let text = NSAttributedString(string: string, attributes: [.font: font])
                XCTAssertTrue(CodeBlockShapedText.shapesAlikeWithoutLimit(text))
                let unbounded = try XCTUnwrap(CTTypesetterCreateWithAttributedStringAndOptions(
                    text, [kCTTypesetterOptionAllowUnboundedLayout: kCFBooleanTrue] as CFDictionary
                ))
                let bounded = CTTypesetterCreateWithAttributedString(text)
                (string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { _, range, _, _ in
                    let cfRange = CFRange(location: range.location, length: range.length)
                    XCTAssertEqual(
                        self.glyphsAndPositions(of: CTTypesetterCreateLine(bounded, cfRange)),
                        self.glyphsAndPositions(of: CTTypesetterCreateLine(unbounded, cfRange))
                    )
                }
            }
        }
        let courier = try XCTUnwrap(UIFont(name: "CourierNewPSMT", size: 13))
        XCTAssertFalse(CodeBlockShapedText.shapesAlikeWithoutLimit(NSAttributedString(string: json, attributes: [.font: courier])))
        XCTAssertFalse(CodeBlockShapedText.shapesAlikeWithoutLimit(NSAttributedString(string: json + "\u{1F642}", attributes: [.font: menlo])))
        XCTAssertFalse(CodeBlockShapedText.shapesAlikeWithoutLimit(NSAttributedString(string: json)))
        let thonburi = try XCTUnwrap(UIFont(name: "Thonburi", size: 13))
        let slashlessZero: [[UIFontDescriptor.FeatureKey: Int]] = [[.type: 35, .selector: 6]]
        let ligatures: [[UIFontDescriptor.FeatureKey: Int]] = [[.type: kLigaturesType, .selector: kCommonLigaturesOnSelector]]
        let rightToLeft = [NSWritingDirection.rightToLeft.rawValue | NSWritingDirectionFormatType.embedding.rawValue]
        let shapingAttributes: [[NSAttributedString.Key: Any]] = [
            [.font: thonburi],
            [.font: UIFont(descriptor: system.fontDescriptor.addingAttributes([.featureSettings: slashlessZero]), size: 13)],
            [.font: UIFont(descriptor: menlo.fontDescriptor.addingAttributes([.featureSettings: ligatures]), size: 13)],
            [.font: menlo, .ligature: 2], [.font: menlo, .kern: 1], [.font: system, .tracking: 0.5], [.font: system, .writingDirection: rightToLeft]
        ]
        for attributes in shapingAttributes {
            let text = NSAttributedString(string: printable, attributes: attributes)
            XCTAssertFalse(CodeBlockShapedText.shapesAlikeWithoutLimit(text), "\(attributes)")
        }
    }

    private func glyphsAndPositions(of line: CTLine) -> [CGFloat] {
        var values: [CGFloat] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                values += [CGFloat(glyph), position.x, position.y]
            }
        }
        return values
    }

    private func assertStackedMarksPaintAboveTheirLine(after lines: [String], separator: String = "\n") throws {
        let code = (lines + ["a" + String(repeating: "\u{0301}", count: 22)]).joined(separator: separator)
        let attachment = try XCTUnwrap(attachments(in: render("```\n\(code)\n```")).first)
        let lineHeight = attachment.lines.size.height / CGFloat(lines.count + 1)
        let top = lineHeight * CGFloat(lines.count)
        let reference = ReferenceText(attachment.attributedCode)
        let marks = inkBounds(size: CGSize(width: 200, height: top + lineHeight), scale: 2) { context in
            reference.draw(in: context, from: 0, to: top + lineHeight)
        }
        XCTAssertLessThan(marks.minY, top - lineHeight * 2)
        let band = attachment.lines.paintedArea(from: marks.minY, to: marks.minY + 4)
        XCTAssertTrue(band.lines.contains(lines.count), "\(band.lines)")
        XCTAssertLessThanOrEqual(band.bounds.minY, marks.minY)
    }

    func testParagraphSeparatorAtTheEndKeepsAnEmptyLastLine() throws {
        config.codeBlock.lineHeight = 20
        let style = try XCTUnwrap(attachments(in: render(python)).first).style
        for code in ["a\u{2029}", "a\n", "a\r\n", "a\u{2028}"] {
            let attributedCode = CodeBlockAttachment.attributedCode(code, style: style)
            var lineHeights = PendingLineHeights()
            lineHeights.recordCode(try XCTUnwrap(style.lineLayout), in: NSRange(location: 0, length: attributedCode.length))
            lineHeights.resolve(in: attributedCode)
            let height = CodeBlockLines(attributedCode: attributedCode).size.height
            XCTAssertEqual(height, ReferenceText(attributedCode).height, accuracy: 0.01, code.debugDescription)
            XCTAssertEqual(height, 40, accuracy: 0.01, code.debugDescription)
        }
    }

    /// The comparison that the pixel tests use must count text that moved by
    /// 3 pt, which is 6 px at the scale of 2 used here, or changed color.
    func testPixelDifferenceCountsMovedAndRecoloredText() throws {
        let font = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 14))
        func text(movedBy offset: CGFloat, color: UIColor) throws -> Bitmap {
            let line = NSAttributedString(string: "let value = 42 // note", attributes: [.font: font, .foregroundColor: color])
            return try XCTUnwrap(Bitmap(size: CGSize(width: 390, height: 30), scale: 2) { _ in
                line.draw(at: CGPoint(x: 10 + offset, y: 5))
            })
        }
        let original = try text(movedBy: 0, color: .black)
        XCTAssertEqual(try text(movedBy: 0, color: .black).difference(from: original), 0)
        XCTAssertGreaterThan(try text(movedBy: 3, color: .black).difference(from: original), 0.3)
        XCTAssertGreaterThan(try text(movedBy: 0, color: .red).difference(from: original), 0.5)
        let empty = try XCTUnwrap(Bitmap(size: CGSize(width: 10, height: 10), scale: 1) { _ in })
        XCTAssertEqual(empty.difference(from: empty), 1)
    }

    func testCodeRepaintsWhenTheAppearanceChanges() throws {
        config.codeBlock.foregroundColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let textView = laidOutTextView(showing: render(python))
        let window = try XCTUnwrap(self.window)
        let pane = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)?.firstSubview(of: UIScrollView.self))
        func codeColor() throws -> [UInt8]? {
            window.layoutIfNeeded()
            displayAll(pane.layer)
            return try Bitmap(size: visiblePart(of: pane).size, scale: pane.traitCollection.displayScale) { context in
                pane.layer.render(in: context)
            }?.firstOpaqueColor
        }

        window.overrideUserInterfaceStyle = .light
        XCTAssertEqual(try codeColor(), [0, 0, 0])
        window.overrideUserInterfaceStyle = .dark
        XCTAssertEqual(try codeColor(), [255, 255, 255])
    }

    func testRenderingAtALargerTextSizeShowsTheLargerCode() throws {
        let textView = laidOutTextView(showing: render(python))
        let smaller = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let smallerInk = try paneInk(of: smaller)
        config.codeBlock.font = .monospacedSystemFont(ofSize: 26, weight: .regular)
        let larger = try rerender(python, in: textView)

        XCTAssertFalse(larger.view === smaller)
        XCTAssertEqual(larger.attachment.style.font.pointSize, 26)
        XCTAssertEqual((larger.attachment.attributedCode.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize, 26)
        XCTAssertGreaterThan(try paneInk(of: larger.view).height, smallerInk.height * 1.5)
        assertPaneShowsTheText(of: larger.attachment, in: try XCTUnwrap(larger.view.firstSubview(of: UIScrollView.self)))
    }

    func testALargerContentSizeCategoryShowsTheLargerCode() throws {
        config = .baseline(traitCollection: UITraitCollection(preferredContentSizeCategory: .large))
        let textView = laidOutTextView(showing: render(python))
        let smaller = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let smallerSize = try XCTUnwrap(attachments(in: render(python)).first).style.font.pointSize
        let smallerInk = try paneInk(of: smaller)
        config = .baseline(traitCollection: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        let larger = try rerender(python, in: textView)

        XCTAssertGreaterThan(larger.attachment.style.font.pointSize, smallerSize * 1.5)
        XCTAssertGreaterThan(try paneInk(of: larger.view).height, smallerInk.height * 1.5)
        assertPaneShowsTheText(of: larger.attachment, in: try XCTUnwrap(larger.view.firstSubview(of: UIScrollView.self)))
    }

    /// Renders `markdown` with the current configuration into a text view that shows a block already.
    private func rerender(
        _ markdown: String,
        in textView: MarkdownTextView
    ) throws -> (view: CodeBlockAttachmentView, attachment: CodeBlockAttachment) {
        let rendered = render(markdown)
        textView.styleConfig = config
        textView.setMarkdownAttributedText(rendered)
        textView.frame.size.height = textView.sizeThatFits(CGSize(width: 380, height: CGFloat.greatestFiniteMagnitude)).height
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        return (try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self)), try XCTUnwrap(attachments(in: rendered).first))
    }

    /// The ink of the code that a block's pane shows, in the pane's coordinates.
    private func paneInk(of view: CodeBlockAttachmentView) throws -> CGRect {
        let pane = try XCTUnwrap(view.firstSubview(of: UIScrollView.self))
        displayAll(pane.layer)
        let visible = try visiblePart(of: pane)
        return inkBounds(size: visible.size, scale: pane.traitCollection.displayScale) { context in
            context.translateBy(x: -visible.minX, y: -visible.minY)
            pane.layer.render(in: context)
        }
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
