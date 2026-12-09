#pragma once

#include "MarkdownASTNode.hpp"
#include <cstdint>
#include <string>
#include <memory>
#include <unordered_map>
#include <vector>

namespace Markdown {

struct Md4cFlags {
    bool underline = false;
    bool latexMath = true;
    bool superscript = false;
    bool subscript = false;
    bool highlight = false;
    bool permissiveAutolinks = true;
    bool hardSoftBreaks = false;
    bool preserveBlankLines = false;
    bool admonitions = true;
    // Whether the parse records where text nodes come from in the input and where images, tables,
    // thematic breaks and code blocks open, for MD4CParser::takeSourceSpans.
    bool sourceSpans = false;
};

// Bytes of a node's content, starting at contentStart, that are a verbatim copy of the input
// starting at sourceStart. Text that md4c makes up, such as code indentation and line ends,
// has no span.
struct SourceSpan {
    uint32_t contentStart;
    uint32_t sourceStart;
    uint32_t length;
};

// Where each text node's content came from in the input, in content order. If a backslash escapes
// the first character of a text node, its spans start with a zero-length span at the backslash. An
// image, a table, a thematic break or a code block holds one zero-length span where md4c reports
// that it opens, so it keeps that position whatever text it gains.
using SourceSpans = std::unordered_map<const MarkdownASTNode *, std::vector<SourceSpan>>;

class MD4CParser {
public:
    MD4CParser();
    ~MD4CParser();

    // Parse markdown string and return AST root node
    std::shared_ptr<MarkdownASTNode> parse(
        const std::string& markdown,
        const Md4cFlags& flags = Md4cFlags{},
        bool isGFM = true);

    // The spans of the last parse, if its flags turned sourceSpans on. Nodes keep their layout,
    // so a parse without spans costs what it did before.
    SourceSpans takeSourceSpans();

    // The MD_FLAG_* mask that parse() passes to md4c for these flags.
    static unsigned md4cFlagMask(const Md4cFlags& flags, bool isGFM = true);

private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace Markdown
