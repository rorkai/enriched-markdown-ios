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
        var parts: [String] = []
        rendered.sourceMap.enumerateRuns(of: rendered.text, in: NSRange(location: 0, length: rendered.text.length)) { _, part, _ in
            parts.append((rendered.text.string as NSString).substring(with: part))
        }

        XCTAssertEqual(parts, ["A", "B"])
    }
}
