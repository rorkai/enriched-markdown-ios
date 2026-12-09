import XCTest
@testable import EnrichedMarkdown

final class SourceOffsetAnnotatorTests: XCTestCase {
    private func annotate(_ source: String) -> MarkdownASTNode {
        SourceOffsetAnnotator.annotate(Parser.shared.parseMarkdown(source), source: source)
    }

    private func range(of node: MarkdownASTNode?) -> (start: Int, end: Int)? {
        node.flatMap(SourceOffsetAnnotator.sourceRange(of:))
    }

    func testTextNodesCarrySourceOffsets() {
        let ast = annotate("hello **bold** world")
        let texts = ast.all(ofType: .text)

        let hello = texts.first { $0.content == "hello " }
        let bold = texts.first { $0.content == "bold" }
        XCTAssertEqual(range(of: hello)?.start, 0)
        XCTAssertEqual(range(of: hello)?.end, 6)
        XCTAssertEqual(range(of: bold)?.start, 8)
        XCTAssertEqual(range(of: bold)?.end, 12)
    }

    func testContainerNodesAggregateChildOffsets() {
        let source = "hello **bold** world"
        let ast = annotate(source)

        // The strong span covers its text (not the ** markers); the
        // paragraph covers all of its literal text.
        let strong = range(of: ast.first(ofType: .strong))
        XCTAssertEqual(strong?.start, 8)
        XCTAssertEqual(strong?.end, 12)
        let paragraph = range(of: ast.first(ofType: .paragraph))
        XCTAssertEqual(paragraph?.start, 0)
        XCTAssertEqual(paragraph?.end, source.utf8.count)
    }

    func testTableNodesAggregateCellOffsets() {
        let ast = annotate("| A |\n|---|\n| xyz |")

        let table = range(of: ast.first(ofType: .table))
        XCTAssertEqual(table?.start, 2)
        XCTAssertEqual(table?.end, 17)
        let cell = range(of: ast.first(ofType: .tableCell))
        XCTAssertEqual(cell?.start, 14)
        XCTAssertEqual(cell?.end, 17)
    }

    /// Break characters have no text node of their own; the paragraph's
    /// aggregated range spans across them.
    func testParagraphAggregatesAcrossSoftBreak() {
        let ast = annotate("first\nsecond")

        let paragraph = range(of: ast.first(ofType: .paragraph))
        XCTAssertEqual(paragraph?.start, 0)
        XCTAssertEqual(paragraph?.end, 12)
    }

    func testMultilineDocumentOffsetsPointIntoSource() {
        let source = "# Title\n\nbody text\n\n- item one"
        let ast = annotate(source)
        let nsSource = source as NSString

        let heading = ast.first(ofType: .heading)?.first(ofType: .text)
        let body = ast.all(ofType: .text).first { $0.content == "body text" }
        guard let headingRange = range(of: heading), let bodyRange = range(of: body) else {
            return XCTFail("expected source ranges")
        }
        XCTAssertEqual(
            nsSource.substring(with: NSRange(location: headingRange.start, length: headingRange.end - headingRange.start)),
            "Title"
        )
        XCTAssertEqual(
            nsSource.substring(with: NSRange(location: bodyRange.start, length: bodyRange.end - bodyRange.start)),
            "body text"
        )
    }

    func testCodeBlockContentMatchesContiguously() {
        let source = "```\nlet a = 1\nlet b = 2\n```"
        let ast = annotate(source)

        guard let code = ast.first(ofType: .codeBlock)?.first(ofType: .text),
              let codeRange = range(of: code) else {
            return XCTFail("expected code text with a range")
        }
        let nsSource = source as NSString
        XCTAssertEqual(
            nsSource.substring(with: NSRange(location: codeRange.start, length: codeRange.end - codeRange.start)),
            "let a = 1\nlet b = 2\n"
        )
    }

    /// A mid-run escape is included in the range: the bytes that produce
    /// "a*b" are the escaped form.
    func testEscapedRunRangeIncludesBackslash() {
        let ast = annotate("a\\*b")

        let text = ast.all(ofType: .text).first { $0.content == "a*b" }
        XCTAssertEqual(range(of: text)?.start, 0)
        XCTAssertEqual(range(of: text)?.end, 4)
    }

    /// Recognized entities never reach the AST (the shared core drops
    /// MD_TEXT_ENTITY), so the text after one must still anchor past the
    /// reference instead of derailing.
    func testDroppedEntityDoesNotDerailFollowingText() {
        let ast = annotate("&copy; 2026")

        let text = ast.all(ofType: .text).first { $0.content == " 2026" }
        XCTAssertEqual(range(of: text)?.start, 6)
        XCTAssertEqual(range(of: text)?.end, 11)
    }

    /// The core keeps the text around a dropped entity in one node, so the
    /// node's range must span the reference it no longer contains.
    func testDroppedEntityInsideTextNodeStillAnnotates() {
        let ast = annotate("an entity &copy; 2026.")

        let text = ast.all(ofType: .text).first { $0.content == "an entity  2026." }
        XCTAssertNotNil(text)
        XCTAssertEqual(range(of: text)?.start, 0)
        XCTAssertEqual(range(of: text)?.end, 22)
    }

    func testThematicBreakIsAnnotatedStructurally() {
        let ast = annotate("a\n\n---\n\nb")

        let thematicBreak = range(of: ast.first(ofType: .thematicBreak))
        XCTAssertEqual(thematicBreak?.start, 3)
        XCTAssertEqual(thematicBreak?.end, 6)
        let tail = ast.all(ofType: .text).first { $0.content == "b" }
        XCTAssertEqual(range(of: tail)?.start, 8)
    }

    func testWithoutSpansAnEmptyTableHasNoRange() {
        XCTAssertNil(range(of: annotate("| |\n|-|\n| |").first(ofType: .table)))
    }

    func testWithoutSpansASetextUnderlineIsNotTakenForALaterRule() {
        let thematicBreak = range(of: annotate("Title\r\n---\r\n\r\n***").first(ofType: .thematicBreak))
        XCTAssertNotEqual(thematicBreak?.start, 7)
    }

    func testRulesAfterALongRemovedReferenceDefinitionAreQuickToAnnotate() {
        let source = "[r]: /" + String(repeating: "a", count: 131_072) + "\n" + String(repeating: "***\n", count: 2_048)
        let ast = Parser.shared.parseMarkdown(source)

        let started = threadTime()
        let rules = SourceOffsetAnnotator.annotate(ast, source: source).all(ofType: .thematicBreak)
        let elapsed = threadTime() - started

        XCTAssertEqual(rules.count, 2_048)
        XCTAssertNil(range(of: rules.first))
        XCTAssertLessThan(elapsed, 0.05, "annotating 2,048 rules after a 128 KiB line took \(elapsed) s")
    }

    func testARenderWithoutTheFadeCreatesNoSourcePositions() {
        let markdown = "# Title\n\nSome *styled* text and a [link](https://example.com).\n\n---\n\n![image](a.png)"
        let config = MarkdownStyleConfiguration.baseline()
        var options = MarkdownParsingOptions.commonMark
        let withoutFade = SourcePositionAllocations.count {
            _ = MarkdownRenderer.render(markdown, config: config, options: options)
        }
        options.sourceSpans = true
        let withFade = SourcePositionAllocations.count {
            _ = MarkdownRenderer.render(markdown, config: config, options: options)
        }

        XCTAssertEqual(withoutFade, 0)
        XCTAssertGreaterThan(withFade, 0)
    }

    private func threadTime() -> TimeInterval {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000
    }

    func testNonAsciiOffsetsAreUTF8Bytes() {
        let source = "ż **ó** ł"
        let ast = annotate(source)

        // "ż" is two UTF-8 bytes, so "ó" starts at byte 5 after "ż **".
        let bold = ast.all(ofType: .text).first { $0.content == "ó" }
        XCTAssertEqual(range(of: bold)?.start, 5)
        XCTAssertEqual(range(of: bold)?.end, 7)
    }

    func testEscapedRunKeepsLaterMatchesAnchored() {
        let source = "a\\*b\n\nplain tail"
        let ast = annotate(source)

        let tail = ast.all(ofType: .text).first { $0.content == "plain tail" }
        let tailRange = range(of: tail)
        XCTAssertEqual(tailRange?.start, 6)
        XCTAssertEqual(tailRange?.end, 16)
    }
}

/// Counts the `MarkdownSourcePosition` objects that a closure creates. The class gets an
/// `allocWithZone:` that counts each call before it creates the instance as the runtime would.
private enum SourcePositionAllocations {
    private static var total = 0
    private static let counting: Void = {
        let allocate: @convention(block) (AnyClass, OpaquePointer?) -> UnsafeMutableRawPointer? = { type, _ in
            total += 1
            return class_createInstance(type, 0).map { Unmanaged.passRetained($0 as AnyObject).toOpaque() }
        }
        let added = class_addMethod(
            object_getClass(MarkdownSourcePosition.self),
            NSSelectorFromString("allocWithZone:"),
            imp_implementationWithBlock(allocate),
            "@@:^v"
        )
        precondition(added)
    }()

    static func count(during body: () -> Void) -> Int {
        counting
        let before = total
        body()
        return total - before
    }
}
