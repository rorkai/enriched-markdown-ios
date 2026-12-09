import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class TableAttachmentTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    func testTableRendersAsSingleAttachment() {
        let rendered = MarkdownRenderer.render(
            "before\n\n| A | B |\n|---|---|\n| one | two |\n\nafter",
            config: config
        )

        var attachments: [TableAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let table = value as? TableAttachment { attachments.append(table) }
        }

        XCTAssertEqual(attachments.count, 1)
        let attachment = attachments[0]
        XCTAssertEqual(attachment.model.columnCount, 2)
        XCTAssertEqual(attachment.model.rows.count, 2)
        XCTAssertTrue(attachment.model.rows[0].allSatisfy(\.isHeader))
        XCTAssertFalse(attachment.model.rows[1].contains { $0.isHeader })
        XCTAssertTrue(rendered.string.contains("before"))
        XCTAssertTrue(rendered.string.contains("after"))
    }

    func testAdjacentLinksToOneURLInACellCopyAsTwoLinks() throws {
        let store = MarkdownRenderStore()
        store.renderFirstFrameIfNeeded(MarkdownRenderInputs(markdown: "| [A](u)[B](u) |\n|---|", config: config))
        let rendered = store.attributedText
        var attachment: TableAttachment?
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let table = value as? TableAttachment { attachment = table }
        }

        XCTAssertEqual(try XCTUnwrap(attachment).model.rows[0][0].markdownText, "[A](u)[B](u)")
    }

    func testColumnWidthsAreClampedAndHeightsAccumulate() {
        let longText = String(repeating: "wide content ", count: 30)
        let rendered = MarkdownRenderer.render(
            "| A | B |\n|---|---|\n| x | \(longText) |",
            config: config
        )
        var attachment: TableAttachment?
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let table = value as? TableAttachment { attachment = table }
        }
        guard let attachment else { return XCTFail("no table attachment") }

        let horizontalPadding = attachment.style.cellPaddingHorizontal * 2
        // The long column wraps near the 300pt cap: its width lands at the
        // last word boundary at or under the cap.
        XCTAssertEqual(attachment.layout.columnWidths[0], TableAttachmentStyle.minColumnWidth)
        XCTAssertLessThanOrEqual(
            attachment.layout.columnWidths[1],
            TableAttachmentStyle.maxColumnWidth + horizontalPadding
        )
        XCTAssertGreaterThan(attachment.layout.columnWidths[1], TableAttachmentStyle.maxColumnWidth * 0.8)
        XCTAssertEqual(attachment.layout.rowHeights.count, 2)
        XCTAssertGreaterThan(attachment.layout.rowHeights[1], attachment.layout.rowHeights[0])
        XCTAssertEqual(
            attachment.layout.totalHeight,
            attachment.layout.rowHeights.reduce(0, +) + attachment.style.borderWidth
        )
    }

    /// Breaks silently with an undeclared UTI, nil contents, or an
    /// attachment-side viewProvider override.
    func testProviderViewIsInstalledInTextView() {
        let rendered = MarkdownRenderer.render(
            "before\n\n| A | B |\n|---|---|\n| one | two |\n\nafter",
            config: config
        )

        let textView = MarkdownTextView()
        textView.styleConfig = config
        textView.frame = CGRect(x: 0, y: 0, width: 380, height: 10)
        textView.setMarkdownAttributedText(rendered)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 1000))
        window.addSubview(textView)
        window.makeKeyAndVisible()
        let fitted = textView.sizeThatFits(CGSize(width: 380, height: CGFloat.greatestFiniteMagnitude))
        textView.frame.size.height = fitted.height
        textView.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        textView.layoutIfNeeded()

        XCTAssertNotNil(textView.firstSubview(of: TableAttachmentView.self))
        window.isHidden = true
    }

    func testCellsKeepTheHeightsPixelsAndLinkPositionsOfStringDrawingWhetherOrNotTheyCanFade() throws {
        config.link.underline = false
        let chinese = String(repeating: "中文", count: 24)
        let markdown = """
        | Head | Other |
        |---|--:|
        | ![Chart](https://example.invalid/chart.png) | x |
        | | |
        | 😀 | y |
        | \(chinese) | z |
        | [link](https://example.org) | w |
        | مرحبا بالعالم | v |
        | [مرحبا](https://example.org/ar) | t |
        | ตอนนี้ฉันกำลังเรียนรู้ | u |
        """
        let drawing: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        for recordsSourceSpans in [false, true] {
            var options = MarkdownParsingOptions.commonMark
            options.sourceSpans = recordsSourceSpans
            let rendered = MarkdownRenderer.render(markdown, config: config, options: options)
            var found: TableAttachment?
            rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
                found = found ?? value as? TableAttachment
            }
            let table = try XCTUnwrap(found)
            let layout = table.layout
            let style = table.style
            let textRects = table.model.rows.indices.map { row in
                var left: CGFloat = 0
                return layout.columnWidths.map { width in
                    defer { left += width }
                    return CGRect(
                        x: left + style.cellPaddingHorizontal,
                        y: layout.rowOrigins[row] + style.cellPaddingVertical,
                        width: width - style.cellPaddingHorizontal * 2,
                        height: layout.rowHeights[row] - style.cellPaddingVertical * 2
                    )
                }
            }

            for (row, cells) in table.model.rows.enumerated() {
                let heights = cells.enumerated().map { column, cell in
                    let size = CGSize(width: textRects[row][column].width, height: .greatestFiniteMagnitude)
                    return ceil(cell.attributedText.boundingRect(with: size, options: drawing, context: nil).height)
                }
                XCTAssertEqual(
                    layout.rowHeights[row],
                    (heights.max() ?? 0) + style.cellPaddingVertical * 2,
                    "row \(row) with source spans \(recordsSourceSpans)"
                )
            }

            let grid = TableGridView(attachment: table)
            grid.frame = CGRect(x: 0, y: 0, width: layout.totalWidth, height: layout.totalHeight)
            grid.layoutIfNeeded()
            let drawn = Self.pixels(of: grid.bounds.size) { grid.cellTextView.draw(grid.bounds) }
            let expected = Self.pixels(of: grid.bounds.size) {
                for (row, cells) in table.model.rows.enumerated() {
                    for (column, cell) in cells.enumerated() {
                        cell.attributedText.draw(with: textRects[row][column], options: drawing, context: nil)
                    }
                }
            }
            let bytesPerRow = Int(ceil(grid.bounds.width)) * 2 * 4
            for (row, cells) in table.model.rows.enumerated() {
                for column in cells.indices {
                    let cell = textRects[row][column].insetBy(dx: -style.cellPaddingHorizontal, dy: -style.cellPaddingVertical)
                    var difference = 0
                    var ink = 0
                    var center = CGPoint.zero
                    var alphaSum: CGFloat = 0
                    for pixelRow in Int(cell.minY * 2)..<Int(cell.maxY * 2) {
                        for pixelColumn in Int(cell.minX * 2)..<Int(cell.maxX * 2) {
                            let index = pixelRow * bytesPerRow + pixelColumn * 4
                            for channel in index..<(index + 4) {
                                difference += abs(Int(drawn[channel]) - Int(expected[channel]))
                                ink += Int(expected[channel])
                            }
                            let alpha = CGFloat(expected[index + 3])
                            center.x += CGFloat(pixelColumn) * alpha
                            center.y += CGFloat(pixelRow) * alpha
                            alphaSum += alpha
                        }
                    }
                    let place = "row \(row), column \(column), with source spans \(recordsSourceSpans)"
                    XCTAssertLessThanOrEqual(difference * 100, ink, place)
                    let text = cells[column].attributedText
                    guard text.length > 0, let link = text.attribute(.link, at: 0, effectiveRange: nil) else { continue }
                    let tap = CGPoint(x: center.x / alphaSum / 2, y: center.y / alphaSum / 2)
                    XCTAssertEqual(grid.linkURL(at: tap)?.absoluteString, "\(link)", place)
                }
            }
        }
    }

    private static func pixels(of size: CGSize, drawing draw: () -> Void) -> [UInt8] {
        let width = Int(ceil(size.width)) * 2
        let height = Int(ceil(size.height)) * 2
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 2, y: -2)
            UIGraphicsPushContext(context)
            draw()
            UIGraphicsPopContext()
        }
        return bytes
    }
}
