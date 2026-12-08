import EnrichedMarkdownCppShim
import Foundation

enum MarkdownParserBridge {
    static func parse(_ markdown: String, options: MarkdownParsingOptions) -> MarkdownASTNode {
        if isBlank(markdown) {
            return MarkdownASTNode(type: .document)
        }

        return markdown.withCString { cString in
            guard let result = em_parse_markdown(
                cString,
                options.underline ? 1 : 0,
                options.latexMathEnabled ? 1 : 0,
                options.superscript ? 1 : 0,
                options.subscript ? 1 : 0,
                options.highlight ? 1 : 0,
                options.hardSoftBreaks ? 1 : 0,
                options.permissiveAutolinks ? 1 : 0,
                options.preserveBlankLines ? 1 : 0,
                options.admonitions ? 1 : 0
            ) else {
                return MarkdownASTNode(type: .document)
            }
            defer { em_parse_result_release(result) }

            guard let root = em_ast_root(result) else {
                return MarkdownASTNode(type: .document)
            }

            return convertNode(root)
        }
    }

    private static func isBlank(_ markdown: String) -> Bool {
        markdown.isEmpty || markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func convertNode(_ nodePointer: UnsafeRawPointer) -> MarkdownASTNode {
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
                    children.append(convertNode(child))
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
        node.sourceSpans = sourceSpans(of: nodePointer, content: content)
        return node
    }

    /// The parser's spans with their content offsets moved from UTF-8 to UTF-16, in one pass over
    /// the content.
    private static func sourceSpans(of nodePointer: UnsafeRawPointer, content: String) -> [MarkdownSourceSpan] {
        let count = em_ast_node_source_span_count(nodePointer)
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
            for index in 0..<count {
                var contentStart = 0
                var sourceStart = 0
                var length = 0
                em_ast_node_source_span_at(nodePointer, index, &contentStart, &sourceStart, &length)
                advance(to: contentStart)
                let start = utf16
                advance(to: contentStart + length)
                spans.append(MarkdownSourceSpan(
                    contentStart: start,
                    contentLength: utf16 - start,
                    sourceStart: sourceStart,
                    sourceLength: length
                ))
            }
            return spans
        }
    }
}
