import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Kept apart so `scripts/benchmark.mjs` can skip them on bases without code block attachments.
extension PerformanceBenchmarks {
    private static let longPlainCodeBlock = "~~~\n"
        + (0..<4000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        + "\n~~~"

    private static let paddedCodeBlock = "~~~\n"
        + (0..<4000).map { "let value\($0) = \($0)".padding(toLength: 80, withPad: " ", startingAt: 0) }.joined(separator: "\n")
        + "\n~~~"

    func testRenderLongPlainCodeBlock() {
        let render = { MarkdownRenderer.render(Self.longPlainCodeBlock, config: Self.config, codeBlockLayout: .scrollable) }
        let blocks = Self.codeBlockAttachments(in: render())
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks.first.map { Self.colorRuns(in: $0.attributedCode) }, 1)
        measure { _ = render() }
    }

    /// Spaces pad every line to the same width.
    func testRenderPaddedCodeBlock() {
        let render = { MarkdownRenderer.render(Self.paddedCodeBlock, config: Self.config, codeBlockLayout: .scrollable) }
        XCTAssertEqual(Self.codeBlockAttachments(in: render()).count, 1)
        measure { _ = render() }
    }

    // MARK: - Fixture checks

    static func codeBlockAttachments(in text: NSAttributedString) -> [CodeBlockAttachment] {
        var attachments: [CodeBlockAttachment] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? CodeBlockAttachment { attachments.append(attachment) }
        }
        return attachments
    }

    static func colorRuns(in text: NSAttributedString) -> Int {
        var count = 0
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { _, _, _ in
            count += 1
        }
        return count
    }
}
