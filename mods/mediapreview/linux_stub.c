// Linux preview stub: same begin/poll/take ABI as wic.c and wic_mac.c.
// Decoding is not supported on Linux yet, so begin always fails cleanly.
#include <stdint.h>
#include <string.h>

uint64_t aorta_wic_begin(const char *path, uint64_t len) {
    (void)path;
    (void)len;
    return 0;
}

uint64_t aorta_wic_poll(void) {
    // 1 means "idle, no result" (matching wic.c and wic_mac.c).
    return 1;
}

uint64_t aorta_wic_take(uint8_t *dst, uint64_t len) {
    // No result is available; still zero any caller-provided buffer.
    if (dst && len) memset(dst, 0, (size_t)len);
    return 0;
}
