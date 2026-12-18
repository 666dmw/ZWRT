#include <linux/string.h>

/* The parser also copies fixed-length slices that lack a final NUL. */
static inline void oaf_copy_field(void *dst, const char *src, size_t len)
{
	memcpy_and_pad(dst, len, src, strnlen(src, len), 0);
}
