import UIKit
import XCTest
@testable import EnrichedMarkdown

final class MarkdownSourceSlicerTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    /// The options that the view parses with while it fades appended text.
    private static let fadeOptions: MarkdownParsingOptions = {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        return options
    }()

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    private func render(
        _ source: String,
        options: MarkdownParsingOptions = .commonMark,
        codeBlockLayout: MarkdownCodeBlockLayout = .wrapping
    ) -> RenderedMarkdown {
        MarkdownRenderer.render(
            source, config: config, options: options, imageRequestHeaders: [:], plugins: [], codeBlockLayout: codeBlockLayout
        )
    }

    /// Copy-as-Markdown result for the rendered selection matching
    /// `substring`, with the source available for slicing.
    private func copyMarkdown(
        selecting substring: String,
        in source: String,
        options: MarkdownParsingOptions = .commonMark,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> String? {
        let rendered = render(source, options: options)
        let range = (rendered.text.string as NSString).range(of: substring)
        XCTAssertNotEqual(
            range.location, NSNotFound,
            "substring '\(substring)' not found in rendered output '\(rendered.text.string)'",
            file: file, line: line
        )
        guard range.location != NSNotFound else { return nil }
        return MarkdownExtractor.markdown(for: range, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: options)
    }

    // MARK: - Verbatim slices

    func testALeadingEscapeStaysInTheCopy() {
        for options in [MarkdownParsingOptions.commonMark, Self.fadeOptions] {
            XCTAssertEqual(
                copyMarkdown(selecting: "# heading", in: "intro\n\n\\# heading\n\nend", options: options),
                "\\# heading"
            )
        }
    }

    func testParagraphSubstringIsSlicedVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "second paragraph", in: "first paragraph\n\nsecond paragraph"),
            "second paragraph"
        )
    }

    func testFullySelectedBoldKeepsItsMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "bold", in: "hello **bold** world"),
            "**bold**"
        )
    }

    func testBoldWithTailKeepsInteriorMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "bold world", in: "hello **bold** world"),
            "**bold** world"
        )
    }

    func testFullySelectedLinkKeepsLabelAndDestination() {
        XCTAssertEqual(
            copyMarkdown(selecting: "docs", in: "see [docs](https://x.com) now"),
            "[docs](https://x.com)"
        )
    }

    func testLinkWithTailKeepsInteriorDestination() {
        XCTAssertEqual(
            copyMarkdown(selecting: "docs now", in: "see [docs](https://x.com) now"),
            "[docs](https://x.com) now"
        )
    }

    func testFullySelectedInlineCodeKeepsBackticks() {
        XCTAssertEqual(
            copyMarkdown(selecting: "let", in: "use `let` here"),
            "`let`"
        )
    }

    func testFullySelectedStrikethroughKeepsMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "gone", in: "some ~~gone~~ text"),
            "~~gone~~"
        )
    }

    func testFullySelectedHighlightKeepsMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "marked", in: "some ==marked== text", options: MarkdownParsingOptions(highlight: true)),
            "==marked=="
        )
    }

    func testFullySelectedUnderlineKeepsUnderscoreMarkers() {
        let options = MarkdownParsingOptions(underline: true)
        XCTAssertEqual(
            copyMarkdown(selecting: "double", in: "a __double__ b", options: options),
            "__double__"
        )
        XCTAssertEqual(
            copyMarkdown(selecting: "single", in: "a _single_ b", options: options),
            "_single_"
        )
    }

    func testSelectionSpanningUnderlineSpansKeepsAllMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "one and two", in: "x _one_ and __two__ y", options: MarkdownParsingOptions(underline: true)),
            "_one_ and __two__"
        )
    }

    func testSoftBreakSurvivesAsSourceNewline() {
        XCTAssertEqual(
            copyMarkdown(selecting: "one line", in: "line one\nline two"),
            "one\nline"
        )
    }

    func testNonAsciiSelectionSlicesOnByteBoundaries() {
        XCTAssertEqual(
            copyMarkdown(selecting: "gęślą jaźń", in: "zażółć **gęślą** jaźń"),
            "**gęślą** jaźń"
        )
    }

    // MARK: - Block prefixes

    func testListItemSelectionIncludesItsMarker() {
        XCTAssertEqual(
            copyMarkdown(selecting: "two", in: "- one\n- two"),
            "- two"
        )
    }

    func testMultiItemSelectionIsSlicedVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "one\ntwo", in: "- one\n- two"),
            "- one\n- two"
        )
    }

    func testTaskItemSelectionIncludesMarkerAndBox() {
        XCTAssertEqual(
            copyMarkdown(selecting: "done", in: "- [x] done\n- [ ] later"),
            "- [x] done"
        )
    }

    func testBlockquoteSelectionIncludesItsBar() {
        XCTAssertEqual(
            copyMarkdown(selecting: "quoted words", in: "intro\n\n> quoted words"),
            "> quoted words"
        )
    }

    func testAdmonitionBodySelectionSlicesItsLine() {
        XCTAssertEqual(
            copyMarkdown(selecting: "quoted words", in: "intro\n\n> [!NOTE]\n> quoted words", options: MarkdownParsingOptions(admonitions: true)),
            "> quoted words"
        )
    }

    func testHeadingSelectionKeepsHashesAndInlineMarkers() {
        XCTAssertEqual(
            copyMarkdown(selecting: "Big deal", in: "intro\n\n# Big **deal**"),
            "# Big **deal**"
        )
    }

    func testFullySelectedCodeBlockIncludesFences() {
        XCTAssertEqual(
            copyMarkdown(selecting: "let a = 1\n", in: "intro\n\n```\nlet a = 1\n```\n\noutro"),
            "```\nlet a = 1\n```"
        )
    }

    func testFullySelectedCodeBlockEndingTheDocumentIncludesFences() {
        XCTAssertEqual(
            copyMarkdown(selecting: "let a = 1", in: "intro\n\n```\nlet a = 1\n```"),
            "```\nlet a = 1\n```"
        )
    }

    // MARK: - Fallback to reconstruction

    /// The rendered title has no source bytes, so a selection covering it
    /// reconstructs the alert instead of slicing.
    func testAdmonitionTitleSelectionReconstructsTheMarker() {
        XCTAssertEqual(
            copyMarkdown(
                selecting: "Note\nquoted words",
                in: "intro\n\n> [!NOTE]\n> quoted words",
                options: MarkdownParsingOptions(admonitions: true)
            ),
            "> [!NOTE]\n> quoted words"
        )
    }

    func testMidMarkerCutFallsBackToReconstruction() {
        XCTAssertEqual(
            copyMarkdown(selecting: "old wor", in: "hello **bold** world"),
            "**old** wor"
        )
    }

    func testEscapedTextSlicesWithItsEscapes() {
        XCTAssertEqual(
            copyMarkdown(selecting: "a*b and", in: "a\\*b and more\n\nplain"),
            "a\\*b and"
        )
    }

    func testSelectionAcrossDroppedEntitySlicesVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "an entity  2026", in: "next to an entity &copy; 2026 here"),
            "an entity &copy; 2026"
        )
    }

    func testBareAmpersandTextSlicesVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "AT&T stays", in: "AT&T stays here\n\ntail"),
            "AT&T stays"
        )
    }

    func testEscapedPrefixKeepsLaterSlicesAnchored() {
        let source = "x\\*b\n\nb\n\nZZZ"
        let rendered = render(source)
        let nsString = rendered.text.string as NSString
        let firstParagraphEnd = NSMaxRange(nsString.range(of: "x*b"))
        let secondB = nsString.range(
            of: "b",
            options: [],
            range: NSRange(location: firstParagraphEnd, length: nsString.length - firstParagraphEnd)
        )
        let tail = nsString.range(of: "ZZZ")
        XCTAssertNotEqual(secondB.location, NSNotFound)
        XCTAssertNotEqual(tail.location, NSNotFound)

        let markdown = MarkdownExtractor.markdown(
            for: NSUnionRange(secondB, tail),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source
        )

        XCTAssertEqual(markdown, "b\n\nZZZ")
    }

    // MARK: - Attachments

    func testTableSelectionSlicesOriginalDelimiters() {
        let source = "before\n\n| A |\n|:----|\n| x |\n\nafter"
        let rendered = render(source)
        let nsString = rendered.text.string as NSString
        let beforeRange = nsString.range(of: "before")
        let tableRange = nsString.range(of: "\u{FFFC}")
        XCTAssertNotEqual(beforeRange.location, NSNotFound)
        XCTAssertNotEqual(tableRange.location, NSNotFound)

        let markdown = MarkdownExtractor.markdown(
            for: NSUnionRange(beforeRange, tableRange),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source
        )

        XCTAssertEqual(markdown, "before\n\n| A |\n|:----|\n| x |")
    }

    func testTheSecondOfTwoAdjacentCodeBlocksCopiesOnlyItsOwnFences() {
        let source = "~~~\nA\n~~~\n~~~\nB\n~~~"
        for options in [MarkdownParsingOptions.commonMark, Self.fadeOptions] {
            let rendered = render(source, options: options, codeBlockLayout: .scrollable)
            let second = (rendered.text.string as NSString).range(of: "\u{FFFC}", options: .backwards)
            XCTAssertEqual(
                MarkdownExtractor.markdown(for: second, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: options),
                "~~~\nB\n~~~"
            )
        }
    }

    func testAScrollableCodeBlockWithIndentedCodeCopiesItsFences() {
        let source = "intro\n\n~~~\n  x\n~~~\n\nend"
        for options in [MarkdownParsingOptions.commonMark, Self.fadeOptions] {
            let rendered = render(source, options: options, codeBlockLayout: .scrollable)
            let code = (rendered.text.string as NSString).range(of: "\u{FFFC}")
            XCTAssertEqual(
                MarkdownExtractor.markdown(for: code, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: options),
                "~~~\n  x\n~~~"
            )
        }
    }

    /// Copying reads source ranges, so the spans that the fade parses with must not move them.
    func testRunsHaveTheSameSourceRangesWithAndWithoutTheFade() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "md4c-event-logs", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        let documents = cases.compactMap { $0["markdown"] as? String }
            + ["intro\n\n~~~\n  x\n~~~\n\nend", "\\# not a heading", "```\ncode\n```\n", "a &amp; **&copy;**"]
        for document in documents {
            for layout in [MarkdownCodeBlockLayout.wrapping, .scrollable] {
                let ranges = [MarkdownParsingOptions.commonMark, Self.fadeOptions].map { options in
                    sourceRanges(in: render(document, options: options, codeBlockLayout: layout))
                }
                XCTAssertEqual(ranges[0], ranges[1], "\(document.debugDescription), \(layout)")
            }
        }
    }

    private func sourceRanges(in rendered: RenderedMarkdown) -> [[Int]] {
        rendered.sourceMap.runs.compactMap { run in
            run.sourceRange.map { [run.range.location, run.range.length, $0.location, $0.length] }
        }
    }

    /// The rule has no source range with lone carriage returns, so its copy is rebuilt.
    func testARuleBetweenLoneCarriageReturnsCopiesOnlyTheRule() {
        let source = "intro\r\r***\r\r[r]: /example"
        for options in [MarkdownParsingOptions.commonMark, Self.fadeOptions] {
            let rendered = render(source, options: options)
            let rule = (rendered.text.string as NSString).range(of: "\u{FFFC}")
            XCTAssertEqual(
                MarkdownExtractor.markdown(for: rule, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: options),
                "---\n"
            )
        }
    }

    func testThematicBreakSelectionSlicesVerbatim() {
        let source = "zero\n\none\n\n---\n\ntwo\n\nmore"
        let rendered = render(source)
        let nsString = rendered.text.string as NSString
        let selection = NSUnionRange(nsString.range(of: "one"), nsString.range(of: "two"))

        let markdown = MarkdownExtractor.markdown(for: selection, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source)

        XCTAssertEqual(markdown, "one\n\n---\n\ntwo")
    }

    func testImageSelectionSlicesVerbatim() {
        let source = "intro ![p](https://a.com/i.png) outro\n\ntail"
        let rendered = render(source)
        let nsString = rendered.text.string as NSString
        let selection = NSUnionRange(nsString.range(of: "intro"), nsString.range(of: "outro"))

        let markdown = MarkdownExtractor.markdown(for: selection, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source)

        XCTAssertEqual(markdown, "intro ![p](https://a.com/i.png) outro")
    }

    func testImageOnlySelectionSlicesFullSyntax() {
        let source = "intro ![p](https://a.com/i.png) outro\n\ntail"
        let rendered = render(source)
        let selection = (rendered.text.string as NSString).range(of: "\u{FFFC}")
        XCTAssertNotEqual(selection.location, NSNotFound)

        let markdown = MarkdownExtractor.markdown(for: selection, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source)

        XCTAssertEqual(markdown, "![p](https://a.com/i.png)")
    }

    func testSetextHeadingSelectionIncludesUnderline() {
        XCTAssertEqual(
            copyMarkdown(selecting: "Title Here", in: "intro\n\nTitle Here\n------\n\nafter"),
            "Title Here\n------"
        )
    }

    /// A setext underline looks like a thematic break to the structural
    /// scan, so the break after one anchors to the wrong line; the
    /// structural counts in validation must reject the duplicated `---`.
    func testMisAnchoredThematicBreakFallsBackToReconstruction() {
        let source = "T\n---\n\n---\n\nend"
        let rendered = render(source)
        let nsString = rendered.text.string as NSString
        let breakRange = nsString.range(of: "\u{FFFC}")
        let tail = nsString.range(of: "end")
        XCTAssertNotEqual(breakRange.location, NSNotFound)
        XCTAssertNotEqual(tail.location, NSNotFound)

        let markdown = MarkdownExtractor.markdown(
            for: NSUnionRange(breakRange, tail),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source
        )

        XCTAssertEqual(markdown, "---\n\nend")
    }
}
