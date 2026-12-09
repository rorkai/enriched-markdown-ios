import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class SourceMapTests: XCTestCase {
    private func render(_ markdown: String, config: MarkdownStyleConfiguration) -> RenderedMarkdown {
        MarkdownRenderer.render(markdown, config: config, options: .commonMark, imageRequestHeaders: [:], plugins: [])
    }

    func testRunsFollowTheSpacingBeforeBlocksAndTheEndOfTheDocument() {
        var config = MarkdownStyleConfiguration.baseline()
        config.paragraph.marginTop = 8
        config.blockquote.marginTop = 8
        config.list.marginTop = 8
        config.heading1.marginTop = 8
        let markdown = "# Title\n\nfirst\n\n> quoted\n>\n> - item\n\nlast\n\n```\ncode\n```\n"
        let rendered = render(markdown, config: config)
        let text = rendered.text.string as NSString
        let bytes = Array(markdown.utf8)

        let runs = rendered.sourceMap.runs.map { run -> [String] in
            let source = run.sourceRange.flatMap { String(bytes: bytes[$0.location..<NSMaxRange($0)], encoding: .utf8) }
            return [text.substring(with: run.range), source ?? ""]
        }

        XCTAssertEqual(runs, [
            ["Title", "Title"], ["first", "first"], ["quoted", "quoted"], ["item", "item"], ["last", "last"], ["code", "code\n"]
        ])
        XCTAssertTrue(text.hasSuffix("code"))
    }

    func testRunsSplitWhereNodesMeetEvenIfTheyLookTheSame() {
        let rendered = render("[A](u)[B](u)", config: .baseline())
        func parts(of text: NSAttributedString, textStart: Int = 0) -> [String] {
            var parts: [String] = []
            let whole = NSRange(location: 0, length: text.length)
            rendered.sourceMap.enumerateRuns(of: text, in: whole, textStart: textStart) { _, part, source, _ in
                let sourceRange = source?.sourceRange.map { "source \($0.location) \($0.length)" } ?? "no source"
                parts.append("\((text.string as NSString).substring(with: part)) at \(part.location), \(sourceRange)")
            }
            return parts
        }
        let second = rendered.text.attributedSubstring(from: NSRange(location: 1, length: 1))

        XCTAssertEqual(parts(of: rendered.text), ["A at 0, source 1 1", "B at 1, source 7 1"])
        XCTAssertEqual(parts(of: second, textStart: 1), ["B at 0, source 7 1"])
    }

    func testAnEmptyRangeHasNoCharacterWithASourcePosition() {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        let rendered = MarkdownRenderer.render("abc", config: .baseline(), options: options, imageRequestHeaders: [:], plugins: [])

        XCTAssertEqual(rendered.sourceMap.firstCharacterWithSourcePosition(in: NSRange(location: 1, length: 1)), 1)
        XCTAssertNil(rendered.sourceMap.firstCharacterWithSourcePosition(in: NSRange(location: 1, length: 0)))
    }
}
