import CoreText
import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Measures how work grows with the size of a block, as a ratio of two sizes
/// timed in the same run, so the machine's load cancels out.
@MainActor
final class CodeBlockLinesTests: XCTestCase {
    private let menlo = UIFont(name: "Menlo-Regular", size: 14) ?? .monospacedSystemFont(ofSize: 14, weight: .regular)

    private func code(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: menlo])
    }

    /// The shortest of five runs of `work`, in seconds.
    private func fastest(_ work: () -> Void) -> Double {
        (0..<5).map { _ in
            let start = CFAbsoluteTimeGetCurrent()
            work()
            return CFAbsoluteTimeGetCurrent() - start
        }.min() ?? 0
    }

    /// The last tile of a paragraph of Hebrew lines joined by U+2028 used to
    /// build a typesetter over the whole paragraph, so it took forty times as
    /// long in a paragraph ten times as long.
    func testTheLastTileOfALongRightToLeftParagraphTakesAboutAsLongAsOfAShortOne() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 390, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        func lastTile(lineCount: Int) -> Double {
            let text = code(Array(repeating: "\u{05D0}", count: lineCount).joined(separator: "\u{2028}"))
            var blocks = (0..<5).map { _ in CodeBlockLines(attributedCode: text) }
            return fastest {
                let lines = blocks.removeLast()
                let tile = CGRect(x: 0, y: lines.size.height - 900, width: 390, height: 900)
                let painted = lines.paintedArea(from: tile.minY, to: tile.maxY)
                lines.draw(painted.lines, in: context, rect: tile, traitCollection: .current)
            }
        }
        let short = lastTile(lineCount: 400)
        let long = lastTile(lineCount: 4000)
        XCTAssertLessThan(long / short, 10, "short \(short), long \(long)")
    }

    /// Looking for a place to cut a long line inside one grapheme cluster
    /// found the cluster's end again for every candidate, so four times the
    /// accents took sixteen times as long.
    func testALongClusterOfAccentsTakesTimeInProportionToItsLength() {
        func build(accents: Int) -> Double {
            let text = code("a" + String(repeating: "\u{0301}", count: accents))
            return fastest { _ = CodeBlockLines(attributedCode: text) }
        }
        let short = build(accents: 4000)
        let long = build(accents: 16000)
        XCTAssertLessThan(long / short, 8, "short \(short), long \(long)")
    }

    /// A tab late in a long line used to keep the line from being cut, so
    /// every tile shaped all 52,000 characters again.
    func testATileOfALongLineWithALateTabTakesAboutAsLongAsWithout() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 390, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        func firstTile(ending end: String) -> Double {
            let text = NSMutableAttributedString(attributedString: code(String(repeating: "abcd", count: 13000) + end))
            for location in stride(from: 0, to: 52000, by: 8) {
                text.addAttribute(.foregroundColor, value: UIColor.systemRed, range: NSRange(location: location, length: 4))
            }
            let lines = CodeBlockLines(attributedCode: text)
            let tile = CGRect(x: 0, y: 0, width: 390, height: 40)
            let painted = lines.paintedArea(from: tile.minY, to: tile.maxY)
            XCTAssertEqual(lines.draw(painted.lines, in: context, rect: tile, traitCollection: .current), 0)
            return fastest {
                for _ in 0..<10 {
                    lines.draw(painted.lines, in: context, rect: tile, traitCollection: .current)
                }
            }
        }
        let withoutTab = firstTile(ending: "z")
        let withTab = firstTile(ending: "\tz")
        XCTAssertLessThan(withTab / withoutTab, 5, "without \(withoutTab), with \(withTab)")
    }

    /// A paragraph with right-to-left text whose lines shape differently on
    /// their own used to keep its typesetter, which held 2.4 MiB for 4,000
    /// lines that alternate an alef and a parenthesis.
    func testLinesThatAlternateHebrewAndParenthesesKeepLittleMemory() throws {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight
        let lines = (0..<4000).map { $0.isMultiple(of: 2) ? "\u{05D0}" : "(" }
        func text(block: Int) -> NSAttributedString {
            let paragraphs = (0..<8).map { (["\(block * 8 + $0)"] + lines).joined(separator: "\u{2028}") }
            return NSAttributedString(string: paragraphs.joined(separator: "\n"), attributes: [.font: menlo, .paragraphStyle: style])
        }
        let texts = (0..<3).map(text(block:))
        var blocks: [CodeBlockLines] = []
        let before = heapInUse()
        for text in texts {
            autoreleasepool { blocks.append(CodeBlockLines(attributedCode: text)) }
        }
        let perBlock = Double(heapInUse() - before) / 3 / 1_048_576
        XCTAssertEqual(blocks.count, 3)
        XCTAssertLessThan(perBlock, 8, "\(perBlock) MiB a block")
    }

    /// A tile that moves keeps most of its lines, so it reuses the lines its
    /// last draw shaped and keeps none that it no longer draws.
    func testATileThatMovesReusesTheLinesItKeepsAndDropsTheRest() throws {
        let lines = CodeBlockLines(attributedCode: code((0..<20).map { "let line\($0) = \($0)" }.joined(separator: "\n")))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        var shaped = CodeBlockLines.ShapedLines()
        lines.draw(Array(0..<10), in: context, rect: rect, traitCollection: .current, reusing: &shaped)
        let first = shaped
        lines.draw(Array(5..<15), in: context, rect: rect, traitCollection: .current, reusing: &shaped)
        XCTAssertEqual(Set(shaped.keys), Set(5..<15))
        for index in 5..<10 {
            XCTAssertTrue(shaped[index]?.line === first[index]?.line, "line \(index)")
        }
    }

    /// Every copy of the same right-to-left line used to look through all the copies before
    /// it, so four times the lines took sixteen times as long.
    func testIdenticalRightToLeftLinesTakeTimeInProportionToTheirCount() {
        func build(lineCount: Int) -> Double {
            let text = code(Array(repeating: "\u{05D0}", count: lineCount).joined(separator: "\n"))
            return fastest { _ = CodeBlockLines(attributedCode: text) }
        }
        let short = build(lineCount: 1000)
        let long = build(lineCount: 4000)
        XCTAssertLessThan(long / short, 8, "short \(short), long \(long)")
    }

    /// Each render of streamed code used to shape every line of the block again, though only
    /// its end changed. The line before the new one gains a line break, and it used to be
    /// shaped again for that.
    func testARenderAfterMoreCodeStreamsInShapesOnlyTheLinesThatChanged() throws {
        let lines = ["let x = 1", String(repeating: "a", count: 1200), "\u{05D0} = 2\u{2028}\u{05D1} = 3", "let y = 4"]
        let first = render(lines.joined(separator: "\n"))
        let streamed = render((lines + ["let z = 5"]).joined(separator: "\n"), after: first.text)
        let fresh = render((lines + ["let z = 5"]).joined(separator: "\n"))
        XCTAssertEqual(fresh.block.shapedLineCount, 6)
        XCTAssertEqual(streamed.block.shapedLineCount, 1)
        XCTAssertEqual(streamed.block.size, fresh.block.size)
        XCTAssertEqual(try image(of: streamed.block), try image(of: fresh.block))
    }

    /// A line inserted near the top used to shape every line below it again, because those
    /// lines moved.
    func testALineInsertedAboveOthersShapesOnlyItself() throws {
        let lines = (0..<30).map { "let value\($0) = \($0)" } + [
            String(repeating: "b", count: 1200),
            "\u{05D0} = 2\u{2028}\u{05D1} = 3",
            "let last = 1"
        ]
        let first = render(lines.joined(separator: "\n"))
        let insertedCode = (["let inserted = 0"] + lines).joined(separator: "\n")
        let inserted = render(insertedCode, after: first.text)
        let fresh = render(insertedCode)
        XCTAssertEqual(inserted.block.shapedLineCount, 1)
        XCTAssertEqual(inserted.block.size, fresh.block.size)
        XCTAssertEqual(try image(of: inserted.block), try image(of: fresh.block))
    }

    /// Lines joined by line separators form one paragraph, and a line appended to them used to
    /// shape all of them again.
    func testALineAppendedAfterALineSeparatorShapesOnlyItself() throws {
        let lines = (0..<12).map { $0.isMultiple(of: 3) ? String(repeating: "c\($0)", count: 600) : "let value\($0) = \($0)" }
        let first = render(lines.joined(separator: "\u{2028}"))
        let streamedCode = (lines + ["let last = 1"]).joined(separator: "\u{2028}")
        let streamed = render(streamedCode, after: first.text)
        let fresh = render(streamedCode)
        XCTAssertEqual(streamed.block.shapedLineCount, 1)
        XCTAssertEqual(streamed.block.size, fresh.block.size)
        XCTAssertEqual(try image(of: streamed.block), try image(of: fresh.block))
    }

    /// A line whose characters or colors changed between renders has to be shaped again, and
    /// no other line does.
    func testOnlyALineThatChangedItsTextOrColorIsShapedAgain() {
        let code = (0..<6).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let first = render(code)
        let recolored = render(code, after: first.text, colors: WordColors(red: "value2"))
        XCTAssertEqual(recolored.block.shapedLineCount, 1)
        let editedCode = code.replacingOccurrences(of: "value4 = 4", with: "value4 = 9")
        let edited = render(editedCode, after: recolored.text, colors: WordColors(red: "value2"))
        XCTAssertEqual(edited.block.shapedLineCount, 1)
        let unchanged = render(editedCode, after: edited.text, colors: WordColors(red: "value2"))
        XCTAssertEqual(unchanged.block.shapedLineCount, 0)
    }

    /// Colors each word blue, or red if it is `red`.
    private struct WordColors: MarkdownCodeHighlighter {
        var red: String?

        func highlights(
            in code: String,
            language: String,
            config: MarkdownStyleConfiguration,
            traitCollection: UITraitCollection
        ) -> [MarkdownCodeHighlight] {
            let text = code as NSString
            var highlights: [MarkdownCodeHighlight] = []
            text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byWords) { word, range, _, _ in
                highlights.append(MarkdownCodeHighlight(range: range, color: word == red ? .systemRed : .systemBlue))
            }
            return highlights
        }
    }

    /// Each copy of a long line kept glyphs of its own, so 128 copies of a 16,384-character
    /// line kept 16 MiB of glyphs instead of 0.15 MiB.
    func testIdenticalLongLinesShareTheirGlyphs() {
        let line = String(repeating: "let value = 1; ", count: 100)
        let lines = CodeBlockLines(attributedCode: code(Array(repeating: line, count: 8).joined(separator: "\n")))

        XCTAssertEqual(lines.count, 8)
        XCTAssertEqual(lines.shapedLineCount, 1)
    }

    /// A long line that streamed in after an equal one used to shape glyphs of its own, because
    /// only glyphs shaped in the same render were shared, so eight equal lines kept eight copies.
    func testEqualLongLinesThatStreamInShareTheirGlyphs() {
        let line = String(repeating: "let value = 1; ", count: 100)
        let half = String(line.prefix(line.count / 2))
        var previous: NSAttributedString?
        var block: CodeBlockLines?
        for count in 1...8 {
            for last in [half, line] {
                let rendered = render((Array(repeating: line, count: count - 1) + [last]).joined(separator: "\n"), after: previous)
                previous = rendered.text
                block = rendered.block
            }
        }

        XCTAssertEqual(block?.count, 8)
        XCTAssertEqual(block?.shapedTexts.count, 1)
    }

    /// A long row added above rows equal to it shaped glyphs of its own, because a render looked
    /// only at the rows above a row for glyphs to share. Twenty updates that each added the same
    /// row at the top kept twenty copies of its glyphs.
    func testALongLineAddedAboveEqualLinesSharesTheirGlyphs() {
        let row = String(repeating: "zA ", count: 800)
        var code = ""
        var block: CodeBlockLines?
        for update in 1...20 {
            code = "header-\(update)\n\(row)\nmarker-\(update)\n" + code
            block = CodeBlockLines(attributedCode: self.code(code), previous: block)
        }

        XCTAssertEqual(block?.shapedTexts.count, 1)
    }

    /// The default typesetter leaves out ligatures in a long line, and the block set a long line
    /// of a font that ligates with it. A line of "config " in 20 pt Thonburi came out 837.5 pt
    /// wider than TextKit sets it, and Menlo with common ligatures turned on came out at another
    /// width after the line streamed in than in a fresh render.
    func testALongLineInAFontThatLigatesIsAsWideAsTheUnboundedTypesetterSetsIt() throws {
        let line = String(repeating: "config ", count: 1_600) + "x"
        let thonburi = try XCTUnwrap(UIFont(name: "Thonburi", size: 20))
        let ligatures: [[UIFontDescriptor.FeatureKey: Int]] = [[.type: kLigaturesType, .selector: kCommonLigaturesOnSelector]]
        let ligatingMenlo = UIFont(descriptor: menlo.fontDescriptor.addingAttributes([.featureSettings: ligatures]), size: 20)
        for font in [thonburi, ligatingMenlo] {
            let text = NSAttributedString(string: line, attributes: [.font: font])
            let typesetter = try XCTUnwrap(CTTypesetterCreateWithAttributedStringAndOptions(
                text, [kCTTypesetterOptionAllowUnboundedLayout: kCFBooleanTrue] as CFDictionary
            ))
            let unbounded = CTLineGetTypographicBounds(CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: text.length)), nil, nil, nil)
            let half = CodeBlockLines(attributedCode: text.attributedSubstring(from: NSRange(location: 0, length: text.length / 2)))

            XCTAssertEqual(CodeBlockLines(attributedCode: text).size.width, unbounded, accuracy: 0.5, "\(font.fontName)")
            XCTAssertEqual(CodeBlockLines(attributedCode: text, previous: half).size.width, unbounded, accuracy: 0.5, "\(font.fontName)")
        }
    }

    /// One plain header above long rows with emoji made the block typeset all of its code for
    /// that one line, and then each row again, so a log of such rows took a third longer to lay
    /// out with a header than without one.
    func testAPlainHeaderAboveRowsWithEmojiTypesetsTheCodeOnce() {
        let rows = (0..<50).map { "\u{1F7E2} \($0) " + String(repeating: "request ok ", count: 110) }
        let text = code((["level message"] + rows).joined(separator: "\n"))
        let start = CodeBlockShapedText.typesetLength.withLock { $0 }
        _ = CodeBlockLines(attributedCode: text)

        XCTAssertLessThanOrEqual(CodeBlockShapedText.typesetLength.withLock { $0 } - start, text.length)
    }

    /// Core Text's limit can move glyphs in Courier, so long rows need a typesetter without it.
    /// Each row got one of its own, and a log of 1,000 rows took 54 to 62 ms instead of 47 to 51.
    func testDistinctLongRowsInCourierShareOneTypesetter() throws {
        let courier = try XCTUnwrap(UIFont(name: "Courier", size: 14))
        let rows = (0..<50).map { "\($0) " + String(repeating: "request ok ", count: 110) }
        let text = NSAttributedString(string: rows.joined(separator: "\n"), attributes: [.font: courier])
        let start = CodeBlockShapedText.typesetterCount.withLock { $0 }
        _ = CodeBlockLines(attributedCode: text)

        XCTAssertLessThanOrEqual(CodeBlockShapedText.typesetterCount.withLock { $0 } - start, 2)
    }

    /// The second distinct long row created one typesetter over the rest of the code, which
    /// typeset 200 copies of a row that take the glyphs of its first copy.
    func testRepeatedLongRowsAreTypesetOnce() throws {
        let courier = try XCTUnwrap(UIFont(name: "Courier", size: 14))
        let warning = "warning " + String(repeating: "slow request ", count: 90)
        let row = "error " + String(repeating: "接続がタイムアウトしました。", count: 80)
        let code = ([warning] + Array(repeating: row, count: 200)).joined(separator: "\n")
        let text = NSAttributedString(string: code, attributes: [.font: courier])
        let start = CodeBlockShapedText.typesetLength.withLock { $0 }
        _ = CodeBlockLines(attributedCode: text)

        let typeset = CodeBlockShapedText.typesetLength.withLock { $0 } - start
        XCTAssertLessThanOrEqual(typeset, warning.utf16.count + row.utf16.count + 2)
    }

    /// The colors of a line were found by identity only. A highlighter that tags each token
    /// and makes a color object for it added one color to the line for each of 4,096 tokens.
    func testEqualColorsInObjectsOfTheirOwnShareOneEntry() throws {
        let text = NSMutableAttributedString(attributedString: code(String(repeating: "Ab12", count: 4_096)))
        func color(_ token: Int) -> UIColor {
            UIColor(red: token.isMultiple(of: 2) ? 0.7 : 0.3, green: 0.2, blue: 0.4, alpha: 1)
        }
        for token in 0..<4_096 {
            let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color(token), .init("Token"): token]
            text.addAttributes(attributes, range: NSRange(location: token * 4, length: 4))
        }
        let lines = CodeBlockLines(attributedCode: text)

        XCTAssertFalse(color(0) === color(2))
        XCTAssertEqual(try XCTUnwrap(lines.shapedTexts.first).colors.count, 2)
    }

    /// Long log lines that differ only in a request ID have the same `NSString` hash, so each
    /// line was compared with every line before it, and 4,000 of them took 1 s instead of 0.2 s.
    func testLongLinesWithTheSameStringHashTakeTimeInProportionToTheirCount() {
        let start = "{\"level\":\"info\",\"service\":\"api\",\"path\":\"/v1/projects\",\"request\":\""
        let end = "\",\"message\":\"" + String(repeating: "x", count: 1200) + "\"}"
        func build(lineCount: Int) -> Double {
            let text = code((0..<lineCount).map { start + String(format: "%08d", $0) + end }.joined(separator: "\n"))
            return fastest { _ = CodeBlockLines(attributedCode: text) }
        }
        let lines = [start + "00000001" + end, start + "00000002" + end] as [NSString]
        XCTAssertEqual(lines[0].hash, lines[1].hash)

        let ratio = build(lineCount: 2_000) / build(lineCount: 250)
        XCTAssertLessThan(ratio, 12, "8 times the lines took \(ratio) times as long")
    }

    /// A streamed render kept the render before it alive through the renderer that read it, so
    /// a long stream kept every text and code block it made.
    func testAStreamedRenderKeepsNoEarlierRenderAlive() {
        let earlier = NSHashTable<AnyObject>.weakObjects()
        var last: NSAttributedString?
        autoreleasepool {
            var previous: NSAttributedString?
            for count in 1...20 {
                let code = (0..<count).map { "let value\($0) = \($0)" }.joined(separator: "\n")
                let rendered = render(code, after: previous)
                if let previous {
                    earlier.add(previous)
                    previous.enumerateAttribute(.attachment, in: NSRange(location: 0, length: previous.length)) { value, _, _ in
                        if let attachment = value as? CodeBlockAttachment {
                            earlier.add(attachment)
                            earlier.add(attachment.lines)
                        }
                    }
                }
                previous = rendered.text
            }
            last = previous
        }

        XCTAssertNotNil(last)
        XCTAssertEqual(earlier.allObjects.count, 0)
    }

    /// Renders `code` as a highlighted code block, after the render in `previous` if there is one.
    private func render(
        _ code: String,
        after previous: NSAttributedString? = nil,
        colors: WordColors = WordColors()
    ) -> (text: NSAttributedString, block: CodeBlockLines) {
        var config = MarkdownStyleConfiguration.baseline()
        config.codeBlock.font = menlo
        let text = MarkdownRenderer.render(
            "```swift\n\(code)\n```",
            config: config,
            options: .commonMark,
            imageRequestHeaders: [:],
            plugins: [CodeHighlightingPlugin(highlighter: colors)],
            codeBlockLayout: .scrollable,
            previous: previous
        ).text
        return (text, CodeBlockAttachment.lines(in: text)[0])
    }

    /// The pixels of every line of `lines`, drawn at once.
    private func image(of lines: CodeBlockLines) throws -> Data {
        let rect = CGRect(origin: .zero, size: lines.size).insetBy(dx: -10, dy: -10)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(ceil(rect.width)), height: Int(ceil(rect.height)), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 10, y: 10)
        lines.draw(lines.paintedArea(from: rect.minY, to: rect.maxY).lines, in: context, rect: rect, traitCollection: .current)
        let data = try XCTUnwrap(context.data)
        return Data(bytes: data, count: context.bytesPerRow * context.height)
    }

    private func heapInUse() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return statistics.size_in_use
    }

    /// A trailing space used to measure the ink of every glyph of its line.
    func testTrailingSpacesAddLittleToMeasuring() {
        let plain = code(Array(repeating: String(repeating: "x", count: 200), count: 1000).joined(separator: "\n"))
        let spaced = code(Array(repeating: String(repeating: "x", count: 200) + " ", count: 1000).joined(separator: "\n"))
        let withoutSpaces = fastest { _ = CodeBlockLines(attributedCode: plain) }
        let withSpaces = fastest { _ = CodeBlockLines(attributedCode: spaced) }
        XCTAssertLessThan(withSpaces / withoutSpaces, 2, "without \(withoutSpaces), with \(withSpaces)")
    }
}
