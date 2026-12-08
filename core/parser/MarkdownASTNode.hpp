#pragma once

#include <cstdint>
#include <string>
#include <memory>
#include <vector>
#include <unordered_map>

namespace Markdown {

// Bytes of a node's content, starting at contentStart, that are a verbatim copy of the input
// starting at sourceStart. Text that md4c makes up, such as code indentation and line ends,
// has no span.
struct SourceSpan {
    uint32_t contentStart;
    uint32_t sourceStart;
    uint32_t length;
};

enum class NodeType {
    Document,
    Paragraph,
    Text,
    Link,
    Heading,
    LineBreak,
    Strong,
    Emphasis,
    Strikethrough,
    Underline,
    Code,
    Image,
    Blockquote,
    UnorderedList,
    OrderedList,
    ListItem,
    CodeBlock,
    ThematicBreak,
    Table,
    TableHead,
    TableBody,
    TableRow,
    TableHeaderCell,
    TableCell,
    LatexMathInline,
    LatexMathDisplay,
    Spoiler,
    Superscript,
    Subscript,
    Highlight,
    SoftBreak,
    BlankLine,
    Admonition,
    Video
};

struct MarkdownASTNode {
    NodeType type;
    std::string content;
    std::unordered_map<std::string, std::string> attributes;
    std::vector<std::shared_ptr<MarkdownASTNode>> children;
    // Where a text node's content came from in the input, in content order. An image holds one
    // zero-length span at its destination, so an image without alt text still has a position.
    std::vector<SourceSpan> sourceSpans;

    explicit MarkdownASTNode(NodeType t) : type(t) {}

    void addChild(std::shared_ptr<MarkdownASTNode> child) {
        if (child) {
            children.push_back(std::move(child));
        }
    }

    void setAttribute(const std::string& key, const std::string& value) {
        attributes[key] = value;
    }
};

} // namespace Markdown

