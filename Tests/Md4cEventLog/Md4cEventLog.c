#include "Md4cEventLog.h"
#include "md4c.h"

#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Callers built against upstream md4c pass an MD_PARSER with this layout, version 0 of its ABI.
typedef struct {
    unsigned abi_version;
    unsigned flags;
    int (*enter_block)(MD_BLOCKTYPE, void *, void *);
    int (*leave_block)(MD_BLOCKTYPE, void *, void *);
    int (*enter_span)(MD_SPANTYPE, void *, void *);
    int (*leave_span)(MD_SPANTYPE, void *, void *);
    int (*text)(MD_TEXTTYPE, const MD_CHAR *, MD_SIZE, void *);
    void (*debug_log)(const char *, void *);
    void (*syntax)(void);
} UpstreamParser;

#define SAME_LAYOUT(field)                                                                         \
    _Static_assert(offsetof(MD_PARSER, field) == offsetof(UpstreamParser, field) &&               \
                       sizeof(((MD_PARSER *)0)->field) == sizeof(((UpstreamParser *)0)->field),    \
                   "MD_PARSER." #field " must stay where upstream md4c has it")
SAME_LAYOUT(abi_version);
SAME_LAYOUT(flags);
SAME_LAYOUT(enter_block);
SAME_LAYOUT(leave_block);
SAME_LAYOUT(enter_span);
SAME_LAYOUT(leave_span);
SAME_LAYOUT(text);
SAME_LAYOUT(debug_log);
SAME_LAYOUT(syntax);
_Static_assert(sizeof(MD_PARSER) == sizeof(UpstreamParser), "MD_PARSER must keep the size upstream md4c gives it");

typedef struct {
    char *text;
    size_t length;
    size_t capacity;
    const char *input;
    size_t inputSize;
} Log;

static void append(Log *log, const char *bytes, size_t count) {
    if (log->length + count + 1 > log->capacity) {
        log->capacity = (log->length + count + 1) * 2;
        log->text = realloc(log->text, log->capacity);
    }
    memcpy(log->text + log->length, bytes, count);
    log->length += count;
    log->text[log->length] = '\0';
}

static void appendFormat(Log *log, const char *format, ...) {
    char buffer[64];
    va_list arguments;
    va_start(arguments, format);
    int count = vsnprintf(buffer, sizeof buffer, format, arguments);
    va_end(arguments);
    append(log, buffer, (size_t)count);
}

static void appendQuoted(Log *log, const char *bytes, size_t count) {
    append(log, " \"", 2);
    for (size_t i = 0; i < count; i++) {
        unsigned char byte = (unsigned char)bytes[i];
        if (byte >= 0x20 && byte < 0x7f && byte != '"' && byte != '\\') {
            append(log, (const char *)&byte, 1);
        } else {
            appendFormat(log, "\\x%02x", byte);
        }
    }
    append(log, "\"", 1);
}

static void appendAttribute(Log *log, const char *name, const MD_ATTRIBUTE *attribute) {
    appendFormat(log, " %s=", name);
    appendQuoted(log, attribute->text, attribute->text ? attribute->size : 0);
    if (attribute->substr_types && attribute->substr_offsets) {
        for (unsigned i = 0; attribute->substr_offsets[i] < attribute->size; i++) {
            appendFormat(log, " %d@%u", attribute->substr_types[i], attribute->substr_offsets[i]);
        }
    }
}

static void appendCharacter(Log *log, const char *name, MD_CHAR character) {
    appendFormat(log, " %s=%d", name, (int)(unsigned char)character);
}

static const char *const blockNames[] = {
    "DOC", "QUOTE", "UL", "OL", "LI", "HR", "H", "CODE", "HTML", "P", "TABLE", "THEAD", "TBODY", "TR", "TH",
    "TD", "FOOTNOTE_DEF_SECTION", "FOOTNOTE_DEF", "ADMONITION", "BLANK"};
static const char *const spanNames[] = {
    "EM", "STRONG", "A", "IMG", "CODE", "INS", "DEL", "LATEXMATH", "LATEXMATH_DISPLAY", "WIKILINK", "U",
    "SPOILER", "SUPERSCRIPT", "SUBSCRIPT", "FOOTNOTE_REF", "MARK"};
static const char *const textNames[] = {
    "NORMAL", "NULLCHAR", "BR", "SOFTBR", "ENTITY", "CODE", "HTML", "LATEXMATH"};

static void appendName(Log *log, const char *event, const char *const *names, size_t count, int type) {
    if (type >= 0 && (size_t)type < count) {
        appendFormat(log, "%s %s", event, names[type]);
    } else {
        appendFormat(log, "%s %d", event, type);
    }
}

static void appendBlock(Log *log, const char *event, MD_BLOCKTYPE type, void *detail) {
    appendName(log, event, blockNames, sizeof blockNames / sizeof *blockNames, (int)type);
    switch (type) {
    case MD_BLOCK_UL: {
        MD_BLOCK_UL_DETAIL *ul = detail;
        appendFormat(log, " tight=%d", ul->is_tight);
        appendCharacter(log, "mark", ul->mark);
        break;
    }
    case MD_BLOCK_OL: {
        MD_BLOCK_OL_DETAIL *ol = detail;
        appendFormat(log, " start=%u tight=%d", ol->start, ol->is_tight);
        appendCharacter(log, "delimiter", ol->mark_delimiter);
        break;
    }
    case MD_BLOCK_LI: {
        MD_BLOCK_LI_DETAIL *li = detail;
        appendFormat(log, " task=%d", li->is_task);
        if (li->is_task) {
            appendCharacter(log, "mark", li->task_mark);
            appendFormat(log, " at=%u", li->task_mark_offset);
        }
        break;
    }
    case MD_BLOCK_H:
        appendFormat(log, " level=%u", ((MD_BLOCK_H_DETAIL *)detail)->level);
        break;
    case MD_BLOCK_CODE: {
        MD_BLOCK_CODE_DETAIL *code = detail;
        appendCharacter(log, "fence", code->fence_char);
        appendAttribute(log, "info", &code->info);
        appendAttribute(log, "lang", &code->lang);
        break;
    }
    case MD_BLOCK_TABLE: {
        MD_BLOCK_TABLE_DETAIL *table = detail;
        appendFormat(log, " columns=%u head=%u body=%u", table->col_count, table->head_row_count,
                     table->body_row_count);
        break;
    }
    case MD_BLOCK_TH:
    case MD_BLOCK_TD:
        appendFormat(log, " align=%d", (int)((MD_BLOCK_TD_DETAIL *)detail)->align);
        break;
    case MD_BLOCK_FOOTNOTE_DEF: {
        MD_BLOCK_FOOTNOTE_DEF_DETAIL *footnote = detail;
        appendFormat(log, " id=%u references=%u", footnote->id, footnote->ref_count);
        appendAttribute(log, "label", &footnote->label);
        break;
    }
    case MD_BLOCK_ADMONITION:
        appendAttribute(log, "type", &((MD_BLOCK_ADMONITION_DETAIL *)detail)->type);
        break;
    case MD_BLOCK_BLANK:
        appendFormat(log, " lines=%u", ((MD_BLOCK_BLANK_DETAIL *)detail)->line_count);
        break;
    default:
        break;
    }
    append(log, "\n", 1);
}

static void appendSpan(Log *log, const char *event, MD_SPANTYPE type, void *detail) {
    appendName(log, event, spanNames, sizeof spanNames / sizeof *spanNames, (int)type);
    switch (type) {
    case MD_SPAN_A: {
        MD_SPAN_A_DETAIL *link = detail;
        appendAttribute(log, "href", &link->href);
        appendAttribute(log, "title", &link->title);
        appendFormat(log, " autolink=%d", link->is_autolink);
        break;
    }
    case MD_SPAN_IMG: {
        MD_SPAN_IMG_DETAIL *image = detail;
        appendAttribute(log, "src", &image->src);
        appendAttribute(log, "title", &image->title);
        break;
    }
    case MD_SPAN_WIKILINK:
        appendAttribute(log, "target", &((MD_SPAN_WIKILINK_DETAIL *)detail)->target);
        break;
    case MD_SPAN_FOOTNOTE_REF: {
        MD_SPAN_FOOTNOTE_REF_DETAIL *reference = detail;
        appendFormat(log, " id=%u reference=%u", reference->id, reference->ref_id);
        appendAttribute(log, "label", &reference->label);
        break;
    }
    default:
        break;
    }
    append(log, "\n", 1);
}

static int enterBlock(MD_BLOCKTYPE type, void *detail, void *userdata) {
    appendBlock(userdata, "enter", type, detail);
    return 0;
}

static int leaveBlock(MD_BLOCKTYPE type, void *detail, void *userdata) {
    appendBlock(userdata, "leave", type, detail);
    return 0;
}

static int enterSpan(MD_SPANTYPE type, void *detail, void *userdata) {
    appendSpan(userdata, "enter", type, detail);
    return 0;
}

static int leaveSpan(MD_SPANTYPE type, void *detail, void *userdata) {
    appendSpan(userdata, "leave", type, detail);
    return 0;
}

// The position of text that md4c passes as a pointer into the input matters to callers that map
// text back to the source, so the log records it. Text from md4c's own buffers logs `-`.
static int logText(MD_TEXTTYPE type, const MD_CHAR *bytes, MD_SIZE size, void *userdata) {
    Log *log = userdata;
    appendName(log, "text", textNames, sizeof textNames / sizeof *textNames, (int)type);
    uintptr_t address = (uintptr_t)bytes;
    uintptr_t input = (uintptr_t)log->input;
    if (address >= input && address - input <= log->inputSize && size <= log->inputSize - (address - input)) {
        appendFormat(log, " @%zu", (size_t)(address - input));
    } else {
        append(log, " @-", 3);
    }
    appendQuoted(log, bytes, size);
    append(log, "\n", 1);
    return 0;
}

#ifndef MD4C_EVENT_LOG_MAIN
static void opener(MD_OFFSET offset, void *userdata) {
    appendFormat(userdata, "opener %u\n", offset);
}
#endif

char *md4c_event_log(const char *text, size_t size, unsigned flags, Md4cEventLogMode mode) {
    Log log = {NULL, 0, 0, text, size};
    append(&log, "", 0);
    MD_PARSER parser = {0, flags, enterBlock, leaveBlock, enterSpan, leaveSpan, logText, NULL, NULL};
    int result;
#ifdef MD4C_EVENT_LOG_MAIN
    (void)mode;
    result = md_parse(text, (MD_SIZE)size, &parser, &log);
#else
    switch (mode) {
    case MD4C_EVENT_LOG_PARSE:
        result = md_parse(text, (MD_SIZE)size, &parser, &log);
        break;
    case MD4C_EVENT_LOG_NULL_OPENER:
        result = md_parse_with_openers(text, (MD_SIZE)size, &parser, NULL, &log);
        break;
    case MD4C_EVENT_LOG_TABLE_OPENERS:
        result = md_parse_with_table_openers(text, (MD_SIZE)size, &parser, opener, &log);
        break;
    default:
        result = md_parse_with_openers(text, (MD_SIZE)size, &parser, opener, &log);
        break;
    }
#endif
    appendFormat(&log, "result %d\n", result);
    return log.text;
}

#ifdef MD4C_EVENT_LOG_MAIN
// Reads records of `<flags> <size>\n` followed by `size` bytes of markdown from standard input,
// and writes `<length>\n` followed by the md_parse() log of each. This build calls only
// md_parse(), so it also links against an md4c without md_parse_with_openers().
int main(void) {
    unsigned flags;
    size_t size;
    while (scanf("%u %zu", &flags, &size) == 2 && getchar() == '\n') {
        char *markdown = malloc(size + 1);
        if (fread(markdown, 1, size, stdin) != size) {
            return 1;
        }
        char *log = md4c_event_log(markdown, size, flags, MD4C_EVENT_LOG_PARSE);
        printf("%zu\n%s", strlen(log), log);
        free(log);
        free(markdown);
    }
    return 0;
}
#endif
