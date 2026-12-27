#ifndef MARKLOOK_H
#define MARKLOOK_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Render flags bitmask
#define MARKLOOK_FLAG_SHOW_FOOTER      (1u << 0)
#define MARKLOOK_FLAG_SHOW_FRONTMATTER (1u << 1)
#define MARKLOOK_FLAG_LINE_NUMBERS     (1u << 2)
#define MARKLOOK_FLAG_THUMBNAIL_MODE   (1u << 3)

// Renders UTF-8 Markdown bytes into a complete UTF-8 HTML document.
// Returns a newly allocated buffer of length *out_len (not null-terminated).
// Free the returned pointer with marklook_free(ptr, out_len).
uint8_t *marklook_render_html(
    const uint8_t *input_ptr,
    size_t input_len,
    uint32_t flags,
    uint16_t base_font_size,
    size_t *out_len
);

// Frees a buffer returned by marklook_render_html.
void marklook_free(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif // MARKLOOK_H
