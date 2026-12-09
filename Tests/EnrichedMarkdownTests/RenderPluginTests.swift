import Combine
import UIKit
import XCTest
@testable import EnrichedMarkdown

private final class StubAttachment: NSTextAttachment, MarkdownPluginAttachment {
    let markdown: String
    let isBlock: Bool
    let literalText: String
    let sourceDelimiters: (opening: String, closing: String)?

    init(markdown: String, isBlock: Bool, literalText: String, delimiter: String) {
        self.markdown = markdown
        self.isBlock = isBlock
        self.literalText = literalText
        self.sourceDelimiters = (delimiter, delimiter)
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func markdownText() -> String { markdown }
}

/// Emits a stub attachment the way a real plugin renderer would: block-ness
/// from the context, literal text from the node, and a recorded source range.
private final class StubAttachmentRenderer: NodeRenderer {
    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        var attributes = context.getTextAttributes()
        attributes[.attachment] = StubAttachment(
            markdown: "$stub$",
            isBlock: context.rendersPluginBlock,
            literalText: node.flattenedText(),
            delimiter: node.type == .latexMathDisplay ? "$$" : "$"
        )
        context.append("\u{FFFC}", attributes: attributes, of: node, to: output)
    }
}

/// Emits a 94 pt square raster stub, as a plugin that typesets math into an image would.
private final class TallStubAttachmentRenderer: NodeRenderer {
    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let attachment = StubAttachment(markdown: "$stub$", isBlock: false, literalText: node.flattenedText(), delimiter: "$")
        attachment.image = UIGraphicsImageRenderer(size: CGSize(width: 94, height: 94)).image { _ in }
        attachment.bounds = CGRect(x: 0, y: 0, width: 94, height: 94)
        var attributes = context.getTextAttributes()
        attributes[.attachment] = attachment
        output.append(NSAttributedString(string: "\u{FFFC}", attributes: attributes))
    }
}

private final class MarkerTextRenderer: NodeRenderer {
    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        output.append(NSAttributedString(string: "[plugin]", attributes: context.getTextAttributes()))
    }
}

/// Rides on the math md4c extension for a node type base has no renderer
/// for, like the LaTeX module does.
private struct StubPlugin: MarkdownRenderPlugin {
    let claimed: Set<NodeType>
    let makeRenderer: () -> NodeRenderer

    func renderer(for type: NodeType, config: MarkdownStyleConfiguration) -> NodeRenderer? {
        claimed.contains(type) ? makeRenderer() : nil
    }

    func adjustParsingOptions(_ options: inout MarkdownParsingOptions) {
        options.latexMathEnabled = true
    }

    var rootBlockNodeTypes: Set<NodeType> { [.latexMathDisplay] }
}

private final class CodeBlockStylingRecorder: MarkdownRenderPlugin {
    struct Call: Equatable {
        var code: String
        var language: String
    }

    static let tint = UIColor.systemPink
    private(set) var calls: [Call] = []

    func styleCodeBlock(
        in output: NSMutableAttributedString,
        range: NSRange,
        language: String,
        config: MarkdownStyleConfiguration
    ) {
        calls.append(Call(code: output.mutableString.substring(with: range), language: language))
        output.addAttribute(.foregroundColor, value: Self.tint, range: range)
    }
}

final class RenderPluginTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    private let mathStubPlugin = StubPlugin(
        claimed: [.latexMathInline, .latexMathDisplay],
        makeRenderer: { StubAttachmentRenderer() }
    )

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    private func render(_ markdown: String, plugins: [any MarkdownRenderPlugin]) -> RenderedMarkdown {
        MarkdownRenderer.render(
            markdown,
            config: config,
            options: .commonMark,
            imageRequestHeaders: [:],
            plugins: plugins
        )
    }

    /// Copy as Markdown for the rendered selection matching `substring`.
    private func copyMarkdown(
        selecting substring: String,
        in source: String,
        plugins: [any MarkdownRenderPlugin],
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> String? {
        let rendered = render(source, plugins: plugins)
        let range = (rendered.text.string as NSString).range(of: substring)
        XCTAssertNotEqual(range.location, NSNotFound, "'\(substring)' not rendered", file: file, line: line)
        guard range.location != NSNotFound else { return nil }
        return MarkdownExtractor.markdown(
            for: range, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: effectiveParsingOptions
        )
    }

    private func stubAttachments(in rendered: NSAttributedString) -> [StubAttachment] {
        var found: [StubAttachment] = []
        rendered.enumerateAttribute(
            .attachment,
            in: NSRange(location: 0, length: rendered.length)
        ) { value, _, _ in
            if let attachment = value as? StubAttachment {
                found.append(attachment)
            }
        }
        return found
    }

    func testWithoutPluginsDollarSignsStayLiteralText() {
        let rendered = render("a $x^2$ b", plugins: [])
        XCTAssertTrue(rendered.text.string.contains("a $x^2$ b"))
    }

    func testPluginEnablesParsingAndClaimsNodes() {
        let rendered = render("a $x$ b", plugins: [mathStubPlugin])

        XCTAssertEqual(stubAttachments(in: rendered.text).count, 1)
        XCTAssertTrue(rendered.text.string.contains("\u{FFFC}"))
        XCTAssertFalse(rendered.text.string.contains("$"))
    }

    func testPluginOverridesBuiltInRenderer() {
        let plugin = StubPlugin(claimed: [.code], makeRenderer: { MarkerTextRenderer() })
        let rendered = render("before `code` after", plugins: [plugin])

        XCTAssertTrue(rendered.text.string.contains("[plugin]"))
        XCTAssertFalse(rendered.text.string.contains("code"))
    }

    func testUnclaimedNodesUseBuiltIns() {
        let rendered = render("**bold** and $x$", plugins: [mathStubPlugin])
        XCTAssertTrue(rendered.text.string.contains("bold"))
    }

    func testInlinePluginAttachmentExtraction() {
        let rendered = render("a $x$ b", plugins: [mathStubPlugin])
        let extracted = MarkdownExtractor.extractMarkdown(
            from: rendered.text,
            sourceMap: rendered.sourceMap,
            in: NSRange(location: 0, length: rendered.text.length)
        )
        XCTAssertEqual(extracted?.trimmingCharacters(in: .whitespacesAndNewlines), "a $stub$ b")
    }

    func testBlockPluginAttachmentExtractionWrapsBlankLines() {
        let rendered = render("before\n\n$$x$$\n\nafter", plugins: [mathStubPlugin])

        XCTAssertEqual(stubAttachments(in: rendered.text).first?.isBlock, true)

        let extracted = MarkdownExtractor.extractMarkdown(
            from: rendered.text,
            sourceMap: rendered.sourceMap,
            in: NSRange(location: 0, length: rendered.text.length)
        )
        XCTAssertEqual(
            extracted?.trimmingCharacters(in: .whitespacesAndNewlines),
            "before\n\n$stub$\n\nafter"
        )
    }

    // MARK: - Verbatim copy through the plugin seam

    private var effectiveParsingOptions: MarkdownParsingOptions {
        MarkdownRenderer.effectiveParsingOptions(.commonMark, plugins: [mathStubPlugin])
    }

    func testEffectiveFlagsApplyPluginAdjustments() {
        XCTAssertFalse(MarkdownParsingOptions.commonMark.latexMathEnabled)
        XCTAssertTrue(effectiveParsingOptions.latexMathEnabled)
    }

    func testPartialSelectionWithPluginAttachmentCopiesVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "a \u{FFFC} b", in: "a $x$ b and more", plugins: [mathStubPlugin]),
            "a $x$ b"
        )
    }

    func testPartialSelectionWithBlockPluginAttachmentKeepsDelimiterLines() {
        let source = "before\n\n$$\nx\n$$\n\nafter"
        let rendered = render(source, plugins: [mathStubPlugin])

        let afterLocation = (rendered.text.string as NSString).range(of: "after").location
        let copied = MarkdownExtractor.markdown(
            for: NSRange(location: 0, length: afterLocation),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source,
            options: effectiveParsingOptions
        )
        XCTAssertEqual(copied, "before\n\n$$\nx\n$$")
    }

    // The core flattens each line break plus its indentation inside a math
    // body to one space; the annotator must still anchor the node.
    func testIndentedBlockPluginAttachmentCopiesVerbatim() {
        let source = "before\n\n$$\n  x\n    + y\n$$\n\nafter"
        let rendered = render(source, plugins: [mathStubPlugin])

        let afterLocation = (rendered.text.string as NSString).range(of: "after").location
        let copied = MarkdownExtractor.markdown(
            for: NSRange(location: 0, length: afterLocation),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source,
            options: effectiveParsingOptions
        )
        XCTAssertEqual(copied, "before\n\n$$\n  x\n    + y\n$$")
    }

    func testMissingDelimiterAtSelectionEdgeFallsBackToReconstruction() {
        // A stub attachment claiming `$` delimiters on a node whose source
        // has none must not produce a slice when it bounds the selection.
        let plugin = StubPlugin(claimed: [.code], makeRenderer: { StubAttachmentRenderer() })
        XCTAssertEqual(copyMarkdown(selecting: "\u{FFFC}", in: "a `x` b", plugins: [plugin]), "$stub$")
    }

    func testInlinePluginReconstructionKeepsListPrefixAndMarkers() {
        let rendered = render("- **$x$** item", plugins: [mathStubPlugin])
        let extracted = MarkdownExtractor.extractMarkdown(
            from: rendered.text,
            sourceMap: rendered.sourceMap,
            in: NSRange(location: 0, length: rendered.text.length)
        )
        XCTAssertEqual(extracted?.trimmingCharacters(in: .whitespacesAndNewlines), "- **$stub$** item")
    }

    @MainActor
    func testRenderStoreRecordsPluginAdjustedFlags() {
        let store = MarkdownRenderStore()
        let rendered = expectation(description: "render applied")
        let subscription = store.objectWillChange.first().sink { rendered.fulfill() }

        store.schedule(
            MarkdownRenderInputs(markdown: "a $x$ b", config: config, plugins: RenderPluginList(values: [mathStubPlugin]))
        )
        wait(for: [rendered], timeout: 5)
        subscription.cancel()

        XCTAssertEqual(store.source?.options.latexMathEnabled, true)
    }

    func testLineHeightNeverCapsAPluginAttachment() {
        config.paragraph.lineHeight = 20

        let plain = render("plain text", plugins: [mathStubPlugin])
        let withAttachment = render("with $x$ math", plugins: [mathStubPlugin])

        let leading = max((plain.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.leading ?? 0, 0)
        XCTAssertEqual(paragraphStyle(in: plain.text)?.maximumLineHeight ?? 0, 20 - leading, accuracy: 0.001)
        XCTAssertEqual(paragraphStyle(in: withAttachment.text)?.maximumLineHeight, 0)
        XCTAssertEqual(paragraphStyle(in: withAttachment.text)?.minimumLineHeight ?? 0, 20 - leading, accuracy: 0.001)

        config.blockquote.lineHeight = 20
        let quoted = render("> with $x$ math", plugins: [mathStubPlugin])
        let formula = (quoted.text.string as NSString).range(of: "\u{FFFC}").location
        let quotedStyle = quoted.text.attribute(.paragraphStyle, at: formula, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(quotedStyle?.maximumLineHeight, 0)
    }

    func testATextKit1LineKeepsTheHeightOfItsAttachmentUnderALineHeightBelowItsFont() throws {
        config.paragraph.font = nil
        config.paragraph.lineHeight = 20
        let body = config.bodyFont
        XCTAssertLessThan(20 - max(body.leading, 0), body.ascender - body.descender)
        let plugin = StubPlugin(claimed: [.latexMathInline], makeRenderer: { TallStubAttachmentRenderer() })
        let rendered = render("$a$ $b$ $c$", plugins: [plugin]).text

        let storage = NSTextStorage(attributedString: rendered)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 120, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var heights: [CGFloat] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            if (rendered.string as NSString).substring(with: range).contains("\u{FFFC}") {
                heights.append(rect.height)
            }
        }

        XCTAssertEqual(heights.count, 3)
        for height in heights {
            XCTAssertGreaterThanOrEqual(height, 94)
        }
    }

    private func paragraphStyle(in rendered: NSAttributedString) -> NSParagraphStyle? {
        guard rendered.length > 0 else { return nil }
        return rendered.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    }

    // MARK: - Code block styling

    private func foregroundColor(of substring: String, in rendered: NSAttributedString) -> UIColor? {
        let location = (rendered.string as NSString).range(of: substring).location
        guard location != NSNotFound else { return nil }
        return rendered.attribute(.foregroundColor, at: location, effectiveRange: nil) as? UIColor
    }

    func testCodeBlockStylingReceivesLabeledBlocksOnly() {
        let recorder = CodeBlockStylingRecorder()
        let rendered = render(
            "```python\nprint(1)\nprint(2)\n```\n\nBetween\n\n```\nplain\n```\n\n    indented",
            plugins: [recorder]
        )

        XCTAssertEqual(recorder.calls, [.init(code: "print(1)\nprint(2)\n", language: "python")])
        XCTAssertEqual(foregroundColor(of: "print(1)", in: rendered.text), CodeBlockStylingRecorder.tint)
        XCTAssertNotEqual(foregroundColor(of: "plain", in: rendered.text), CodeBlockStylingRecorder.tint)
        XCTAssertNotEqual(foregroundColor(of: "indented", in: rendered.text), CodeBlockStylingRecorder.tint)
        XCTAssertEqual(foregroundColor(of: "Between", in: rendered.text), config.paragraph.foregroundColor)
    }

    func testCodeBlockStylingReachesNestedBlocks() {
        let recorder = CodeBlockStylingRecorder()
        _ = render("- item\n\n  ```js\n  let a\n  ```\n\n> ```rust\n> let b;\n> ```", plugins: [recorder])

        XCTAssertEqual(recorder.calls, [
            .init(code: "let a\n", language: "js"),
            .init(code: "let b;\n", language: "rust")
        ])
    }

    func testRenderInputsCompareInstalledPluginTypes() {
        let bare = MarkdownRenderInputs(markdown: "a", config: config)
        var installed = bare
        installed.plugins = RenderPluginList(values: [mathStubPlugin])
        var reconfigured = bare
        reconfigured.plugins = RenderPluginList(
            values: [StubPlugin(claimed: [.code], makeRenderer: { MarkerTextRenderer() })]
        )
        var swapped = bare
        swapped.plugins = RenderPluginList(values: [CodeBlockStylingRecorder()])

        XCTAssertNotEqual(bare, installed, "installing a plugin has to schedule a re-render")
        XCTAssertEqual(installed, reconfigured, "plugins compare by type")
        XCTAssertNotEqual(installed, swapped)
    }
}
