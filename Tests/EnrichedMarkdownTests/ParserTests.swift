import EnrichedMarkdown
import EnrichedMarkdownCppShim
import XCTest

final class ParserTests: XCTestCase {
    private let parser = Parser.shared

    func testBlankInputReturnsEmptyDocument() {
        let empty = parser.parseMarkdown("")
        XCTAssertEqual(empty.type, .document)
        XCTAssertTrue(empty.children.isEmpty)

        let whitespace = parser.parseMarkdown("   ")
        XCTAssertEqual(whitespace.type, .document)
        XCTAssertTrue(whitespace.children.isEmpty)
    }

    func testParsesPlainParagraph() {
        let ast = parser.parseMarkdown("Hello world")

        XCTAssertEqual(ast.type, .document)
        let paragraph = ast.child(ofType: .paragraph)
        XCTAssertNotNil(paragraph)
        let text = paragraph?.child(ofType: .text)
        XCTAssertEqual(text?.content, "Hello world")
    }

    func testParsesStrongAndEmphasis() {
        let ast = parser.parseMarkdown("**bold** and *italic*")

        let strong = ast.first(ofType: .strong)
        XCTAssertNotNil(strong)
        XCTAssertEqual(strong?.child(ofType: .text)?.content, "bold")

        let emphasis = ast.first(ofType: .emphasis)
        XCTAssertNotNil(emphasis)
        XCTAssertEqual(emphasis?.child(ofType: .text)?.content, "italic")
    }

    func testParsesBoldItalicNesting() {
        let ast = parser.parseMarkdown("***both***")

        let strong = ast.first(ofType: .strong)
        let emphasis = ast.first(ofType: .emphasis)
        XCTAssertNotNil(strong)
        XCTAssertNotNil(emphasis)

        if strong?.first(ofType: .emphasis) != nil {
            XCTFail("md4c nests as strong > emphasis")
        } else {
            XCTAssertNotNil(emphasis?.first(ofType: .strong), "expected emphasis > strong")
            XCTAssertEqual(emphasis?.child(ofType: .strong)?.child(ofType: .text)?.content, "both")
        }
    }

    func testParsesLinkWithHref() {
        let ast = parser.parseMarkdown("[React Native](https://reactnative.dev)")

        let link = ast.first(ofType: .link)
        XCTAssertNotNil(link)
        XCTAssertEqual(link?.child(ofType: .text)?.content, "React Native")
        XCTAssertEqual(link?.attribute("url"), "https://reactnative.dev")
    }

    func testParsesHeadingWithLevel() {
        let ast = parser.parseMarkdown("## Section")

        let heading = ast.first(ofType: .heading)
        XCTAssertNotNil(heading)
        XCTAssertEqual(heading?.attribute("level"), "2")
        XCTAssertEqual(heading?.child(ofType: .text)?.content, "Section")
    }

    func testParsesNestedList() {
        let markdown = """
        1. first
        2. second
        """

        let ast = parser.parseMarkdown(markdown)

        let orderedList = ast.first(ofType: .orderedList)
        XCTAssertNotNil(orderedList)

        let listItems = orderedList?.all(ofType: .listItem) ?? []
        XCTAssertEqual(listItems.count, 2)
        XCTAssertTrue(listItems[0].first(ofType: .text)?.content.contains("first") == true)
        XCTAssertTrue(listItems[1].first(ofType: .text)?.content.contains("second") == true)
    }

    func testParsesCodeBlock() {
        let ast = parser.parseMarkdown("```\nval x = 1\n```")

        let codeBlock = ast.first(ofType: .codeBlock)
        XCTAssertNotNil(codeBlock)

        let codeText = codeBlock?.first(ofType: .text)
        XCTAssertTrue(codeText?.content.contains("val x = 1") == true)
    }

    /// The fade of streamed text reads these spans. The parser core comes from upstream, so a sync
    /// that drops this fork's change to it fails here first.
    func testTextNodesRecordWhereTheParserCopiedThem() {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        let source = "- ```\n  one\n  two\n  ```\n\n![](a&b.png) ![][p]\n\né😀 x\n\n[p]: /pic.png"
        let ast = parser.parseMarkdown(source, options: options)

        let code = ast.first(ofType: .codeBlock)?.first(ofType: .text)
        XCTAssertEqual(code?.content, "one\ntwo\n")
        XCTAssertEqual(spans(code), [[0, 3, 8, 3], [4, 3, 14, 3]])
        XCTAssertEqual(ast.all(ofType: .image).map(spans), [[[0, 0, 25, 0]], [[0, 0, 38, 0]]])
        XCTAssertEqual(spans(ast.all(ofType: .text).last), [[0, 5, 46, 8]])
        XCTAssertEqual(spans(parser.parseMarkdown(source).first(ofType: .text)), [])
    }

    func testTextThatStartsWithAnEscapedCharacterRecordsItsBackslash() {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true

        XCTAssertEqual(spans(parser.parseMarkdown("> \\# x", options: options).first(ofType: .text)), [[0, 0, 2, 0], [0, 3, 3, 3]])
        XCTAssertEqual(spans(parser.parseMarkdown("\\\\# x", options: options).first(ofType: .text)), [[0, 0, 0, 0], [0, 4, 1, 4]])
        XCTAssertEqual(spans(parser.parseMarkdown("a \\# x", options: options).first(ofType: .text)), [[0, 2, 0, 2], [2, 3, 3, 3]])
    }

    private func spans(_ node: MarkdownASTNode?) -> [[Int]]? {
        node?.sourceSpans.map { [$0.contentStart, $0.contentLength, $0.sourceStart, $0.sourceLength] }
    }

    /// md4c reports where these open. A sync that drops this fork's change to md4c fails here.
    func testBlocksAndImagesRecordWhereTheParserFoundThem() {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        let parts = [
            "| |\n|-|\n| |",
            "| |\n|-|\n| |",
            "Title\r\n---",
            "***",
            "| a |\n|-|\n| a | ![x](y) |",
            "``` ![\n```",
            "> ![](z)"
        ]
        let offsets = parts.indices.map { index in parts[..<index].reduce(0) { $0 + $1.utf8.count + 2 } }
        let ast = parser.parseMarkdown(parts.joined(separator: "\n\n"), options: options)
        func openers(_ type: NodeType) -> [[Int]] {
            ast.all(ofType: type).map { $0.sourceSpans.map(\.sourceStart) }
        }

        XCTAssertEqual(openers(.table), [[offsets[0]], [offsets[1]], [offsets[4]]])
        XCTAssertEqual(openers(.thematicBreak), [[offsets[3]]])
        XCTAssertEqual(openers(.codeBlock), [[offsets[5]]])
        XCTAssertEqual(openers(.image), [[offsets[6] + 2]])
        XCTAssertEqual(parser.parseMarkdown(parts.joined(separator: "\n\n")).all(ofType: .table).map(\.sourceSpans), [[], [], []])
    }

    func testTheTenArgumentEntryPointStillParses() throws {
        let result = try XCTUnwrap(em_parse_markdown("![](a.png)", 0, 0, 0, 0, 0, 0, 0, 0, 1))
        defer { em_parse_result_release(result) }
        let root = try XCTUnwrap(em_ast_root(result))
        let paragraph = try XCTUnwrap(em_ast_node_child_at(root, 0))
        let image = try XCTUnwrap(em_ast_node_child_at(paragraph, 0))
        XCTAssertEqual(em_ast_node_type(image), Int32(NodeType.image.rawValue))
        XCTAssertEqual(em_ast_node_source_span_count(result, image), 0)
    }

    func testNodesWithTheSameContentAreEqualWhateverTheirSpans() {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        let text = parser.parseMarkdown("abc", options: options).first(ofType: .text)
        XCTAssertEqual(text, MarkdownASTNode(type: .text, content: "abc"))
    }

    func testParsesUnicodeContent() {
        let ast = parser.parseMarkdown("Cześć 🌍")

        let text = ast.first(ofType: .text)
        XCTAssertEqual(text?.content, "Cześć 🌍")
    }

    func testNodeTypeEnumCountMatches() {
        XCTAssertEqual(NodeType.allCases.count, 33)
    }

    func testParsesSoftBreak() {
        let ast = parser.parseMarkdown("line one\nline two")

        let paragraph = ast.child(ofType: .paragraph)
        XCTAssertNotNil(paragraph?.child(ofType: .softBreak))
        XCTAssertNil(paragraph?.child(ofType: .lineBreak))
    }

    func testParsesSoftBreakAsLineBreakWithHardSoftBreaksFlag() {
        let ast = parser.parseMarkdown(
            "line one\nline two",
            options: MarkdownParsingOptions(hardSoftBreaks: true)
        )

        let paragraph = ast.child(ofType: .paragraph)
        XCTAssertNotNil(paragraph?.child(ofType: .lineBreak))
        XCTAssertNil(paragraph?.child(ofType: .softBreak))
    }

    func testCollapsesBlankLinesByDefault() {
        let ast = parser.parseMarkdown("one\n\n\n\ntwo")
        XCTAssertNil(ast.child(ofType: .blankLine))
    }

    func testPreservesBlankLinesWithFlag() {
        let ast = parser.parseMarkdown(
            "one\n\n\n\ntwo",
            options: MarkdownParsingOptions(preserveBlankLines: true)
        )

        let blankLine = ast.child(ofType: .blankLine)
        XCTAssertNotNil(blankLine)
        // "one" + three blank lines + "two" -> a run of 3 blank lines.
        XCTAssertEqual(blankLine?.attribute("count"), "3")
    }

    func testParsesDeeplyNestedBlockquotes() {
        let depth = 500
        let markdown = String(repeating: "> ", count: depth) + "deep"

        let ast = parser.parseMarkdown(markdown)

        let text = ast.first(ofType: .text)
        XCTAssertEqual(text?.content, "deep")
        XCTAssertEqual(ast.all(ofType: .blockquote).count, depth)
    }

    func testParsesWideUnorderedList() {
        let itemCount = 600
        let markdown = (1...itemCount).map { "- item \($0)" }.joined(separator: "\n")

        let ast = parser.parseMarkdown(markdown)

        let list = ast.first(ofType: .unorderedList)
        XCTAssertNotNil(list)

        let listItems = list?.children.filter { $0.type == .listItem } ?? []
        XCTAssertEqual(listItems.count, itemCount)
        XCTAssertEqual(
            listItems.first?.first(ofType: .text)?.content.trimmingCharacters(in: .whitespacesAndNewlines),
            "item 1"
        )
        XCTAssertEqual(
            listItems.last?.first(ofType: .text)?.content.trimmingCharacters(in: .whitespacesAndNewlines),
            "item \(itemCount)"
        )
    }
}
