// Pure Windows wheel normalization shared by pkg/ui/win/shell_win.c and headless tests.
// Win32 WM_MOUSEWHEEL/WM_MOUSEHWHEEL report WHEEL_DELTA (120) units per detent, split into
// fractional deltas by high-resolution wheels and precision touchpads. The UI wire instead
// carries content-motion deltas in 1/16 pt, and the app's non-precise wheel path treats one
// unit as three lines (its default Windows wheel notch). Normalize here so one notch follows
// SPI_GETWHEELSCROLLLINES instead of leaking a 24-point delta into the 3-line app multiplier.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define UI_WIN_WHEEL_DELTA        120
#define UI_WIN_WHEEL_DEFAULT_LINES 3u
#define UI_WIN_WHEEL_PAGESCROLL   0xFFFFFFFFu

// `content` is signed content-motion points passed through clamp_fp16 (1/16 pt wire):
// non-precise: 1.0 == one default 3-line notch; fractional hardware keeps its fraction.
// precise: pixel touchpad/device delta, passed through unscaled.
// `page`: one-screen page scroll request (content is +/-1.0 for direction only).
typedef struct UiWinWheelNorm {
    double content;
    bool   page;
    bool   precise;
} UiWinWheelNorm;

// SPI_GETWHEELSCROLLLINES with a safe default when the query fails. Zero disables wheel scrolling.
static inline uint32_t ui_win_wheel_lines(bool ok, uint32_t lines) {
    return ok ? lines : UI_WIN_WHEEL_DEFAULT_LINES;
}

static inline UiWinWheelNorm ui_win_wheel_normalize(int32_t delta, uint32_t lines, bool precise) {
    UiWinWheelNorm out = { .content = 0.0, .page = false, .precise = precise };
    if (delta == 0) return out;
    if (precise) {
        // Pixel-precise devices (e.g. a real pixel touchpad/pan stream) already carry points.
        out.content = (double)delta;
        return out;
    }
    if (lines == 0u) return out;
    if (lines == UI_WIN_WHEEL_PAGESCROLL) {
        out.page = true;
        out.content = (double)delta / UI_WIN_WHEEL_DELTA;
        return out;
    }
    double notches = (double)delta / (double)UI_WIN_WHEEL_DELTA;
    // The app multiplies non-precise deltas by three lines; scale by lines/3 so a detent
    // moves exactly `lines` rows.
    out.content = notches * ((double)lines / 3.0);
    return out;
}
