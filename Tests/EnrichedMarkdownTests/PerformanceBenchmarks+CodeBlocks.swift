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

    /// One line of JSON whose names another font draws, as an API response might print it.
    private static let mixedScriptJSON = "~~~\n["
        + (1...1000).map { "{\"id\":\($0),\"name\":\"東京\"}" }.joined(separator: ",")
        + "]\n~~~"

    /// Builds the pane of a block and draws its first tile.
    func testFirstTileOfMixedScriptJSON() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
        defer { window.isHidden = true }
        let rendered = MarkdownRenderer.render(Self.mixedScriptJSON, config: Self.config, codeBlockLayout: .scrollable)
        let attachment = try XCTUnwrap(Self.codeBlockAttachments(in: rendered).first)
        let firstTile = {
            let view = CodeBlockAttachmentView(attachment: attachment)
            window.addSubview(view)
            view.frame = CGRect(x: 0, y: 0, width: 390, height: attachment.layout.totalHeight)
            view.layoutIfNeeded()
            let codeView = view.firstSubview(of: CodeBlockContentView.self)
            codeView?.layer.displayIfNeeded()
            view.removeFromSuperview()
            return codeView
        }
        XCTAssertTrue(try Self.paints(XCTUnwrap(firstTile())))
        measure { _ = firstTile() }
    }

    /// Whether anything the view draws is not transparent.
    private static func paints(_ view: UIView) -> Bool {
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        guard width > 0, height > 0, let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        view.layer.render(in: context)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<width * height).contains { pixels[$0 * 4 + 3] > 0 }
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
