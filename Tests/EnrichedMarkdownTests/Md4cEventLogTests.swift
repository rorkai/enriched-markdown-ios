@testable import EnrichedMarkdown
import Md4cEventLog
import XCTest

private struct Fixture: Decodable {
    let md4cRevision: String
    let flags: [UInt32]
    let cases: [NamedCase]
    let generated: [[String]]
    let widths: WidthCases
}

private struct NamedCase: Decodable {
    let name: String
    let markdown: String
    let logs: [String]
}

private struct WidthCases: Decodable {
    let lines: [String]
    let count: Int
    let hashes: [String]
}

/// Checks what md4c reports against the logs that `scripts/md4c-event-logs.mjs` recorded from the
/// md4c this package last synced, so the package's md4c patch cannot change md4c's output whether
/// a caller passes the opener callback or not.
final class Md4cEventLogTests: XCTestCase {
    private static let rendererFlags = MarkdownParserBridge.md4cFlagMask(for: .commonMark)
    private static let modes = [
        MD4C_EVENT_LOG_PARSE, MD4C_EVENT_LOG_NULL_OPENER, MD4C_EVENT_LOG_OPENERS, MD4C_EVENT_LOG_TABLE_OPENERS
    ]

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "md4c-event-logs", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    /// The log of `markdown`, without the `opener` lines that the modes with a callback add.
    private func log(_ markdown: String, flags: UInt32, mode: Md4cEventLogMode) -> String {
        let lines = rawLog(markdown, flags: flags, mode: mode).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.filter { !$0.hasPrefix("opener ") }.joined(separator: "\n")
    }

    private func rawLog(_ markdown: String, flags: UInt32, mode: Md4cEventLogMode) -> String {
        let text = markdown.utf8CString
        let log = text.withUnsafeBufferPointer { md4c_event_log($0.baseAddress, $0.count - 1, flags, mode) }
        defer { free(log) }
        return log.map { String(cString: $0) } ?? ""
    }

    private func hash(_ logs: [String]) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in logs.joined().utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3
        }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    private func widthDocument(_ line: String, width: Int) -> String {
        String(repeating: "z", count: width) + "\n\n" + line + "\n\n  next"
    }

    private func openers(in markdown: String, flags: UInt32 = rendererFlags) -> [Int] {
        rawLog(markdown, flags: flags, mode: MD4C_EVENT_LOG_OPENERS)
            .split(separator: "\n")
            .compactMap { $0.hasPrefix("opener ") ? Int($0.dropFirst("opener ".count)) : nil }
    }

    func testNamedDocumentsReportTheRecordedEvents() throws {
        let fixture = try fixture()
        for testCase in fixture.cases {
            for (flags, recorded) in zip(fixture.flags, testCase.logs) {
                for mode in Self.modes {
                    XCTAssertEqual(
                        log(testCase.markdown, flags: flags, mode: mode), recorded,
                        "\(testCase.name), flags \(flags), mode \(mode.rawValue)"
                    )
                }
            }
        }
    }

    func testGeneratedDocumentsReportTheRecordedEvents() throws {
        let fixture = try fixture()
        let widthDocuments = fixture.widths.lines.flatMap { line in
            (0..<fixture.widths.count).map { widthDocument(line, width: $0) }
        }
        XCTAssertEqual(fixture.widths.hashes.count, widthDocuments.count)
        let documents = fixture.generated.map { ($0[0], $0[1]) } + zip(widthDocuments, fixture.widths.hashes).map { $0 }
        var changed: [String] = []
        for (markdown, recorded) in documents {
            for mode in Self.modes where hash(fixture.flags.map { log(markdown, flags: $0, mode: mode) }) != recorded {
                changed.append("mode \(mode.rawValue): \(markdown.debugDescription)")
            }
        }
        XCTAssertEqual(changed, [], "\(changed.count) documents report other events than recorded")
    }

    func testTheFixtureNamesTheCommitTheGeneratorRecordsFrom() throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/md4c-event-logs.mjs")
        let source = try String(contentsOf: script, encoding: .utf8)
        let declaration = "export const md4cRevision = '"
        let line = try XCTUnwrap(source.split(separator: "\n").first { $0.hasPrefix(declaration) })
        let pin = line.dropFirst(declaration.count).prefix { $0 != "'" }
        XCTAssertEqual(try fixture().md4cRevision, String(pin))
    }

    func testTheFixtureRecordsTheFlagsTheRendererPassesByDefault() throws {
        let fixture = try fixture()
        let flagSet = try XCTUnwrap(fixture.flags.firstIndex(of: Self.rendererFlags), "\(Self.rendererFlags)")
        let autolink = try XCTUnwrap(fixture.cases.first { $0.markdown == "www.example.com" })
        XCTAssertNotNil(Parser.shared.parseMarkdown(autolink.markdown, options: MarkdownParsingOptions()).first(ofType: .link))
        XCTAssertTrue(autolink.logs[flagSet].contains("enter A "), autolink.logs[flagSet])
    }

    func testTheNamedDocumentsCoverEveryBlockSpanAndTextType() throws {
        let lines = try fixture().cases.flatMap { $0.logs.flatMap { $0.split(separator: "\n") } }
        let types = Set(lines.compactMap { line -> String? in
            let words = line.split(separator: " ")
            return words.count > 1 && ["enter", "text"].contains(words[0]) ? words[0 ... 1].joined(separator: " ") : nil
        })
        let blocks = [
            "DOC", "QUOTE", "UL", "OL", "LI", "HR", "H", "CODE", "HTML", "P", "TABLE", "THEAD", "TBODY", "TR", "TH",
            "TD", "FOOTNOTE_DEF_SECTION", "FOOTNOTE_DEF", "ADMONITION", "BLANK"
        ]
        let spans = [
            "EM", "STRONG", "A", "IMG", "CODE", "INS", "DEL", "LATEXMATH", "LATEXMATH_DISPLAY", "WIKILINK", "U",
            "SPOILER", "SUPERSCRIPT", "SUBSCRIPT", "FOOTNOTE_REF", "MARK"
        ]
        let texts = ["NORMAL", "NULLCHAR", "BR", "SOFTBR", "ENTITY", "CODE", "HTML", "LATEXMATH"]
        let expected = Set((blocks + spans).map { "enter \($0)" } + texts.map { "text \($0)" })
        XCTAssertEqual(expected.subtracting(types), [])
    }

    /// Every thematic break, code block, table and image gets an opener right before md4c enters
    /// it, at the byte where it opens, and nothing else gets one.
    func testOpenersComeRightBeforeEachRuleCodeBlockTableAndImage() throws {
        XCTAssertEqual(try openerFailures(mode: MD4C_EVENT_LOG_OPENERS), [])
    }

    /// With table openers, every table row also gets one at its first byte, and every cell that
    /// its row has text for gets one after the pipe before it, or at its row's first byte.
    func testTableOpenersComeRightBeforeEachRowAndEachCellWithText() throws {
        XCTAssertEqual(try openerFailures(mode: MD4C_EVENT_LOG_TABLE_OPENERS), [])
    }

    func testACellThatMd4cAddsToAShortRowGetsNoOpener() {
        let lines = rawLog("| a | b |\n|-|-|\n| x |", flags: Self.rendererFlags, mode: MD4C_EVENT_LOG_TABLE_OPENERS)
            .split(separator: "\n")
            .filter { $0.hasPrefix("opener ") || $0 == "enter TR" || $0.hasPrefix("enter TH ") || $0.hasPrefix("enter TD ") }
        XCTAssertEqual(lines, [
            "opener 0", "opener 0", "enter TR", "opener 1", "enter TH align=0", "opener 5", "enter TH align=0",
            "opener 16", "enter TR", "opener 17", "enter TD align=0", "enter TD align=0"
        ])
    }

    private func openerFailures(mode: Md4cEventLogMode) throws -> [String] {
        let fixture = try fixture()
        let documents = fixture.cases.map(\.markdown) + fixture.generated.map { $0[0] }
            + fixture.widths.lines.flatMap { line in (0..<fixture.widths.count).map { widthDocument(line, width: $0) } }
        let reportsTables = mode == MD4C_EVENT_LOG_TABLE_OPENERS
        var failures: [String] = []
        for markdown in documents {
            let bytes = Array(markdown.utf8)
            for flags in fixture.flags {
                let lines = rawLog(markdown, flags: flags, mode: mode).split(separator: "\n")
                var rowStart = -1
                for (index, line) in lines.enumerated() {
                    let opens = line.hasPrefix("enter HR") || line.hasPrefix("enter CODE fence=")
                        || line.hasPrefix("enter TABLE ") || line.hasPrefix("enter IMG ")
                        || (reportsTables && line == "enter TR")
                    let previous = index > 0 ? lines[index - 1] : ""
                    if line == "enter TR" {
                        rowStart = previous.hasPrefix("opener ") ? Int(previous.dropFirst("opener ".count)) ?? -1 : -1
                    }
                    if line.hasPrefix("opener ") {
                        let next = index + 1 < lines.count ? String(lines[index + 1]) : ""
                        let offset = Int(line.dropFirst("opener ".count)) ?? -1
                        let cellStart = reportsTables ? rowStart : nil
                        if !isOpener(offset, of: next, rowStart: cellStart, in: bytes) {
                            failures.append("\(markdown.debugDescription), flags \(flags): \(line) before \(next)")
                        }
                    } else if opens, !previous.hasPrefix("opener ") {
                        failures.append("\(markdown.debugDescription), flags \(flags): no opener before \(line)")
                    }
                }
            }
        }
        return failures
    }

    /// Whether `offset` is where the block or image that `line` enters opens. A table row or cell
    /// opens there only with table openers, which `rowStart` gives as the current row's first byte.
    private func isOpener(_ offset: Int, of line: String, rowStart: Int?, in bytes: [UInt8]) -> Bool {
        guard offset >= 0, offset < bytes.count else { return false }
        let byte = bytes[offset]
        let isBlank = [0x20, 0x09, 0x0A, 0x0D].contains(byte)
        if let rowStart {
            if line == "enter TR" {
                return byte != 0x20 && byte != 0x09
            }
            if line.hasPrefix("enter TH ") || line.hasPrefix("enter TD ") {
                return (offset > 0 && bytes[offset - 1] == UInt8(ascii: "|")) || offset == rowStart
            }
        }
        if line.hasPrefix("enter IMG ") {
            return byte == UInt8(ascii: "!")
        }
        if line.hasPrefix("enter HR") {
            return [UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "_")].contains(byte)
        }
        if line.hasPrefix("enter CODE fence=0 ") {
            return !isBlank
        }
        if line.hasPrefix("enter CODE fence=") {
            return line.hasPrefix("enter CODE fence=\(byte) ")
        }
        return line.hasPrefix("enter TABLE ") && !isBlank
    }

    func testATableOpensAtItsHeaderRowAfterRemovedReferenceDefinitions() {
        XCTAssertEqual(openers(in: "intro\n\n[r]: /url\n---\n|---|"), [17])
    }

    func testATableOpensAfterATaskCheckbox() {
        XCTAssertEqual(openers(in: "intro\n\n- [x] | new |\n  |---|"), [13])
    }

    func testATableWhoseHeaderRowATaskCheckboxLeftEmptyOpensAtItsDelimiterRow() {
        XCTAssertEqual(openers(in: "intro\n\n- [x]\n  |---|"), [15])
        XCTAssertEqual(openers(in: "intro\n\n- [x] \n  |---|"), [16])
    }

    func testAdjacentFencedCodeBlocksOpenAtTheirOwnFences() {
        XCTAssertEqual(openers(in: "~~~\nA\n~~~\n~~~\nB\n~~~"), [0, 10])
    }

    func testARuleBetweenLoneCarriageReturnsOpensAtItsFirstMark() {
        XCTAssertEqual(openers(in: "intro\r\r***\r\r[r]: /example"), [7])
    }

    func testIndentedCodeOpensAtItsFirstCharacterOfCode() {
        XCTAssertEqual(openers(in: "para\n\n      code"), [12])
    }

    func testAnImageInATableCellOpensAtItsExclamationMark() {
        XCTAssertEqual(openers(in: "| a |\n|-|\n| [![](x)](/url) |"), [0, 13])
    }

    func testListItemsQuotesHeadingsParagraphsAndHTMLGetNoOpener() {
        XCTAssertEqual(openers(in: "- a\n- b\n\n> q\n\n# h\n\npara\n\n<div>\nx\n</div>", flags: 0xFFFF0E), [])
    }
}
