import UIKit
import XCTest
@testable import EnrichedMarkdown
@testable import EnrichedMarkdownSyntaxHighlighting

final class SyntaxHighlightingCopyTests: XCTestCase {
    private let source = """
    Intro text.

    ```python
    def f(a, b):
        x = 1

        return "s"  # note
    ```

    - item

      ```js
      let a = 1;
      ```

    Outro.
    """

    private var config: MarkdownStyleConfiguration!
    private var plain: RenderedMarkdown!
    private var highlighted: RenderedMarkdown!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        config = highlightingConfig()
        plain = render(plugins: [])
        highlighted = render(plugins: [CodeHighlightingPlugin(highlighter: TreeSitterHighlighter())])
    }

    private func render(plugins: [any MarkdownRenderPlugin]) -> RenderedMarkdown {
        MarkdownRenderer.render(source, config: config, options: .commonMark, imageRequestHeaders: [:], plugins: plugins)
    }

    private func assertSameOutput(
        _ output: (RenderedMarkdown, NSRange) -> String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for location in 0..<plain.text.length {
            for length in 1...(plain.text.length - location) {
                let range = NSRange(location: location, length: length)
                XCTAssertEqual(output(highlighted, range), output(plain, range), "\(range)", file: file, line: line)
            }
        }
    }

    func testFixtureHighlightsWithoutChangingTheText() {
        XCTAssertEqual(highlighted.text.string, plain.text.string)
        XCTAssertNotEqual(highlighted.text, plain.text)
        XCTAssertEqual(highlighted.sourceMap, plain.sourceMap)
    }

    func testCopyAsMarkdownMatchesThePlainRender() {
        assertSameOutput { text, range in
            MarkdownExtractor.markdown(
                for: range, in: text.text, sourceMap: text.sourceMap, sourceMarkdown: self.source
            )
        }
    }

    func testReconstructedMarkdownMatchesThePlainRender() {
        assertSameOutput { text, range in
            MarkdownExtractor.extractMarkdown(from: text.text, sourceMap: text.sourceMap, in: range)
        }
    }

    func testReconstructedMarkdownClosesTheFence() {
        let full = NSRange(location: 0, length: highlighted.text.length)
        let markdown = MarkdownExtractor.extractMarkdown(from: highlighted.text, sourceMap: highlighted.sourceMap, in: full)

        XCTAssertEqual(markdown?.components(separatedBy: "```").count, 5, "two blocks, each opened and closed")
    }

    func testCopiedHTMLMatchesThePlainRender() {
        assertSameOutput { text, range in
            MarkdownHTMLGenerator.generateHTML(from: text.text, sourceMap: text.sourceMap, in: range, config: self.config)
        }
    }
}
