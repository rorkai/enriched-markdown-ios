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

    /// Releasing a block used to visit every line in the cache, so releasing
    /// ten times as many blocks took a hundred times as long.
    func testReleasingTenTimesTheBlocksTakesAboutTenTimesAsLong() {
        let line = CTLineCreateWithAttributedString(code("x"))
        func release(blockCount: Int) -> Double {
            fastest {
                let cache = CodeBlockLineCache(budget: 64 << 20)
                let owners = (0..<blockCount).map { _ in cache.makeOwner() }
                for owner in owners {
                    cache.insert(line, for: CodeBlockLineCache.Key(owner: owner, line: 0, piece: 0))
                }
                for owner in owners {
                    cache.removeAll(owner: owner)
                }
            }
        }
        let few = release(blockCount: 400)
        let many = release(blockCount: 4000)
        XCTAssertLessThan(many / few, 30, "few \(few), many \(many)")
    }

    func testALineLargerThanTheBudgetIsNotKept() {
        let cache = CodeBlockLineCache(budget: 4096)
        let line = CTLineCreateWithAttributedString(code(String(repeating: "x", count: 100)))
        XCTAssertGreaterThan(CodeBlockLineCache.cost(of: line), cache.budget)
        let key = CodeBlockLineCache.Key(owner: cache.makeOwner(), line: 0, piece: 0)
        cache.insert(line, for: key)
        XCTAssertNil(cache.line(for: key))
        XCTAssertEqual(cache.cost, 0)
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
