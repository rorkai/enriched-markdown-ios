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

    private static let longHighlightedLine = "```swift\n"
        + (1...1700).map { "v\($0)," }.joined(separator: " ")
        + "\n```"

    /// Scrolls a block of one long highlighted line from end to end in steps
    /// that each move the tile. Nothing draws the tile here, so this times the
    /// tile updates alone.
    func testTileUpdatesAlongALongHighlightedLine() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
        defer { window.isHidden = true }

        let textView = MarkdownTextView()
        textView.styleConfig = Self.config
        textView.frame = CGRect(x: 0, y: 0, width: 390, height: 100)
        window.addSubview(textView)
        textView.setMarkdownAttributedText(MarkdownRenderer.render(
            Self.longHighlightedLine,
            config: Self.config,
            codeBlockLayout: .scrollable,
            codeHighlighter: TokenHighlighter()
        ))
        textView.frame.size.height = textView.sizeThatFits(CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        textView.layoutIfNeeded()

        let block = try XCTUnwrap(textView.firstSubview(of: CodeBlockAttachmentView.self))
        let scrollView = try XCTUnwrap(block.firstSubview(of: UIScrollView.self))
        let end = scrollView.contentSize.width - scrollView.bounds.width
        XCTAssertGreaterThan(end, 50000)
        measure {
            for offset in stride(from: 0, through: end, by: 2000) {
                scrollView.contentOffset.x = offset
            }
            scrollView.contentOffset.x = 0
        }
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
