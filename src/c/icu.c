/* ICU renames each entry point with its version (ubrk_open_78) through a macro that Zig's C
   translation cannot expand, so lekha reaches the break iterators through these wrappers.
   kind: 0 character (grapheme), 1 word, 2 line. */
#include <unicode/ubrk.h>
#include <unicode/ustring.h>

void *lk_brk_open(int kind, const UChar *text, int len) {
    UErrorCode st = U_ZERO_ERROR;
    UBreakIterator *b = ubrk_open((UBreakIteratorType)kind, "", text, len, &st);
    return U_FAILURE(st) ? 0 : b;
}
int lk_brk_first(void *b) { return ubrk_first((UBreakIterator *)b); }
int lk_brk_next(void *b) { return ubrk_next((UBreakIterator *)b); }
int lk_brk_following(void *b, int off) { return ubrk_following((UBreakIterator *)b, off); }
int lk_brk_preceding(void *b, int off) { return ubrk_preceding((UBreakIterator *)b, off); }
int lk_brk_rule(void *b) { return ubrk_getRuleStatus((UBreakIterator *)b); }
void lk_brk_close(void *b) { ubrk_close((UBreakIterator *)b); }
