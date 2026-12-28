// Standalone headless mock tests for pkg/ui/win/clipboard_win.h.
// Every Win32 clipboard/memory entry point used by the clipboard code is mapped to an
// in-memory mock below; this executable never calls the real clipboard or creates a window.
// Build (llvm-mingw clang):
//   clang -std=c23 -Wall -Wextra -Wshadow -Werror -I pkg/ui/win \
//         pkg/ui/win/clipboard_mock_tests.c -o .blood/clipboard_mock_tests.exe
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../ui_ime.h"
#include "ui_win.h"

// Preserve the public C ABI declared in ui_win.h.
_Static_assert(
    _Generic(&ui_win_clipboard_set_utf8, bool (*)(uint64_t, const uint8_t *, uint64_t): 1, default: 0),
    "ui_win_clipboard_set_utf8 ABI changed");
_Static_assert(
    _Generic(&ui_win_clipboard_get_utf8, uint64_t (*)(uint64_t, uint8_t *, uint64_t): 1, default: 0),
    "ui_win_clipboard_get_utf8 ABI changed");

static int g_failures;
static int g_checks;

#define CHECK(cond) do { \
    ++g_checks; \
    if (!(cond)) { \
        ++g_failures; \
        printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    } \
} while (0)

// -----------------------------------------------------------------------------
// In-memory Win32 clipboard/memory mock
// -----------------------------------------------------------------------------
#define MOCK_MAX_BLOCKS 128

typedef struct MockBlock {
    size_t   bytes;
    unsigned locks;
    uint8_t *data;
} MockBlock;

static MockBlock *mock_blocks[MOCK_MAX_BLOCKS];
static int mock_live_blocks;
static int mock_errors;

static HANDLE mock_clip_handle;
static bool mock_clip_open;
static HWND mock_last_owner;
static unsigned mock_open_calls;
static unsigned mock_open_fail_count;
static unsigned mock_close_calls;
static unsigned mock_sleep_calls;
static unsigned long long mock_sleep_ms;
static bool mock_empty_fail;
static bool mock_set_fail;
static bool mock_get_null;
static bool mock_alloc_fail;
static bool mock_lock_fail;
static bool mock_mb_all_fail;
static unsigned mock_mb_calls;
static unsigned mock_mb_fail_on;
static bool mock_wc_all_fail;
static unsigned mock_wc_calls;
static unsigned mock_wc_fail_on;

static MockBlock *mock_find(HGLOBAL h) {
    if (!h) return NULL;
    for (int i = 0; i < MOCK_MAX_BLOCKS; ++i) {
        if (mock_blocks[i] && (HGLOBAL)mock_blocks[i] == h) return mock_blocks[i];
    }
    return NULL;
}

static bool mock_free_block(HGLOBAL h) {
    if (!h) return false;
    for (int i = 0; i < MOCK_MAX_BLOCKS; ++i) {
        if (mock_blocks[i] && (HGLOBAL)mock_blocks[i] == h) {
            free(mock_blocks[i]->data);
            free(mock_blocks[i]);
            mock_blocks[i] = NULL;
            --mock_live_blocks;
            return true;
        }
    }
    ++mock_errors; // double free or foreign handle
    return false;
}

static void mock_begin(void) {
    for (int i = 0; i < MOCK_MAX_BLOCKS; ++i) {
        if (mock_blocks[i]) {
            free(mock_blocks[i]->data);
            free(mock_blocks[i]);
            mock_blocks[i] = NULL;
        }
    }
    mock_live_blocks = 0;
    mock_errors = 0;
    mock_clip_handle = NULL;
    mock_clip_open = false;
    mock_last_owner = NULL;
    mock_open_calls = 0;
    mock_open_fail_count = 0;
    mock_close_calls = 0;
    mock_sleep_calls = 0;
    mock_sleep_ms = 0;
    mock_empty_fail = false;
    mock_set_fail = false;
    mock_get_null = false;
    mock_alloc_fail = false;
    mock_lock_fail = false;
    mock_mb_all_fail = false;
    mock_mb_calls = 0;
    mock_mb_fail_on = 0;
    mock_wc_all_fail = false;
    mock_wc_calls = 0;
    mock_wc_fail_on = 0;
}

static HGLOBAL mock_GlobalAlloc(UINT flags, SIZE_T bytes) {
    if (flags != GMEM_MOVEABLE || mock_alloc_fail) return NULL;
    int slot = -1;
    for (int i = 0; i < MOCK_MAX_BLOCKS; ++i) {
        if (!mock_blocks[i]) { slot = i; break; }
    }
    if (slot < 0) return NULL;
    MockBlock *b = (MockBlock *)calloc(1, sizeof(*b));
    if (!b) return NULL;
    b->bytes = bytes;
    b->data = (uint8_t *)calloc(1, bytes ? bytes : 1u);
    if (!b->data) { free(b); return NULL; }
    mock_blocks[slot] = b;
    ++mock_live_blocks;
    return (HGLOBAL)b;
}

static HGLOBAL mock_GlobalFree(HGLOBAL h) {
    (void)mock_free_block(h);
    return NULL;
}

static LPVOID mock_GlobalLock(HGLOBAL h) {
    MockBlock *b = mock_find(h);
    if (!b) { ++mock_errors; return NULL; }
    if (mock_lock_fail) return NULL;
    ++b->locks;
    return (LPVOID)b->data;
}

static BOOL mock_GlobalUnlock(HGLOBAL h) {
    MockBlock *b = mock_find(h);
    if (!b) { ++mock_errors; return FALSE; }
    if (b->locks == 0u) { ++mock_errors; return FALSE; }
    --b->locks;
    return TRUE;
}

static SIZE_T mock_GlobalSize(HGLOBAL h) {
    MockBlock *b = mock_find(h);
    if (!b) { ++mock_errors; return 0u; }
    return (SIZE_T)b->bytes;
}

static BOOL mock_OpenClipboard(HWND owner) {
    ++mock_open_calls;
    if (mock_clip_open) { ++mock_errors; return FALSE; }
    if (mock_open_calls <= mock_open_fail_count) return FALSE;
    mock_clip_open = true;
    mock_last_owner = owner;
    return TRUE;
}

static BOOL mock_CloseClipboard(void) {
    if (!mock_clip_open) { ++mock_errors; return FALSE; }
    mock_clip_open = false;
    ++mock_close_calls;
    return TRUE;
}

static BOOL mock_EmptyClipboard(void) {
    if (!mock_clip_open) { ++mock_errors; return FALSE; }
    if (mock_empty_fail) return FALSE;
    if (mock_clip_handle) {
        (void)mock_free_block(mock_clip_handle);
        mock_clip_handle = NULL;
    }
    return TRUE;
}

static HANDLE mock_SetClipboardData(UINT format, HANDLE h) {
    if (!mock_clip_open || format != CF_UNICODETEXT || !mock_find(h)) {
        ++mock_errors;
        return NULL;
    }
    if (mock_set_fail) return NULL;
    if (mock_clip_handle) { ++mock_errors; return NULL; }
    mock_clip_handle = h; // ownership moves to the "OS", never freed by the caller
    return h;
}

static HANDLE mock_GetClipboardData(UINT format) {
    if (!mock_clip_open || format != CF_UNICODETEXT) { ++mock_errors; return NULL; }
    if (mock_get_null) return NULL;
    return mock_clip_handle;
}

static void mock_Sleep(DWORD ms) {
    ++mock_sleep_calls;
    mock_sleep_ms += ms;
}

static int mock_MultiByteToWideChar(UINT cp, DWORD flags, LPCCH src, int srclen, LPWSTR dst, int dstlen) {
    ++mock_mb_calls;
    if (mock_mb_all_fail) return 0;
    if (mock_mb_fail_on && mock_mb_calls == mock_mb_fail_on) return 0;
    return MultiByteToWideChar(cp, flags, src, srclen, dst, dstlen);
}

static int mock_WideCharToMultiByte(UINT cp, DWORD flags, LPCWCH src, int srclen, LPSTR dst, int dstlen, LPCCH def, LPBOOL used) {
    ++mock_wc_calls;
    if (mock_wc_all_fail) return 0;
    if (mock_wc_fail_on && mock_wc_calls == mock_wc_fail_on) return 0;
    return WideCharToMultiByte(cp, flags, src, srclen, dst, dstlen, def, used);
}

// Map the implementation's Win32 calls onto the mock before including it.
#define OpenClipboard        mock_OpenClipboard
#define CloseClipboard       mock_CloseClipboard
#define EmptyClipboard       mock_EmptyClipboard
#define SetClipboardData     mock_SetClipboardData
#define GetClipboardData     mock_GetClipboardData
#define GlobalAlloc          mock_GlobalAlloc
#define GlobalFree           mock_GlobalFree
#define GlobalLock           mock_GlobalLock
#define GlobalUnlock         mock_GlobalUnlock
#define GlobalSize           mock_GlobalSize
#define Sleep                mock_Sleep
#define MultiByteToWideChar  mock_MultiByteToWideChar
#define WideCharToMultiByte  mock_WideCharToMultiByte

#include "clipboard_win.h"

#undef OpenClipboard
#undef CloseClipboard
#undef EmptyClipboard
#undef SetClipboardData
#undef GetClipboardData
#undef GlobalAlloc
#undef GlobalFree
#undef GlobalLock
#undef GlobalUnlock
#undef GlobalSize
#undef Sleep
#undef MultiByteToWideChar
#undef WideCharToMultiByte

static const HWND kOwner = (HWND)(uintptr_t)0x1234u;

static HGLOBAL mock_put_wchars(const wchar_t *src, size_t wcount) {
    if (mock_clip_handle) {
        (void)mock_free_block(mock_clip_handle);
        mock_clip_handle = NULL;
    }
    HGLOBAL h = mock_GlobalAlloc(GMEM_MOVEABLE, wcount * sizeof(wchar_t));
    if (!h) return NULL;
    void *p = mock_GlobalLock(h);
    if (p) memcpy(p, src, wcount * sizeof(wchar_t));
    (void)mock_GlobalUnlock(h);
    mock_clip_handle = h;
    return h;
}

static void check_clean(void) {
    CHECK(mock_errors == 0);
    CHECK(mock_live_blocks == (mock_clip_handle ? 1 : 0));
}

static void test_ascii_roundtrip(void) {
    mock_begin();
    const uint8_t text[] = "hello";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, 5u));
    CHECK(mock_open_calls == 1u && mock_close_calls == 1u && mock_sleep_calls == 0u);
    CHECK(mock_last_owner == kOwner);
    CHECK(!mock_clip_open);
    CHECK(mock_clip_handle != NULL);
    MockBlock *b = mock_find(mock_clip_handle);
    CHECK(b != NULL);
    if (b) {
        CHECK(b->bytes == (5u + 1u) * sizeof(wchar_t));
        CHECK(b->locks == 0u);
        if (b->bytes == (5u + 1u) * sizeof(wchar_t)) {
            CHECK(memcmp(b->data, L"hello", 6u * sizeof(wchar_t)) == 0);
        }
    }

    uint8_t buf[16];
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 5u);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 0u) == 5u);
    CHECK(buf[0] == 0xAAu); // sizing query writes nothing
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 4u) == 0u);
    for (size_t i = 0; i < sizeof(buf); ++i) CHECK(buf[i] == 0xAAu); // too small: no partial write

    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 5u) == 5u);
    CHECK(memcmp(buf, "hello", 5u) == 0);
    CHECK(buf[5] == 0xAAu); // exact cap: no room for NUL, guard untouched

    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 6u) == 5u);
    CHECK(memcmp(buf, "hello\0", 6u) == 0);

    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 5u);
    CHECK(memcmp(buf, "hello", 5u) == 0 && buf[5] == 0u);
    check_clean();
}

static void test_unicode_roundtrip(void) {
    mock_begin();
    static const uint8_t text[] =
        "h\xC3\xA9llo \xE4\xB8\x96\xE7\x95\x8C \xF0\x9F\x98\x80 caf\xC3\xA9\r\n";
    const uint64_t len = (uint64_t)(sizeof(text) - 1u);
    static const wchar_t expected_w[] = L"h\u00E9llo \u4E16\u754C \U0001F600 caf\u00E9\r\n";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    MockBlock *b = mock_find(mock_clip_handle);
    CHECK(b != NULL);
    if (b) {
        CHECK(b->bytes == (wcslen(expected_w) + 1u) * sizeof(wchar_t));
        CHECK(memcmp(b->data, expected_w, b->bytes) == 0);
    }
    // UTF-16 surrogate pair for U+1F600 is present in the clipboard data.
    if (b) {
        const wchar_t *w = (const wchar_t *)b->data;
        bool saw_pair = false;
        for (size_t i = 0; i + 1u < b->bytes / sizeof(wchar_t); ++i) {
            if (w[i] == 0xD83Du && w[i + 1u] == 0xDE00u) saw_pair = true;
        }
        CHECK(saw_pair);
    }

    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == len);
    uint8_t buf[128];
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, len - 1u) == 0u); // must not split UTF-8
    CHECK(buf[0] == 0xAAu);
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, len) == len);
    CHECK(memcmp(buf, text, (size_t)len) == 0);
    CHECK(buf[len] == 0xAAu);
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, len + 1u) == len);
    CHECK(memcmp(buf, text, (size_t)len) == 0);
    CHECK(buf[len] == 0u);
    check_clean();
}

static void test_large_unicode_roundtrip(void) {
    mock_begin();
    static const uint8_t line[] = "e\xCC\x81 \xE4\xB8\x96 \xF0\x9F\x98\x80\r\n";
    const size_t line_len = sizeof(line) - 1u;
    const size_t len = 131072u * line_len;
    uint8_t *text = malloc(len);
    uint8_t *out = malloc(len + 1u);
    CHECK(text != NULL && out != NULL);
    if (text && out) {
        for (size_t pos = 0; pos < len; pos += line_len) memcpy(text + pos, line, line_len);
        CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
        CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == len);
        memset(out, 0xAA, len + 1u);
        CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, out, len - 1u) == 0u);
        CHECK(out[0] == 0xAAu && out[len - 2u] == 0xAAu);
        CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, out, len + 1u) == len);
        CHECK(memcmp(out, text, len) == 0 && out[len] == 0u);
    }
    free(out);
    free(text);
    check_clean();
}

static void test_empty_text(void) {
    mock_begin();
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, NULL, 0u));
    MockBlock *b = mock_find(mock_clip_handle);
    CHECK(b != NULL && b->bytes == sizeof(wchar_t));
    if (b && b->bytes == sizeof(wchar_t)) CHECK(((const wchar_t *)b->data)[0] == L'\0');
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    uint8_t buf[4] = {0xAAu, 0xAAu, 0xAAu, 0xAAu};
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 0u);
    CHECK(buf[0] == 0xAAu);
    check_clean();

    mock_begin();
    const uint8_t dummy[] = "x";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, dummy, 0u));
    CHECK(mock_clip_handle != NULL);
    check_clean();

    // No text on the clipboard at all.
    mock_begin();
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 0u);
    CHECK(mock_open_calls == 1u && mock_close_calls == 1u);
    CHECK(mock_clip_handle == NULL);
    check_clean();
}

static void test_rejected_inputs(void) {
    mock_begin();
    const uint8_t embedded[] = {'a', 'b', 0, 'c', 'd'};
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, embedded, sizeof(embedded)));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0 && mock_sleep_calls == 0u);

    const uint8_t one = 'a';
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, NULL, 1u));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(NULL, &one, 1u));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);

    // Oversized lengths are rejected before touching the buffer.
    const uint8_t *tiny = (const uint8_t *)"";
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, tiny, (uint64_t)INT32_MAX + 1u));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, NULL, (uint64_t)INT32_MAX + 1u));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);

    static const uint8_t truncated[] = {0xC3};
    static const uint8_t overlong[] = {0xC0, 0xAF};
    static const uint8_t surrogate[] = {0xED, 0xA0, 0x80};
    static const uint8_t stray[] = {0x80};
    static const uint8_t too_high[] = {0xF4, 0x90, 0x80, 0x80};
    static const uint8_t bad_tail[] = {'o', 'k', 0xFF};
    static const uint8_t short4[] = {0xF0, 0x9F, 0x98};
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, truncated, sizeof(truncated)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, overlong, sizeof(overlong)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, surrogate, sizeof(surrogate)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, stray, sizeof(stray)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, too_high, sizeof(too_high)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, bad_tail, sizeof(bad_tail)));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, short4, sizeof(short4)));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);

    // A rejected write leaves existing clipboard text untouched.
    static const uint8_t keep[] = "keep";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, keep, 4u));
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, embedded, sizeof(embedded)));
    uint8_t buf[16];
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 4u);
    CHECK(memcmp(buf, "keep", 4u) == 0);
    check_clean();

    // Null hwnd guards.
    mock_begin();
    CHECK(!ui_win_clipboard_set_utf8_hwnd(NULL, keep, 4u));
    CHECK(ui_win_clipboard_get_utf8_hwnd(NULL, buf, sizeof(buf)) == 0u);
    CHECK(mock_open_calls == 0u && mock_sleep_calls == 0u);
    check_clean();
}

static void test_read_edges(void) {
    // No CF_UNICODETEXT handle.
    mock_begin();
    CHECK(mock_put_wchars(L"ignored", 8u) != NULL);
    mock_get_null = true;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    CHECK(mock_close_calls == 1u && mock_open_calls == 1u);
    check_clean();

    // Zero-byte/zero-character clipboard handle is never locked.
    mock_begin();
    HGLOBAL zero = mock_GlobalAlloc(GMEM_MOVEABLE, 0u);
    CHECK(zero != NULL);
    mock_clip_handle = zero;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    CHECK(mock_find(zero) && mock_find(zero)->locks == 0u);
    CHECK(mock_close_calls == 1u);
    check_clean();

    // Non-NUL-terminated text is bounded by GlobalSize.
    mock_begin();
    static const wchar_t raw[] = {L'a', L'b', L'c'};
    CHECK(mock_put_wchars(raw, 3u) != NULL);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 3u);
    uint8_t buf[8];
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 3u) == 3u);
    CHECK(memcmp(buf, "abc", 3u) == 0);
    check_clean();

    // Text ends at the first NUL even when extra characters follow in the block.
    mock_begin();
    static const wchar_t extra[] = {L'h', L'i', L'\0', L'x', L'y', L'z'};
    CHECK(mock_put_wchars(extra, 6u) != NULL);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 2u);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 2u);
    CHECK(buf[0] == 'h' && buf[1] == 'i' && buf[2] == 0u);
    check_clean();

    // GlobalLock failure: no Unlock, but CloseClipboard still runs.
    mock_begin();
    CHECK(mock_put_wchars(L"lock", 5u) != NULL);
    mock_lock_fail = true;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    CHECK(mock_close_calls == 1u);
    CHECK(mock_find(mock_clip_handle) && mock_find(mock_clip_handle)->locks == 0u);
    mock_lock_fail = false;
    check_clean();

    // A lone surrogate cannot round-trip through UTF-8; leave the output untouched.
    mock_begin();
    static const wchar_t lone[] = {0xD800u, L'\0'};
    CHECK(mock_put_wchars(lone, 2u) != NULL);
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 0u);
    CHECK(buf[0] == 0xAAu);
    CHECK(mock_close_calls == 2u);
    check_clean();

    // WideCharToMultiByte sizing failure.
    mock_begin();
    CHECK(mock_put_wchars(L"abc", 4u) != NULL);
    mock_wc_fail_on = mock_wc_calls + 1u;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 0u);
    CHECK(mock_close_calls == 1u);
    CHECK(mock_find(mock_clip_handle) && mock_find(mock_clip_handle)->locks == 0u);
    mock_wc_fail_on = 0;
    check_clean();

    // WideCharToMultiByte conversion failure after a successful sizing pass.
    mock_begin();
    CHECK(mock_put_wchars(L"abc", 4u) != NULL);
    mock_wc_fail_on = mock_wc_calls + 2u;
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 0u);
    for (size_t i = 0; i < sizeof(buf); ++i) CHECK(buf[i] == 0xAAu);
    CHECK(mock_close_calls == 1u);
    CHECK(mock_find(mock_clip_handle) && mock_find(mock_clip_handle)->locks == 0u);
    mock_wc_fail_on = 0;
    check_clean();
}

static void test_oversized_read_and_grow(void) {
    mock_begin();
    static const uint8_t small[] = "ab";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, small, 2u));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 2u);
    // Clipboard grows between sizing query and read: old-sized buffer must not look complete.
    CHECK(mock_put_wchars(L"abcd", 5u) != NULL); // replaces prior contents in this mock
    uint8_t buf[8];
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 2u) == 0u);
    for (size_t i = 0; i < sizeof(buf); ++i) CHECK(buf[i] == 0xAAu);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 4u);
    CHECK(memcmp(buf, "abcd", 4u) == 0 && buf[4] == 0u);
    check_clean();

    // Multi-byte scalar at the cap boundary is never split or partially copied.
    mock_begin();
    static const uint8_t emoji[] = "\xF0\x9F\x98\x80";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, emoji, 4u));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 4u);
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 3u) == 0u);
    for (size_t i = 0; i < sizeof(buf); ++i) CHECK(buf[i] == 0xAAu);
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, 4u) == 4u);
    CHECK(memcmp(buf, emoji, 4u) == 0 && buf[4] == 0xAAu);
    check_clean();
}

static void test_busy_retries(void) {
    // Write succeeds on the last (8th) OpenClipboard attempt.
    mock_begin();
    static const uint8_t text[] = "busy";
    mock_open_fail_count = CLIPBOARD_OPEN_ATTEMPTS - 1u;
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, 4u));
    CHECK(mock_open_calls == CLIPBOARD_OPEN_ATTEMPTS);
    CHECK(mock_sleep_calls == CLIPBOARD_OPEN_ATTEMPTS - 1u);
    CHECK(mock_sleep_ms == (unsigned long long)(CLIPBOARD_OPEN_ATTEMPTS - 1u) * CLIPBOARD_OPEN_RETRY_MS);
    CHECK(mock_close_calls == 1u);
    CHECK(mock_clip_handle && mock_clip_open == false);
    uint8_t buf[8];
    mock_open_fail_count = 0;
    mock_open_calls = 0;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 4u);
    CHECK(memcmp(buf, "busy", 4u) == 0);
    check_clean();

    // Write fails: all attempts exhausted, new block freed, clipboard untouched.
    mock_begin();
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, 4u));
    mock_open_fail_count = 1000000u;
    mock_open_calls = 0;
    mock_sleep_calls = 0;
    mock_sleep_ms = 0;
    mock_close_calls = 0;
    static const uint8_t other[] = "other";
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, other, 5u));
    CHECK(mock_open_calls == CLIPBOARD_OPEN_ATTEMPTS);
    CHECK(mock_sleep_calls == CLIPBOARD_OPEN_ATTEMPTS - 1u);
    CHECK(mock_sleep_ms == (unsigned long long)(CLIPBOARD_OPEN_ATTEMPTS - 1u) * CLIPBOARD_OPEN_RETRY_MS);
    CHECK(mock_close_calls == 0u);
    CHECK(mock_live_blocks == 1);
    check_clean();
    mock_open_fail_count = 0;
    mock_open_calls = 0;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 4u);
    CHECK(memcmp(buf, "busy", 4u) == 0);
    check_clean();

    // Read succeeds on the last attempt.
    mock_begin();
    CHECK(mock_put_wchars(L"ok", 3u) != NULL);
    mock_open_fail_count = CLIPBOARD_OPEN_ATTEMPTS - 1u;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 2u);
    CHECK(memcmp(buf, "ok", 2u) == 0 && buf[2] == 0u);
    CHECK(mock_open_calls == CLIPBOARD_OPEN_ATTEMPTS);
    CHECK(mock_sleep_calls == CLIPBOARD_OPEN_ATTEMPTS - 1u);
    CHECK(mock_close_calls == 1u);
    check_clean();

    // Read fails: all attempts exhausted, no CloseClipboard on an unopened clipboard.
    mock_begin();
    CHECK(mock_put_wchars(L"ok", 3u) != NULL);
    mock_open_fail_count = 1000000u;
    memset(buf, 0xAA, sizeof(buf));
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 0u);
    CHECK(mock_open_calls == CLIPBOARD_OPEN_ATTEMPTS);
    CHECK(mock_sleep_calls == CLIPBOARD_OPEN_ATTEMPTS - 1u);
    CHECK(mock_close_calls == 0u && mock_clip_open == false);
    CHECK(buf[0] == 0xAAu);
    check_clean();

    // One busy retry then success.
    mock_begin();
    CHECK(mock_put_wchars(L"ok", 3u) != NULL);
    mock_open_fail_count = 1u;
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, NULL, 0u) == 2u);
    CHECK(mock_open_calls == 2u && mock_sleep_calls == 1u && mock_sleep_ms == 1u);
    check_clean();
}

static void test_write_failure_cleanup(void) {
    mock_begin();
    static const uint8_t text[] = "new text";
    const uint64_t len = 8u;

    // GlobalAlloc failure.
    mock_alloc_fail = true;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);
    mock_alloc_fail = false;
    check_clean();

    // GlobalLock failure frees the block and never opens the clipboard.
    mock_begin();
    mock_lock_fail = true;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);
    mock_lock_fail = false;
    check_clean();

    // MultiByteToWideChar sizing failure.
    mock_begin();
    mock_mb_all_fail = true;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);
    mock_mb_all_fail = false;
    check_clean();

    // MultiByteToWideChar write failure: unlock + free, no open.
    mock_begin();
    mock_mb_fail_on = mock_mb_calls + 2u;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_open_calls == 0u && mock_live_blocks == 0);
    mock_mb_fail_on = 0;
    check_clean();

    // EmptyClipboard failure: new block freed, old clipboard text preserved.
    mock_begin();
    static const uint8_t old[] = "old";
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, old, 3u));
    mock_empty_fail = true;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_close_calls == 2u && mock_clip_open == false); // setup write + failed write
    CHECK(mock_live_blocks == 1);
    mock_empty_fail = false;
    uint8_t buf[16];
    CHECK(ui_win_clipboard_get_utf8_hwnd(kOwner, buf, sizeof(buf)) == 3u);
    CHECK(memcmp(buf, "old", 3u) == 0);
    check_clean();

    // SetClipboardData failure: EmptyClipboard cleared old text, new block freed once.
    mock_begin();
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, old, 3u));
    mock_set_fail = true;
    CHECK(!ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_close_calls == 2u && mock_clip_open == false); // setup write + failed write
    CHECK(mock_clip_handle == NULL && mock_live_blocks == 0);
    mock_set_fail = false;
    check_clean();

    // Success transfers ownership of exactly one block to the clipboard.
    mock_begin();
    CHECK(ui_win_clipboard_set_utf8_hwnd(kOwner, text, len));
    CHECK(mock_clip_handle != NULL && mock_live_blocks == 1);
    CHECK(mock_find(mock_clip_handle)->locks == 0u);
    CHECK(mock_close_calls == 1u);
    check_clean();
}

int main(void) {
    test_ascii_roundtrip();
    test_unicode_roundtrip();
    test_large_unicode_roundtrip();
    test_empty_text();
    test_rejected_inputs();
    test_read_edges();
    test_oversized_read_and_grow();
    test_busy_retries();
    test_write_failure_cleanup();

    CHECK(CLIPBOARD_OPEN_ATTEMPTS == 8u);
    CHECK(CLIPBOARD_OPEN_RETRY_MS == 1u);

    printf("clipboard mock tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
