// Win32 clipboard UTF-8 <-> UTF-16 (CF_UNICODETEXT) core.
// Included by shell_win.c (public ui_win_clipboard_* wrappers only borrow the shell) and by
// clipboard_mock_tests.c, which maps the Win32 clipboard/memory calls below to an in-memory mock.
#pragma once
#include <windows.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "../ui_ime.h"

// Another process may briefly hold the clipboard open; retry a bounded number
// of times with a short yield instead of failing the read/write immediately.
#ifndef CLIPBOARD_OPEN_ATTEMPTS
#define CLIPBOARD_OPEN_ATTEMPTS 8u
#endif
#ifndef CLIPBOARD_OPEN_RETRY_MS
#define CLIPBOARD_OPEN_RETRY_MS 1u
#endif

static inline bool ui_win_clipboard_open_retry(HWND owner) {
    for (unsigned attempt = 0u; attempt < CLIPBOARD_OPEN_ATTEMPTS; ++attempt) {
        if (OpenClipboard(owner)) return true;
        if (attempt + 1u < CLIPBOARD_OPEN_ATTEMPTS) Sleep(CLIPBOARD_OPEN_RETRY_MS);
    }
    return false;
}

static inline bool ui_win_clipboard_set_utf8_hwnd(HWND owner, const uint8_t *utf8, uint64_t len) {
    if (!owner) return false;
    if (!utf8 && len > 0uLL) return false;
    if (len > (uint64_t)INT32_MAX) return false;
    // CF_UNICODETEXT is NUL-terminated, so an embedded NUL would silently cut
    // the text short when any consumer reads it back. Reject it up front.
    if (len > 0uLL && memchr(utf8, 0, (size_t)len) != NULL) return false;
    // Reject malformed or truncated UTF-8 instead of silently truncating the
    // clipboard to its valid prefix and losing the tail.
    if (len > 0uLL && ui_utf8_clamp(utf8, (size_t)len, (size_t)len) != (size_t)len) return false;
    int wlen = len > 0uLL ? MultiByteToWideChar(CP_UTF8, 0u, (const char *)utf8, (int)len, NULL, 0) : 0;
    if (len > 0uLL && wlen <= 0) return false;
    if ((size_t)wlen >= SIZE_MAX / sizeof(wchar_t)) return false;

    HGLOBAL hmem = GlobalAlloc(GMEM_MOVEABLE, ((size_t)wlen + 1u) * sizeof(wchar_t));
    if (!hmem) return false;
    wchar_t *dst = (wchar_t *)GlobalLock(hmem);
    if (!dst) {
        GlobalFree(hmem);
        return false;
    }
    if (wlen > 0) {
        int written = MultiByteToWideChar(CP_UTF8, 0u, (const char *)utf8, (int)len, dst, wlen);
        if (written != wlen) {
            GlobalUnlock(hmem);
            GlobalFree(hmem);
            return false;
        }
        dst[written] = L'\0';
    } else {
        dst[0] = L'\0';
    }
    GlobalUnlock(hmem);

    if (!ui_win_clipboard_open_retry(owner)) {
        GlobalFree(hmem);
        return false;
    }
    bool ok = false;
    if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, hmem) != NULL) {
        ok = true; // OS owns hmem now
    } else {
        GlobalFree(hmem);
    }
    CloseClipboard();
    return ok;
}

static inline uint64_t ui_win_clipboard_get_utf8_hwnd(HWND owner, uint8_t *out, uint64_t out_cap) {
    if (!owner) return 0uLL;
    if (!ui_win_clipboard_open_retry(owner)) return 0uLL;
    uint64_t result = 0uLL;
    HANDLE hdata = GetClipboardData(CF_UNICODETEXT);
    if (hdata) {
        SIZE_T gbytes = GlobalSize(hdata);
        size_t max_wchars = (size_t)(gbytes / sizeof(wchar_t));
        const wchar_t *src = max_wchars > 0u ? (const wchar_t *)GlobalLock(hdata) : NULL;
        if (src) {
            size_t wlen = wcsnlen(src, max_wchars);
            if (wlen > 0u && wlen <= (size_t)INT32_MAX) {
                int need = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, src, (int)wlen, NULL, 0, NULL, NULL);
                if (need > 0) {
                    if (!out || out_cap == 0uLL) {
                        result = (uint64_t)need;
                    } else if ((uint64_t)need <= out_cap) {
                        int got = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, src, (int)wlen, (char *)out, need, NULL, NULL);
                        if (got == need) {
                            result = (uint64_t)got;
                            if (result < out_cap) out[result] = 0u;
                        }
                    }
                    // If need > out_cap return 0 instead of a truncated prefix:
                    // callers size then read, and a clipboard that grew between
                    // those calls must not look like a complete n-byte read.
                }
            }
            GlobalUnlock(hdata);
        }
    }
    CloseClipboard();
    return result;
}
