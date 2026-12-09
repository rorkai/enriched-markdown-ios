import EnrichedMarkdownCppShim
import Foundation

enum MarkdownParserBridge {
    static func parse(_ markdown: String, options: MarkdownParsingOptions) -> MarkdownASTNode {
        if isBlank(markdown) {
            return MarkdownASTNode(type: .document)
        }

        return markdown.withCString { cString in
            guard let result = em_parse_markdown_with_source_spans(
                cString,
                options.underline ? 1 : 0,
                options.latexMathEnabled ? 1 : 0,
                options.superscript ? 1 : 0,
                options.subscript ? 1 : 0,
                options.highlight ? 1 : 0,
                options.hardSoftBreaks ? 1 : 0,
                options.permissiveAutolinks ? 1 : 0,
                options.preserveBlankLines ? 1 : 0,
                options.admonitions ? 1 : 0,
                options.sourceSpans ? 1 : 0
            ) else {
                return MarkdownASTNode(type: .document)
            }
            defer { em_parse_result_release(result) }

            guard let root = em_ast_root(result) else {
                return MarkdownASTNode(type: .document)
            }

            return convertNode(root, spansIn: options.sourceSpans ? result : nil)
        }
    }

    /// The md4c flags that a parse with `options` passes to md4c.
    static func md4cFlagMask(for options: MarkdownParsingOptions) -> UInt32 {
        em_md4c_flag_mask(
            options.underline ? 1 : 0,
            options.latexMathEnabled ? 1 : 0,
            options.superscript ? 1 : 0,
            options.subscript ? 1 : 0,
            options.highlight ? 1 : 0,
            options.hardSoftBreaks ? 1 : 0,
            options.permissiveAutolinks ? 1 : 0,
            options.preserveBlankLines ? 1 : 0,
            options.admonitions ? 1 : 0
        )
    }

    private static func isBlank(_ markdown: String) -> Bool {
        markdown.isEmpty || markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The node at `nodePointer` as a Swift value, with the spans that `result` holds for it.
    private static func convertNode(
        _ nodePointer: UnsafeRawPointer,
        spansIn result: OpaquePointer?
    ) -> MarkdownASTNode {
        var attributes: [String: String] = [:]
        if let attributeIterator = em_ast_node_attribute_iterator_create(nodePointer) {
            defer { em_ast_node_attribute_iterator_release(attributeIterator) }

            var keyPointer: UnsafePointer<CChar>?
            var valuePointer: UnsafePointer<CChar>?
            while em_ast_node_attribute_iterator_next(attributeIterator, &keyPointer, &valuePointer) != 0 {
                guard let keyPointer, let valuePointer else { continue }
                attributes[String(cString: keyPointer)] = String(cString: valuePointer)
            }
        }

        var children: [MarkdownASTNode] = []
        let childCount = em_ast_node_child_count(nodePointer)
        if childCount > 0 {
            children.reserveCapacity(Int(childCount))
            for index in 0..<childCount {
                if let child = em_ast_node_child_at(nodePointer, index) {
                    children.append(convertNode(child, spansIn: result))
                }
            }
        }

        let rawType = em_ast_node_type(nodePointer)
        let content = String(cString: em_ast_node_content(nodePointer))
        var node = MarkdownASTNode(
            type: NodeType(rawValue: Int(rawType)) ?? .document,
            content: content,
            attributes: attributes,
            children: children
        )
        if let result {
            node.sourceSpans = sourceSpans(of: nodePointer, in: result, content: content)
        }
        return node
    }

    /// The longest run of UTF-8 bytes in a span with non-ASCII text, not counting the rest of its
    /// last character, so that finding the character a byte produced walks a bounded number of
    /// bytes.
    static let longestUnicodeSpan = 1_024

    /// The parser's spans with their content offsets moved from UTF-8 to UTF-16, in one pass over
    /// the content. A span with non-ASCII text is cut into spans of at most
    /// ``longestUnicodeSpan`` bytes, plus the rest of a character.
    private static func sourceSpans(
        of nodePointer: UnsafeRawPointer,
        in result: OpaquePointer,
        content: String
    ) -> [MarkdownSourceSpan] {
        let count = em_ast_node_source_span_count(result, nodePointer)
        guard count > 0 else { return [] }
        var content = content
        return content.withUTF8 { bytes in
            var spans: [MarkdownSourceSpan] = []
            spans.reserveCapacity(count)
            var byte = 0
            var utf16 = 0
            func advance(to target: Int) {
                while byte < min(target, bytes.count) {
                    let unit = bytes[byte]
                    if unit & 0xC0 != 0x80 {
                        utf16 += unit >= 0xF0 ? 2 : 1
                    }
                    byte += 1
                }
            }
            func append(_ span: MarkdownSourceSpan) {
                guard let last = spans.last, span.contentLength == span.sourceLength,
                      last.contentLength == last.sourceLength,
                      last.contentStart + last.contentLength == span.contentStart,
                      last.sourceStart + last.sourceLength == span.sourceStart
                else {
                    spans.append(span)
                    return
                }
                spans[spans.count - 1] = MarkdownSourceSpan(
                    contentStart: last.contentStart,
                    contentLength: last.contentLength + span.contentLength,
                    sourceStart: last.sourceStart,
                    sourceLength: last.sourceLength + span.sourceLength
                )
            }
            for index in 0..<count {
                var contentStart = 0
                var sourceStart = 0
                var length = 0
                em_ast_node_source_span_at(result, nodePointer, index, &contentStart, &sourceStart, &length)
                advance(to: contentStart)
                if length == 0 {
                    spans.append(MarkdownSourceSpan(
                        contentStart: utf16,
                        contentLength: 0,
                        sourceStart: sourceStart,
                        sourceLength: 0
                    ))
                    continue
                }
                let end = min(contentStart + length, bytes.count)
                while byte < end {
                    let partByte = byte
                    let partUTF16 = utf16
                    var partEnd = min(byte + longestUnicodeSpan, end)
                    while partEnd < end, bytes[partEnd] & 0xC0 == 0x80 {
                        partEnd += 1
                    }
                    advance(to: partEnd)
                    append(MarkdownSourceSpan(
                        contentStart: partUTF16,
                        contentLength: utf16 - partUTF16,
                        sourceStart: sourceStart + partByte - contentStart,
                        sourceLength: byte - partByte
                    ))
                }
            }
            return spans
        }
    }
}
