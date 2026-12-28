// Standalone headless macOS host verification tests (no GUI window, no real clipboard).
// Covers ui_mac_a11y_* (VoiceOver cache), ui_metal_* (Retina/scale resize & shutdown),
// and ui_ime.h (dead-key/combining/UTF-8/CRLF commit queue).
// Build & run:
//   clang -std=c23 -fobjc-arc -DUI_METAL_TEST -Wall -Wextra -Werror -I pkg/ui -I pkg/ui/mac \
//         pkg/ui/mac/host_headless_tests.m pkg/ui/mac/a11y_mac.m pkg/ui/mac/metal_mac.m pkg/ui/mac/shell_mac.m \
//         -framework AppKit -framework Metal -framework QuartzCore -framework CoreText \
//         -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers \
//         -framework Carbon -framework CoreVideo -framework IOSurface \
//         -o /tmp/host_headless_tests && /tmp/host_headless_tests
#if !__has_feature(objc_arc)
#error "host_headless_tests.m requires -fobjc-arc"
#endif
#import <Cocoa/Cocoa.h>
#import <QuartzCore/CAMetalLayer.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../ui_ime.h"
#include "ui_abi.h"

bool ui_shell_test_marked_intersection(void);

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(expr) do { \
    ++g_checks; \
    if (!(expr)) { \
        ++g_failures; \
        fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #expr); \
    } \
} while (0)

typedef struct ActionLog {
    int count;
    uint32_t last_action;
    uint64_t last_id;
} ActionLog;

static void on_a11y_action(void *ctx, uint32_t action, uint64_t node_id) {
    ActionLog *log = (ActionLog *)ctx;
    if (!log) return;
    log->count++;
    log->last_action = action;
    log->last_id = node_id;
}

static void test_ime_helpers(void) {
    // Dead-key precomposed, combining, CJK, emoji, and CRLF.
    const uint8_t precomp[] = "\xC3\xA9"; // é
    CHECK(ui_utf8_clamp(precomp, 2u, 2u) == 2u);
    CHECK(ui_utf8_clamp(precomp, 2u, 1u) == 0u);
    CHECK(ui_utf8_first_scalar(precomp, 2u) == 0x00E9u);

    const uint8_t combining[] = "e\xCC\x81"; // e + U+0301
    CHECK(ui_utf8_clamp(combining, 3u, 3u) == 3u);
    CHECK(ui_utf8_clamp(combining, 3u, 2u) == 1u);

    const uint8_t crlf_emoji[] = "hi\r\n\xF0\x9F\x9A\x80\r\n"; // hi\r\n🚀\r\n
    CHECK(ui_utf8_clamp(crlf_emoji, sizeof(crlf_emoji) - 1u, sizeof(crlf_emoji) - 1u) == sizeof(crlf_emoji) - 1u);
    CHECK(ui_utf8_clamp(crlf_emoji, sizeof(crlf_emoji) - 1u, 6u) == 4u); // must not split 4-byte emoji

    // Invalid sequences: overlong, UTF-16 surrogate, > U+10FFFF, stray continuation.
    const uint8_t overlong[] = { 0xC0u, 0xAFu };
    const uint8_t surrogate[] = { 0xEDu, 0xA0u, 0x80u };
    const uint8_t too_high[] = { 0xF4u, 0x90u, 0x80u, 0x80u };
    const uint8_t stray[] = { 0x80u };
    CHECK(ui_utf8_clamp(overlong, 2u, 2u) == 0u);
    CHECK(ui_utf8_clamp(surrogate, 3u, 3u) == 0u);
    CHECK(ui_utf8_clamp(too_high, 4u, 4u) == 0u);
    CHECK(ui_utf8_clamp(stray, 1u, 1u) == 0u);

    // FIFO queue push/peek/non-destructive pop/unpush + multi-byte clamp at UI_IME_BUF_CAP - 1.
    UiImeCommitQueue q;
    memset(&q, 0, sizeof(q));
    CHECK(ui_ime_commit_queue_push(&q, combining, 3u) == 3u);
    CHECK(ui_ime_commit_queue_push(&q, precomp, 2u) == 2u);
    ui_ime_commit_queue_unpush(&q);
    CHECK(q.count == 1u);
    CHECK(ui_ime_commit_queue_peek_len(&q) == 3u);

    uint8_t small[2] = { 0 };
    CHECK(ui_ime_commit_queue_pop(&q, small, sizeof(small)) == 0u);
    CHECK(q.count == 1u); // non-destructive pop preserved entry

    uint8_t out[16] = { 0 };
    size_t got = ui_ime_commit_queue_pop(&q, out, sizeof(out));
    CHECK(got == 3u && memcmp(out, combining, 3u) == 0 && out[3] == 0u);
    CHECK(q.count == 0u);

    // Large payload ending in a 4-byte emoji straddling UI_IME_BUF_CAP - 1.
    uint8_t big[UI_IME_BUF_CAP + 8u];
    memset(big, 'a', sizeof(big));
    size_t split_at = UI_IME_BUF_CAP - 3u; // leaves 2 bytes before cap-1 (cannot fit 4-byte emoji)
    big[split_at] = 0xF0u;
    big[split_at + 1u] = 0x9Fu;
    big[split_at + 2u] = 0x9Au;
    big[split_at + 3u] = 0x80u;
    CHECK(ui_ime_commit_queue_push(&q, big, sizeof(big)) == (uint32_t)split_at);
    uint8_t big_out[UI_IME_BUF_CAP];
    CHECK(ui_ime_commit_queue_pop(&q, big_out, sizeof(big_out)) == split_at);
}

static void test_a11y_headless(void) {
    ActionLog log = { 0 };
    UiMacA11y *a = ui_mac_a11y_create(NULL, on_a11y_action, &log);
    CHECK(a != NULL);
    CHECK(ui_mac_a11y_node_count(a) == 0uLL);
    CHECK(!ui_mac_a11y_update(a, NULL, 1uLL, NULL, 0uLL, NULL, 0uLL, 0uLL, false));

    const char blob[] = "Save\0mixed\0Heading\0Line1\r\nLine2\0\xFF\xFE";
    // Offsets:
    //   Save    @ 0,  len 4
    //   mixed   @ 5,  len 5
    //   Heading @ 11, len 7
    //   Line1.. @ 19, len 12
    //   \xFF\xFE @ 32, len 2
    UiA11yNode nodes[5] = {
        { .id = 1, .parent = 0, .x = 10, .y = 20, .w = 200, .h = 100, .role = UI_A11Y_ROLE_GROUP },
        { .id = 2, .parent = 1, .x = 5,  .y = 6,  .w = 40,  .h = 20,
          .label_at = 0, .label_len = 4, .value_at = 0, .value_len = 4, .role = UI_A11Y_ROLE_BUTTON },
        { .id = 3, .parent = 1, .x = 50, .y = 6,  .w = 30,  .h = 20,
          .label_at = 0, .label_len = 4, .value_at = 5, .value_len = 5, .role = UI_A11Y_ROLE_SWITCH },
        { .id = 4, .parent = 1, .x = 0,  .y = 30, .w = 100, .h = 20,
          .label_at = 11, .label_len = 7, .role = UI_A11Y_ROLE_HEADING },
        { .id = 5, .parent = 1, .x = 0,  .y = 55, .w = 100, .h = 20,
          .label_at = 32, .label_len = 2, .value_at = 19, .value_len = 12,
          .role = UI_A11Y_ROLE_TEXT_FIELD, .flags = UI_A11Y_FLAG_DISABLED },
    };
    CHECK(ui_mac_a11y_update(a, nodes, 5uLL, NULL, 0uLL, (const uint8_t *)blob, sizeof(blob) - 1u, 2uLL, true));
    CHECK(ui_mac_a11y_node_count(a) == 5uLL);

    // Hit test before scale change (button at abs (15, 26) size (40, 20)).
    NSAccessibilityElement *btn = (__bridge NSAccessibilityElement *)ui_mac_a11y_hit_test(a, 20.0f, 30.0f);
    CHECK(btn != nil);
    CHECK([btn.accessibilityTitle isEqualToString:@"Save"]);
    CHECK(btn.accessibilityLabel == nil); // no duplicate VoiceOver speech
    CHECK(btn.accessibilityValue == nil);
    CHECK(ui_mac_a11y_focused_element(a) == (__bridge void *)btn);
    CHECK([btn accessibilityPerformPress] == YES);
    CHECK(log.count == 1 && log.last_action == UI_A11Y_ACT_PRESS && log.last_id == 2uLL);

    // Switch tri-state value (@2 for "mixed").
    NSAccessibilityElement *sw = (__bridge NSAccessibilityElement *)ui_mac_a11y_hit_test(a, 65.0f, 30.0f);
    CHECK(sw != nil);
    CHECK([sw.accessibilityValue isEqual:@2]);

    // Heading falls back to accessibilityValue when valueText is empty.
    NSAccessibilityElement *hd = (__bridge NSAccessibilityElement *)ui_mac_a11y_hit_test(a, 20.0f, 55.0f);
    CHECK(hd != nil);
    CHECK(hd.accessibilityLabel == nil);
    CHECK([hd.accessibilityValue isEqualToString:@"Heading"]);

    // Disabled field with invalid UTF-8 label (lossy ASCII '?') and CRLF value.
    NSAccessibilityElement *tf = (__bridge NSAccessibilityElement *)ui_mac_a11y_hit_test(a, 20.0f, 80.0f);
    CHECK(tf != nil);
    CHECK([tf.accessibilityLabel isEqualToString:@"??"]);
    CHECK([tf.accessibilityValue isEqualToString:@"Line1\r\nLine2"]);
    CHECK(tf.isAccessibilityEnabled == NO);
    CHECK([tf accessibilityPerformPress] == NO);

    // Scale change doubles hit-test coordinates; ignore NaN/0 scale.
    ui_mac_a11y_set_ui_scale(a, 0.0f);
    ui_mac_a11y_set_ui_scale(a, NAN);
    ui_mac_a11y_set_ui_scale(a, 2.0f);
    CHECK(ui_mac_a11y_hit_test(a, 20.0f, 30.0f) == NULL);
    CHECK(ui_mac_a11y_hit_test(a, 40.0f, 60.0f) == (__bridge void *)btn);

    // Removing focused node clears focus.
    uint64_t rem[1] = { 2uLL };
    CHECK(ui_mac_a11y_update(a, NULL, 0uLL, rem, 1uLL, NULL, 0uLL, 0uLL, false));
    CHECK(ui_mac_a11y_node_count(a) == 4uLL);
    CHECK(ui_mac_a11y_focused_element(a) == NULL);

    // Cyclic parents (10 -> 11 -> 10) must not loop and must remain reachable.
    UiA11yNode cyc[2] = {
        { .id = 10, .parent = 11, .x = 0, .y = 0, .w = 10, .h = 10, .role = UI_A11Y_ROLE_GROUP },
        { .id = 11, .parent = 10, .x = 0, .y = 0, .w = 10, .h = 10, .role = UI_A11Y_ROLE_GROUP },
    };
    CHECK(ui_mac_a11y_update(a, cyc, 2uLL, NULL, 0uLL, NULL, 0uLL, 0uLL, false));
    CHECK(ui_mac_a11y_node_count(a) == 6uLL);

    // Headless announce returns false (no window) cleanly.
    const uint8_t msg[] = "done";
    CHECK(!ui_mac_a11y_announce(a, msg, 4uLL, true));

    // Detach and destroy invalidate any retained element.
    ui_mac_a11y_detach(a);
    ui_mac_a11y_destroy(a);
    CHECK(sw.isAccessibilityEnabled == NO);
    ui_mac_a11y_destroy(NULL);
}

static void test_metal_headless_resize_and_shutdown(void) {
    UiMetal *m = ui_metal_create(NULL, 64u, 48u, 1.0f, true);
    if (!m) {
        fprintf(stderr, "SKIP: Metal device unavailable on this host\n");
        return;
    }
    uint64_t tok = ui_metal_render_frame(
        m, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u,
        0.0f, UI_METAL_FRAME_OFFSCREEN | UI_METAL_FRAME_NO_GLYPH_BUDGET
    );
    CHECK(tok > 0uLL);
    CHECK(ui_metal_read_pixels(m, NULL, 0uLL) == ((64uLL << 32) | 48uLL));

    // 1x -> 2x Retina transition doubles pixel backing dimensions.
    ui_metal_resize(m, 64u, 48u, 2.0f);
    CHECK(ui_metal_render_frame(
        m, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u,
        0.0f, UI_METAL_FRAME_OFFSCREEN | UI_METAL_FRAME_NO_GLYPH_BUDGET
    ) > 0uLL);
    CHECK(ui_metal_read_pixels(m, NULL, 0uLL) == ((128uLL << 32) | 96uLL));

    // Fractional scale (1.25x) and invalid scales (NaN, 0) stay valid & rounded.
    ui_metal_resize(m, 50u, 40u, 1.25f);
    ui_metal_resize(m, 50u, 40u, NAN);
    ui_metal_resize(m, 50u, 40u, 0.0f);
    CHECK(ui_metal_render_frame(
        m, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u,
        0.0f, UI_METAL_FRAME_OFFSCREEN | UI_METAL_FRAME_NO_GLYPH_BUDGET
    ) > 0uLL);
    CHECK(ui_metal_read_pixels(m, NULL, 0uLL) == ((63uLL << 32) | 50uLL));

    // Zero-dimension resize clamps offscreen texture to >= 1x1 without crashing.
    ui_metal_resize(m, 0u, 0u, 2.0f);
    CHECK(ui_metal_render_frame(
        m, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u,
        0.0f, UI_METAL_FRAME_OFFSCREEN | UI_METAL_FRAME_NO_GLYPH_BUDGET
    ) > 0uLL);
    CHECK(ui_metal_read_pixels(m, NULL, 0uLL) == ((1uLL << 32) | 1uLL));

    // Oversized resize clamps reported target dimensions to 16384x16384 (without allocating VRAM).
    ui_metal_resize(m, 100000u, 100000u, 2.0f);
    CHECK(ui_metal_read_pixels(m, NULL, 0uLL) == ((16384uLL << 32) | 16384uLL));

    // Resize back and read actual pixels into caller buffer.
    ui_metal_resize(m, 16u, 16u, 1.0f);
    CHECK(ui_metal_render_frame(
        m, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u, NULL, 0u,
        0.0f, UI_METAL_FRAME_OFFSCREEN | UI_METAL_FRAME_NO_GLYPH_BUDGET
    ) > 0uLL);
    uint8_t px[16u * 16u * 4u];
    memset(px, 0xAA, sizeof(px));
    CHECK(ui_metal_read_pixels(m, px, sizeof(px)) == sizeof(px));
    CHECK(px[0] == 0u && px[3] == 0u); // transparent clear color

    ui_metal_destroy(m);
    ui_metal_destroy(NULL);

    // Unattached layers test drawable bounds without opening a window or requesting a drawable.
    CAMetalLayer *main_layer = [CAMetalLayer layer];
    CAMetalLayer *overlay = [CAMetalLayer layer];
    m = ui_metal_create((__bridge void *)main_layer, 50u, 40u, 1.25f, false);
    CHECK(m != NULL);
    if (!m) return;
    CHECK(CGSizeEqualToSize(main_layer.drawableSize, CGSizeMake(63, 50)));
    ui_metal_set_overlay_layer(m, (__bridge void *)overlay);
    CHECK(CGSizeEqualToSize(overlay.drawableSize, main_layer.drawableSize));
    ui_metal_resize(m, 100000u, 0u, 2.0f);
    CHECK(CGSizeEqualToSize(main_layer.drawableSize, CGSizeMake(16384, 1)));
    CHECK(CGSizeEqualToSize(overlay.drawableSize, main_layer.drawableSize));
    ui_metal_destroy(m);
}

int main(void) {
    @autoreleasepool {
        test_ime_helpers();
        CHECK(ui_shell_test_marked_intersection());
        test_a11y_headless();
        test_metal_headless_resize_and_shutdown();
    }
    if (g_failures != 0) {
        fprintf(stderr, "host_headless_tests: %d/%d FAILED\n", g_failures, g_checks);
        return 1;
    }
    printf("host_headless_tests: %d checks passed\n", g_checks);
    return 0;
}
