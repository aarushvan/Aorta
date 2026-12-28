// Standalone headless tests for pkg/ui/win/wheel_win.h wheel normalization.
// No window, SPI query, or OS setting access: pure arithmetic only.
// Build (clang):
//   clang -std=c23 -Wall -Wextra -Wshadow -Werror -I pkg/ui/win \
//         pkg/ui/win/wheel_mock_tests.c -o .blood/wheel_mock_tests.exe
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include "wheel_win.h"

static int g_failures;
static int g_checks;

#define CHECK(cond) do { \
    ++g_checks; \
    if (!(cond)) { \
        ++g_failures; \
        printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    } \
} while (0)

static bool near(double a, double b) {
    return fabs(a - b) < 1e-9;
}

// Mirrors shell clamp_fp16 + HostEvent.input + app non-precise 3-line multiplier for the
// editor's pixels-per-row, returning scrolled rows (viewport-offset sign).
static double scrolled_rows(UiWinWheelNorm n, double row_h) {
    if (n.page) return n.content; // page handled by app viewport height, sign only
    double scale = n.precise ? 16.0 : 360.0;
    int32_t wire = (int32_t)llround(n.content * scale);
    double dy = -(double)wire / scale;
    double k = n.precise ? 1.0 : row_h * 3.0;
    return (dy * k) / row_h;
}

int main(void) {
    // Default 3 lines: one notch is exactly three rows, not 72.
    UiWinWheelNorm a = ui_win_wheel_normalize(120, 3u, false);
    CHECK(near(a.content, 1.0) && !a.page && !a.precise);
    CHECK(near(scrolled_rows(a, 16.0), -3.0));
    UiWinWheelNorm b = ui_win_wheel_normalize(-120, 3u, false);
    CHECK(near(b.content, -1.0) && near(scrolled_rows(b, 16.0), 3.0));

    // SPI_GETWHEELSCROLLLINES values scale rows per detent.
    CHECK(near(scrolled_rows(ui_win_wheel_normalize(120, 1u, false), 16.0), -1.0));
    CHECK(near(scrolled_rows(ui_win_wheel_normalize(120, 6u, false), 16.0), -6.0));
    CHECK(near(scrolled_rows(ui_win_wheel_normalize(-120, 5u, false), 16.0), 5.0));

    // Failed SPI query falls back to 3 lines.
    CHECK(ui_win_wheel_lines(false, 9u) == 3u);
    CHECK(ui_win_wheel_lines(true, 9u) == 9u);
    CHECK(near(scrolled_rows(ui_win_wheel_normalize(120, ui_win_wheel_lines(false, 0u), false), 16.0), -3.0));

    // Zero disables scrolling. WHEEL_PAGESCROLL preserves direction.
    UiWinWheelNorm p0 = ui_win_wheel_normalize(120, 0u, false);
    CHECK(!p0.page && near(p0.content, 0.0) && !p0.precise);
    UiWinWheelNorm p1 = ui_win_wheel_normalize(-120, UI_WIN_WHEEL_PAGESCROLL, false);
    CHECK(p1.page && near(p1.content, -1.0) && !p1.precise);

    // Fractional high-resolution wheel/touchpad deltas keep their non-precise fraction.
    UiWinWheelNorm f = ui_win_wheel_normalize(30, 3u, false);
    CHECK(near(f.content, 0.25) && !f.precise && !f.page);
    CHECK(near(scrolled_rows(f, 16.0), -0.75));
    CHECK(near(scrolled_rows(ui_win_wheel_normalize(1, 1u, false), 16.0), -1.0 / 120.0));
    double sum = 0.0;
    for (int i = 0; i < 4; ++i) sum += ui_win_wheel_normalize(30, 3u, false).content;
    CHECK(near(sum, 1.0));
    UiWinWheelNorm f1 = ui_win_wheel_normalize(60, 1u, false);
    CHECK(near(f1.content, 1.0 / 6.0) && !f1.precise);
    CHECK(near(ui_win_wheel_normalize(1, 3u, false).content, 1.0 / 120.0));

    // Pixel-precise device stays unscaled and marked precise.
    UiWinWheelNorm px = ui_win_wheel_normalize(30, 3u, true);
    CHECK(near(px.content, 30.0) && px.precise && !px.page);
    UiWinWheelNorm pxp = ui_win_wheel_normalize(120, 0u, true);
    CHECK(near(pxp.content, 120.0) && pxp.precise && !pxp.page);

    // Zero delta never moves and never becomes a page.
    UiWinWheelNorm z = ui_win_wheel_normalize(0, 0u, false);
    CHECK(near(z.content, 0.0) && !z.page && !z.precise);

    // Horizontal wheel passes -delta for right-positive viewport scroll; normalization is linear.
    UiWinWheelNorm h = ui_win_wheel_normalize(-120, 3u, false);
    CHECK(near(h.content, -1.0) && !h.page);

    if (g_failures != 0) {
        printf("wheel_mock_tests: %d/%d failed\n", g_failures, g_checks);
        return 1;
    }
    printf("wheel_mock_tests: %d checks passed\n", g_checks);
    return 0;
}
