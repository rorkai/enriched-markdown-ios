#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    MD4C_EVENT_LOG_PARSE = 0,
    MD4C_EVENT_LOG_NULL_OPENER = 1,
    MD4C_EVENT_LOG_OPENERS = 2,
    MD4C_EVENT_LOG_TABLE_OPENERS = 3
} Md4cEventLogMode;

// Parses `size` bytes of `text` with md4c and returns one line of text for each callback, then
// a line with the value md4c returned. MD4C_EVENT_LOG_PARSE calls md_parse().
// MD4C_EVENT_LOG_NULL_OPENER calls md_parse_with_openers() without a callback, and
// MD4C_EVENT_LOG_OPENERS calls it with a callback that adds an `opener` line.
// MD4C_EVENT_LOG_TABLE_OPENERS calls md_parse_with_table_openers() with that callback. Free the
// result with free().
char *md4c_event_log(const char *text, size_t size, unsigned flags, Md4cEventLogMode mode);

#ifdef __cplusplus
}
#endif
