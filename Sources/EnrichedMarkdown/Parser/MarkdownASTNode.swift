public enum NodeType: Int, CaseIterable, Sendable {
    case document
    case paragraph
    case text
    case link
    case heading
    case lineBreak
    case strong
    case emphasis
    case strikethrough
    case underline
    case code
    case image
    case blockquote
    case unorderedList
    case orderedList
    case listItem
    case codeBlock
    case thematicBreak
    case table
    case tableHead
    case tableBody
    case tableRow
    case tableHeaderCell
    case tableCell
    case latexMathInline
    case latexMathDisplay
    case spoiler
    case superscript
    case `subscript`
    case highlight
    case softBreak
    case blankLine
    case admonition
}

/// A part of a text node's content that is a verbatim copy of the markdown source.
package struct MarkdownSourceSpan: Sendable, Equatable {
    /// The UTF-16 offset in the node's content where the copy starts.
    package let contentStart: Int
    package let contentLength: Int
    /// The UTF-8 offset in the markdown where the copied bytes start.
    package let sourceStart: Int
    package let sourceLength: Int
}

public struct MarkdownASTNode: Sendable, Equatable {
    public let type: NodeType
    public let content: String
    public let attributes: [String: String]
    public let children: [MarkdownASTNode]
    /// Where the parser copied a text node's content from, in content order, if the parse options
    /// ask for it. Text the parser makes up, such as code indentation and line ends, has no span.
    /// If a backslash escapes the first character of a text node, its spans start with an empty
    /// span at the backslash. An image, a table, a thematic break or a code block holds one empty
    /// span where it opens.
    /// Equality ignores the spans.
    package var sourceSpans: [MarkdownSourceSpan] = []

    public init(
        type: NodeType,
        content: String = "",
        attributes: [String: String] = [:],
        children: [MarkdownASTNode] = []
    ) {
        self.type = type
        self.content = content
        self.attributes = attributes
        self.children = children
    }

    public func attribute(_ key: String) -> String? {
        attributes[key]
    }

    public static func == (lhs: MarkdownASTNode, rhs: MarkdownASTNode) -> Bool {
        lhs.type == rhs.type && lhs.content == rhs.content && lhs.attributes == rhs.attributes
            && lhs.children == rhs.children
    }
}
