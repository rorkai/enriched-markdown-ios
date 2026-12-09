#include "SwiftParserCAPI.h"

#include "CodeBlockLanguages.hpp"
#include "MD4CParser.hpp"

#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string>

static_assert(static_cast<int>(Markdown::NodeType::SoftBreak) == 30,
              "NodeType enum must stay in sync with Swift NodeType");
static_assert(static_cast<int>(Markdown::NodeType::BlankLine) == 31,
              "NodeType enum must stay in sync with Swift NodeType");
static_assert(static_cast<int>(Markdown::NodeType::Admonition) == 32,
              "NodeType enum must stay in sync with Swift NodeType");

struct EMCParseResult {
  std::shared_ptr<Markdown::MarkdownASTNode> root;
  Markdown::SourceSpans sourceSpans;
};

struct EMASTAttributeIterator {
  std::unordered_map<std::string, std::string>::const_iterator current;
  std::unordered_map<std::string, std::string>::const_iterator end;
};

namespace {

const Markdown::MarkdownASTNode *asNode(const void *node) {
  return static_cast<const Markdown::MarkdownASTNode *>(node);
}

Markdown::Md4cFlags md4cFlags(int underline, int latexMath, int superscript, int subscript, int highlight,
                              int hardSoftBreaks, int permissiveAutolinks, int preserveBlankLines, int admonitions) {
  Markdown::Md4cFlags flags;
  flags.underline = underline != 0;
  flags.latexMath = latexMath != 0;
  flags.superscript = superscript != 0;
  flags.subscript = subscript != 0;
  flags.highlight = highlight != 0;
  flags.hardSoftBreaks = hardSoftBreaks != 0;
  flags.permissiveAutolinks = permissiveAutolinks != 0;
  flags.preserveBlankLines = preserveBlankLines != 0;
  flags.admonitions = admonitions != 0;
  return flags;
}

} // namespace

extern "C" {

EMCParseResult *em_parse_markdown(const char *markdown, int underline, int latexMath, int superscript, int subscript,
                                  int highlight, int hardSoftBreaks, int permissiveAutolinks, int preserveBlankLines,
                                  int admonitions) {
  return em_parse_markdown_with_source_spans(markdown, underline, latexMath, superscript, subscript, highlight,
                                             hardSoftBreaks, permissiveAutolinks, preserveBlankLines, admonitions, 0);
}

EMCParseResult *em_parse_markdown_with_source_spans(const char *markdown, int underline, int latexMath,
                                                    int superscript, int subscript, int highlight,
                                                    int hardSoftBreaks, int permissiveAutolinks,
                                                    int preserveBlankLines, int admonitions, int sourceSpans) {
  auto *result = new (std::nothrow) EMCParseResult();
  if (!result) {
    return nullptr;
  }

  auto flags = md4cFlags(underline, latexMath, superscript, subscript, highlight, hardSoftBreaks, permissiveAutolinks,
                         preserveBlankLines, admonitions);
  flags.sourceSpans = sourceSpans != 0;

  Markdown::MD4CParser parser;
  // TODO: when implementing flavor support, pass isGFM based on the flavor instead of the default.
  result->root = parser.parse(markdown ? std::string(markdown) : "", flags);
  result->sourceSpans = parser.takeSourceSpans();
  return result;
}

unsigned em_md4c_flag_mask(int underline, int latexMath, int superscript, int subscript, int highlight,
                           int hardSoftBreaks, int permissiveAutolinks, int preserveBlankLines, int admonitions) {
  return Markdown::MD4CParser::md4cFlagMask(md4cFlags(underline, latexMath, superscript, subscript, highlight,
                                                      hardSoftBreaks, permissiveAutolinks, preserveBlankLines,
                                                      admonitions));
}

void em_parse_result_release(EMCParseResult *result) {
  delete result;
}

const void *em_ast_root(const EMCParseResult *result) {
  if (!result || !result->root) {
    return nullptr;
  }
  return result->root.get();
}

int em_ast_node_type(const void *node) {
  if (!node) {
    return 0;
  }
  return static_cast<int>(asNode(node)->type);
}

const char *em_ast_node_content(const void *node) {
  if (!node) {
    return "";
  }
  return asNode(node)->content.c_str();
}

size_t em_ast_node_source_span_count(const EMCParseResult *result, const void *node) {
  if (!result || !node) {
    return 0;
  }
  auto spans = result->sourceSpans.find(asNode(node));
  return spans == result->sourceSpans.end() ? 0 : spans->second.size();
}

void em_ast_node_source_span_at(const EMCParseResult *result, const void *node, size_t index,
                                size_t *contentStart, size_t *sourceStart, size_t *length) {
  if (!result || !node) {
    return;
  }
  auto spans = result->sourceSpans.find(asNode(node));
  if (spans == result->sourceSpans.end() || index >= spans->second.size()) {
    return;
  }
  const auto &span = spans->second[index];
  *contentStart = span.contentStart;
  *sourceStart = span.sourceStart;
  *length = span.length;
}

size_t em_ast_node_child_count(const void *node) {
  if (!node) {
    return 0;
  }
  return asNode(node)->children.size();
}

const void *em_ast_node_child_at(const void *node, size_t index) {
  if (!node) {
    return nullptr;
  }

  const auto &children = asNode(node)->children;
  if (index >= children.size() || !children[index]) {
    return nullptr;
  }
  return children[index].get();
}

EMASTAttributeIterator *em_ast_node_attribute_iterator_create(const void *node) {
  if (!node) {
    return nullptr;
  }

  const auto &attributes = asNode(node)->attributes;
  if (attributes.empty()) {
    return nullptr;
  }

  auto *iterator = new (std::nothrow) EMASTAttributeIterator{attributes.cbegin(), attributes.cend()};
  return iterator;
}

int em_ast_node_attribute_iterator_next(EMASTAttributeIterator *iterator, const char **key, const char **value) {
  if (!iterator || iterator->current == iterator->end) {
    return 0;
  }

  if (key) {
    *key = iterator->current->first.c_str();
  }
  if (value) {
    *value = iterator->current->second.c_str();
  }
  ++iterator->current;
  return 1;
}

void em_ast_node_attribute_iterator_release(EMASTAttributeIterator *iterator) {
  delete iterator;
}

char *em_code_block_language_display_name(const char *language) {
  if (!language) {
    return nullptr;
  }
  return strdup(Markdown::displayNameForLanguage(language).c_str());
}

void em_string_release(char *string) {
  std::free(string);
}

} // extern "C"
