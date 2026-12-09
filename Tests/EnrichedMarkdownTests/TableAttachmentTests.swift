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
        | Head | Other | Mid |
        |---|--:|:-:|
        | ![Chart](https://example.invalid/chart.png) | x | [A](https://example.org/a)[B](https://example.org/b) |
        | | | |
        | 😀 | y | [😀](https://example.org/smile) |
        | \(chinese) | z | [👩🏽‍💻](https://example.org/coder) |
        | [link](https://example.org) | [w](https://example.org/w) | x |
        | [A](https://example.org/a)I | | |
        | x [L](https://example.org/l) | | |
        | مرحبا بالعالم | v | |
        | [مرحبا](https://example.org/ar) | t | |
        | ตอนนี้ฉันกำลังเรียนรู้ | ภาษา[ไทย](https://example.org/th) | |
        | မြန်မာ[စာ](https://example.org/my) | नमस्ते [दुनिया](https://example.org/hi) | |
        | བོད[ཡིག](https://example.org/bo) | | |
        """
        for recordsSourceSpans in [false, true] {
            var options = MarkdownParsingOptions.commonMark
            options.sourceSpans = recordsSourceSpans
            let rendered = MarkdownRenderer.render(markdown, config: config, options: options)
            var found: TableAttachment?
            rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
                found = found ?? value as? TableAttachment
            }
            let table = try XCTUnwrap(found)
            let label = "with source spans \(recordsSourceSpans)"

            for (row, cells) in table.model.rows.enumerated() {
                let heights = cells.enumerated().map { column, cell in
                    let size = CGSize(width: Self.textRect(row: row, column: column, in: table).width, height: .greatestFiniteMagnitude)
                    return ceil(cell.attributedText.boundingRect(with: size, options: Self.drawing, context: nil).height)
                }
                XCTAssertEqual(table.layout.rowHeights[row], (heights.max() ?? 0) + table.style.cellPaddingVertical * 2, "row \(row) \(label)")
            }

            let grid = TableGridView(attachment: table)
            grid.frame = CGRect(x: 0, y: 0, width: table.layout.totalWidth, height: table.layout.totalHeight)
            grid.layoutIfNeeded()
            assertCellsDrawAsStringDrawingDoes(in: grid, of: table, label)
            assertLinksOpenWhereTheirTextIsDrawn(in: grid, of: table, label)
        }
    }

    /// A 22 pt cell font on the default 20 pt cell lines painted the tops of letters above the
    /// cell's text, and a mark below the last line painted below it, where taps found no link.
    func testEveryPixelALinkPaintsOpensItWhenTheCellFontIsTallerThanItsLineHeight() throws {
        let markdown = """
        | Head | Other |
        |---|---|
        | Tall [\u{1EAE}g\u{0323} \u{00C5}j link](https://example.org/a) text | x |
        | \u{1EAE} [\u{1E30}\u{1EF9}](https://example.org/b) | [g\u{0323}y](https://example.org/c) |
        | j\u{0323}[y](https://example.org/d) | |
        """
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            var config = MarkdownStyleConfiguration.resolve(
                layers: [.default, MarkdownTheme { Table().font(size: 22) }],
                traitCollection: UITraitCollection(preferredContentSizeCategory: size)
            )
            config.link.underline = false
            let rendered = MarkdownRenderer.render(markdown, config: config)
            var found: TableAttachment?
            rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
                found = found ?? value as? TableAttachment
            }
            let table = try XCTUnwrap(found)
            let grid = TableGridView(attachment: table)
            grid.frame = CGRect(x: 0, y: 0, width: table.layout.totalWidth, height: table.layout.totalHeight)
            grid.layoutIfNeeded()
            for (row, cells) in table.model.rows.enumerated() {
                for (column, cell) in cells.enumerated() {
                    let textRect = Self.textRect(row: row, column: column, in: table)
                    let runs = Self.paintedRuns(of: cell.attributedText, in: textRect)
                    let linkInk = runs.filter { $0.link != nil }.flatMap(\.painted).map(\.x)
                    for (link, painted) in runs {
                        if let link {
                            let missed = painted.filter { grid.linkURL(at: $0)?.absoluteString != "\(link)" }
                            XCTAssertEqual(missed.count, 0, "\(link) at \(size.rawValue), first \(missed.prefix(3))")
                            continue
                        }
                        let overflow = painted.filter { point in
                            !textRect.contains(point) && !linkInk.contains { abs($0 - point.x) < 1 }
                        }
                        let opened = overflow.filter { grid.linkURL(at: $0) != nil }
                        XCTAssertEqual(opened.count, 0, "plain text at \(size.rawValue), first \(opened.prefix(3))")
                    }
                }
            }
        }
    }

    /// The pixels that each run of `text` with or without a link paints when the cell draws
    /// `text` in `textRect`, with any alpha.
    private static func paintedRuns(of text: NSAttributedString, in textRect: CGRect) -> [(link: Any?, painted: [CGPoint])] {
        var runs: [(link: Any?, painted: [CGPoint])] = []
        let whole = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.link, in: whole) { link, range, _ in
            let alone = NSMutableAttributedString(attributedString: text)
            alone.removeAttribute(.link, range: whole)
            alone.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: 0, length: range.location))
            let after = NSRange(location: range.upperBound, length: text.length - range.upperBound)
            alone.addAttribute(.foregroundColor, value: UIColor.clear, range: after)
            let painted = inkPoints(in: textRect.insetBy(dx: -8, dy: -8), opacity: 0) {
                alone.draw(with: textRect, options: drawing, context: nil)
            }
            runs.append((link, painted))
        }
        return runs
    }

    private static let drawing: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    private static func textRect(row: Int, column: Int, in table: TableAttachment) -> CGRect {
        let style = table.style
        return CGRect(
            x: table.layout.columnWidths[..<column].reduce(0, +) + style.cellPaddingHorizontal,
            y: table.layout.rowOrigins[row] + style.cellPaddingVertical,
            width: table.layout.columnWidths[column] - style.cellPaddingHorizontal * 2,
            height: table.layout.rowHeights[row] - style.cellPaddingVertical * 2
        )
    }

    private func assertCellsDrawAsStringDrawingDoes(in grid: TableGridView, of table: TableAttachment, _ label: String) {
        let drawn = Self.pixels(of: grid.bounds.size) { grid.cellTextView.draw(grid.bounds) }
        let expected = Self.pixels(of: grid.bounds.size) {
            for (row, cells) in table.model.rows.enumerated() {
                for (column, cell) in cells.enumerated() {
                    cell.attributedText.draw(with: Self.textRect(row: row, column: column, in: table), options: Self.drawing, context: nil)
                }
            }
        }
        let bytesPerRow = Int(ceil(grid.bounds.width)) * 2 * 4
        for (row, cells) in table.model.rows.enumerated() {
            for column in cells.indices {
                let style = table.style
                let cell = Self.textRect(row: row, column: column, in: table)
                    .insetBy(dx: -style.cellPaddingHorizontal, dy: -style.cellPaddingVertical)
                var difference = 0
                var ink = 0
                for pixelRow in Int(cell.minY * 2)..<Int(cell.maxY * 2) {
                    for index in (pixelRow * bytesPerRow + Int(cell.minX * 2) * 4)..<(pixelRow * bytesPerRow + Int(cell.maxX * 2) * 4) {
                        difference += abs(Int(drawn[index]) - Int(expected[index]))
                        ink += Int(expected[index])
                    }
                }
                XCTAssertLessThanOrEqual(difference * 100, ink, "row \(row), column \(column) \(label)")
            }
        }
    }

    /// Taps nine pixels of the drawn text of each link and of each run without one, from its top
    /// to its bottom, and the leftmost and rightmost pixels that each link paints at all.
    private func assertLinksOpenWhereTheirTextIsDrawn(in grid: TableGridView, of table: TableAttachment, _ label: String) {
        for (row, cells) in table.model.rows.enumerated() {
            for (column, cell) in cells.enumerated() {
                let text = cell.attributedText
                let textRect = Self.textRect(row: row, column: column, in: table)
                let style = table.style
                text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { link, range, _ in
                    let onlyLink = NSMutableAttributedString(attributedString: text)
                    onlyLink.removeAttribute(.link, range: NSRange(location: 0, length: text.length))
                    onlyLink.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: 0, length: range.location))
                    onlyLink.addAttribute(
                        .foregroundColor,
                        value: UIColor.clear,
                        range: NSRange(location: range.upperBound, length: text.length - range.upperBound)
                    )
                    let cellRect = textRect.insetBy(dx: -style.cellPaddingHorizontal, dy: -style.cellPaddingVertical)
                    let ink = Self.inkPoints(in: cellRect) { onlyLink.draw(with: textRect, options: Self.drawing, context: nil) }
                    let painted = Self.inkPoints(in: cellRect, opacity: 0) { onlyLink.draw(with: textRect, options: Self.drawing, context: nil) }
                    XCTAssertTrue(link == nil || !ink.isEmpty, "\(String(describing: link))")
                    let samples = ink.isEmpty ? [] : (0..<9).map { ink[$0 * (ink.count - 1) / 8] }
                    let edges = link == nil ? [] : [painted.min { $0.x < $1.x }, painted.max { $0.x < $1.x }].compactMap { $0 }
                    for tap in samples + edges {
                        XCTAssertEqual(
                            grid.linkURL(at: tap)?.absoluteString,
                            link.map { "\($0)" },
                            "tap at \(tap) in row \(row), column \(column) \(label)"
                        )
                    }
                }
            }
        }
    }

    /// The centers of the pixels inside `rect` that `draw` paints with an alpha above `opacity`,
    /// row by row. By default only pixels at least half opaque count.
    private static func inkPoints(in rect: CGRect, opacity: UInt8 = 128, drawing draw: () -> Void) -> [CGPoint] {
        let pixels = pixels(of: rect.size) {
            UIGraphicsGetCurrentContext()?.translateBy(x: -rect.minX, y: -rect.minY)
            draw()
        }
        let width = Int(ceil(rect.width)) * 2
        return stride(from: 3, to: pixels.count, by: 4).compactMap { index in
            guard pixels[index] > opacity else { return nil }
            let pixel = index / 4
            return CGPoint(x: rect.minX + (CGFloat(pixel % width) + 0.5) / 2, y: rect.minY + (CGFloat(pixel / width) + 0.5) / 2)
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
