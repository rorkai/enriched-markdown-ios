import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Kept apart so `scripts/benchmark.mjs` can skip them on bases without code highlighters.
extension PerformanceBenchmarks {
    private static let longCodeBlock = "```swift\n"
        + (1...200)
        .map { "    let value\($0) = compute(\($0), label: \"item \($0)\", scale: 0.\($0)) // step \($0)" }
        .joined(separator: "\n")
        + "\n```"

    func testRenderHighlightedCodeBlock() {
        let render = {
            MarkdownRenderer.render(
                Self.longCodeBlock,
                config: Self.config,
                codeBlockLayout: .scrollable,
                codeHighlighter: TokenHighlighter()
            )
        }
        let blocks = Self.codeBlockAttachments(in: render())
        XCTAssertEqual(blocks.count, 1)
        XCTAssertGreaterThan(blocks.first.map { Self.colorRuns(in: $0.attributedCode) } ?? 0, 4000)
        measure { _ = render() }
    }
}

/// Gives every token its own color run, like a grammar-based highlighter.
private struct TokenHighlighter: MarkdownCodeHighlighter {
    private static let colors: [UIColor] = [.systemBlue, .systemPink, .systemGreen, .systemOrange]

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        let tokens = (try? NSRegularExpression(pattern: "\\w+|[^\\s\\w]"))?
            .matches(in: code, range: NSRange(location: 0, length: (code as NSString).length)) ?? []
        return tokens.enumerated().map { index, token in
            MarkdownCodeHighlight(range: token.range, color: Self.colors[index % Self.colors.count])
        }
    }
}
