import XCTest
@testable import EnrichedMarkdown

final class SourceMapRangeTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    private func render(_ source: String) -> RenderedMarkdown {
        MarkdownRenderer.render(source, config: config, options: .commonMark, imageRequestHeaders: [:], plugins: [])
    }

    /// Slices the source's UTF-8 bytes with a run's source range.
    private func sourceSlice(_ source: String, _ range: NSRange?) -> String? {
        guard let range else { return nil }
        let bytes = Array(source.utf8)[range.location..<NSMaxRange(range)]
        return String(bytes: bytes, encoding: .utf8)
    }

    private func sourceRange(at location: Int, in rendered: RenderedMarkdown) -> NSRange? {
        rendered.sourceMap.runs.first { NSLocationInRange(location, $0.range) }?.sourceRange
    }

    private func sourceRange(forRun runText: String, in rendered: RenderedMarkdown) -> NSRange? {
        let runRange = (rendered.text.string as NSString).range(of: runText)
        guard runRange.location != NSNotFound else { return nil }
        return sourceRange(at: runRange.location, in: rendered)
    }

    func testPlainTextRunCarriesItsSourceRange() {
        let source = "Hello world"
        let rendered = render(source)

        let range = sourceRange(forRun: "Hello world", in: rendered)
        XCTAssertEqual(sourceSlice(source, range), "Hello world")
    }

    func testStyledRunRangeExcludesMarkers() {
        let source = "hello **bold** world"
        let rendered = render(source)

        guard let range = sourceRange(forRun: "bold", in: rendered) else {
            return XCTFail("expected a source range on the bold run")
        }
        XCTAssertEqual(range, NSRange(location: 8, length: 4))
        XCTAssertEqual(sourceSlice(source, range), "bold")
    }

    func testLinkLabelRunPointsAtLabelNotDestination() {
        let source = "see [docs](https://example.com) here"
        let rendered = render(source)

        let range = sourceRange(forRun: "docs", in: rendered)
        XCTAssertEqual(sourceSlice(source, range), "docs")
    }

    func testEscapedRunSourceRangeCoversEscapedForm() {
        let source = "a\\*b"
        let rendered = render(source)

        let range = sourceRange(forRun: "a*b", in: rendered)
        XCTAssertEqual(sourceSlice(source, range), "a\\*b")
    }

    func testSourceRangeUsesUTF8ByteOffsets() {
        let source = "ż **ó** ł"
        let rendered = render(source)

        guard let range = sourceRange(forRun: "ó", in: rendered) else {
            return XCTFail("expected a source range on the bold run")
        }
        // "ż" is two UTF-8 bytes, so "ó" starts at byte 5 after "ż **".
        XCTAssertEqual(range, NSRange(location: 5, length: 2))
        XCTAssertEqual(sourceSlice(source, range), "ó")
    }

    func testSecondOccurrenceMapsToItsOwnPosition() {
        let source = "echo **echo**"
        let rendered = render(source)

        let nsString = rendered.text.string as NSString
        let firstRange = nsString.range(of: "echo")
        let secondRange = nsString.range(
            of: "echo",
            options: [],
            range: NSRange(
                location: NSMaxRange(firstRange),
                length: nsString.length - NSMaxRange(firstRange)
            )
        )
        guard firstRange.location != NSNotFound, secondRange.location != NSNotFound else {
            return XCTFail("expected two rendered echo runs")
        }

        // The first text node is "echo " — trailing space included.
        XCTAssertEqual(sourceRange(at: firstRange.location, in: rendered), NSRange(location: 0, length: 5))
        XCTAssertEqual(sourceRange(at: secondRange.location, in: rendered), NSRange(location: 7, length: 4))
    }
}
