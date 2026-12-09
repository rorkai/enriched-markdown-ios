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
            XCTAssertTrue(shaped[index] === first[index], "line \(index)")
        }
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
