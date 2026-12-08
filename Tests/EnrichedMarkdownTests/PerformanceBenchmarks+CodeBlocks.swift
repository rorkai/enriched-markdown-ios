import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Benchmarks of scrollable code blocks, kept out of the shared suite so the
/// benchmark script can leave them out of a base that predates the API.
extension PerformanceBenchmarks {
    /// One 4,000-line block without a language, which nothing colors.
    private static let longPlainCodeBlock = "~~~\n"
        + (0..<4000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        + "\n~~~"

    func testRenderLongPlainCodeBlock() {
        let render = { MarkdownRenderer.render(Self.longPlainCodeBlock, config: Self.config, codeBlockLayout: .scrollable) }
        let blocks = Self.codeBlockAttachments(in: render())
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks.first.map { Self.colorRuns(in: $0.attributedCode) }, 1)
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
