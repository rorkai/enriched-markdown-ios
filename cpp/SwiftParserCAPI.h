#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EMCParseResult EMCParseResult;

EMCParseResult *em_parse_markdown(const char *markdown, int underline, int latexMath, int superscript, int subscript,
                                  int highlight, int hardSoftBreaks, int permissiveAutolinks, int preserveBlankLines,
                                  int admonitions);

// Like em_parse_markdown. If sourceSpans is nonzero, the result also holds the spans that
// em_ast_node_source_span_count and em_ast_node_source_span_at return.
EMCParseResult *em_parse_markdown_with_source_spans(const char *markdown, int underline, int latexMath,
                                                    int superscript, int subscript, int highlight,
                                                    int hardSoftBreaks, int permissiveAutolinks,
                                                    int preserveBlankLines, int admonitions, int sourceSpans);

// The MD_FLAG_* mask that em_parse_markdown passes to md4c for these options.
unsigned em_md4c_flag_mask(int underline, int latexMath, int superscript, int subscript, int highlight,
                           int hardSoftBreaks, int permissiveAutolinks, int preserveBlankLines, int admonitions);

void em_parse_result_release(EMCParseResult *result);

const void *em_ast_root(const EMCParseResult *result);

int em_ast_node_type(const void *node);
const char *em_ast_node_content(const void *node);
size_t em_ast_node_child_count(const void *node);
const void *em_ast_node_child_at(const void *node, size_t index);

size_t em_ast_node_source_span_count(const EMCParseResult *result, const void *node);
void em_ast_node_source_span_at(const EMCParseResult *result, const void *node, size_t index,
                                size_t *contentStart, size_t *sourceStart, size_t *length);

typedef struct EMASTAttributeIterator EMASTAttributeIterator;

EMASTAttributeIterator *em_ast_node_attribute_iterator_create(const void *node);
int em_ast_node_attribute_iterator_next(EMASTAttributeIterator *iterator, const char **key, const char **value);
void em_ast_node_attribute_iterator_release(EMASTAttributeIterator *iterator);

// Caller releases with em_string_release.
char *em_code_block_language_display_name(const char *language);
void em_string_release(char *string);

#ifdef __cplusplus
}
#endif
