// clang -std=c23 -Wall -Wextra -Werror pkg/ui/mac/wheel_mock_tests.c -o /tmp/wheel_mac_tests
#include "wheel_mac.h"
#include <stdio.h>

static int checks;
#define CHECK(expr) do { \
    ++checks; \
    if (!(expr)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #expr); return 1; } \
} while (0)

// Mirror HostEvent.input and surface_wheel_delta for a row height of 20.
static double viewport(double delta, bool precise, double zoom) {
    uint32_t mods = ui_mac_wheel_mods(0, 0, 0, precise);
    int32_t wire = ui_mac_wheel_delta(delta, precise, 1.0 / zoom);
    double points = -(double)wire / ((mods & UI_WHEEL_DETENT) ? 360.0 : 16.0);
    return (mods & UI_WHEEL_PRECISE) ? points : points * 3.0 * 20.0;
}

int main(void) {
    uint32_t keys = UI_MOD_SHIFT | UI_MOD_OPT;
    CHECK(ui_mac_wheel_mods(keys, 0, 0, false) == (keys | UI_WHEEL_DETENT));
    CHECK(ui_mac_wheel_delta(1, false, 1) == 360);
    CHECK(viewport(1, false, 1) == -60);
    CHECK(viewport(-1, false, 1) == 60);
    CHECK(viewport(0.25, false, 2) == -15);
    CHECK(viewport(-1.0 / 120, false, 1) == 0.5);
    CHECK(viewport(2, false, 0.75) == -120);

    CHECK(ui_mac_wheel_mods(0, 0, 0, true) == UI_WHEEL_PRECISE);
    CHECK(ui_mac_wheel_delta(-0.0625, true, 1) == -1);
    CHECK(viewport(-3.125, true, 1) == 3.125);
    CHECK(viewport(5, true, 1.25) == -4);
    CHECK(viewport(-4, true, 2) == 2);
    CHECK(viewport(0, true, 1) == 0);
    for (uint32_t phase = UI_WHEEL_PHASE_NONE; phase <= UI_WHEEL_PHASE_CANCELLED; ++phase) {
        uint32_t m = ui_mac_wheel_mods(keys, phase, UI_WHEEL_PHASE_ENDED, true);
        CHECK(((m & UI_WHEEL_PHASE_MASK) >> UI_WHEEL_PHASE_SHIFT) == phase);
        CHECK(((m & UI_WHEEL_MOMENTUM_MASK) >> UI_WHEEL_MOMENTUM_SHIFT) == UI_WHEEL_PHASE_ENDED);
        CHECK((m & ~(UI_WHEEL_PHASE_MASK | UI_WHEEL_MOMENTUM_MASK)) == (keys | UI_WHEEL_PRECISE));
    }
    CHECK(ui_mac_wheel_delta(NAN, true, 1) == 0);
    CHECK(ui_mac_wheel_delta(INFINITY, false, 1) == 0);
    CHECK(ui_mac_wheel_delta(1, true, NAN) == 0);
    CHECK(ui_mac_wheel_delta(1, true, INFINITY) == 0);
    CHECK(ui_mac_wheel_delta(1, true, -INFINITY) == 0);
    CHECK(ui_mac_wheel_delta(1e14, true, 1) == INT32_MAX);
    CHECK(ui_mac_wheel_delta(-1e14, false, 1) == INT32_MIN);
    CHECK(ui_mac_wheel_delta(1e200, true, 1e200) == INT32_MAX);
    CHECK(ui_mac_wheel_delta(-1e200, true, 1e200) == INT32_MIN);
    CHECK(ui_mac_wheel_delta(0.0, true, 1e308) == 0);
    CHECK(ui_mac_wheel_delta(1e-308, true, 1e308) == 16);
    // Out-of-range phase/momentum values must not bleed into neighboring flag bits.
    uint32_t clamped = ui_mac_wheel_mods(keys, 0xFFu, 0xFFu, false);
    CHECK((clamped & UI_WHEEL_PRECISE) == 0u);
    CHECK((clamped & UI_WHEEL_DETENT) == UI_WHEEL_DETENT);
    CHECK(((clamped & UI_WHEEL_PHASE_MASK) >> UI_WHEEL_PHASE_SHIFT) == 0x7u);
    CHECK(((clamped & UI_WHEEL_MOMENTUM_MASK) >> UI_WHEEL_MOMENTUM_SHIFT) == 0x7u);
    printf("wheel_mock_tests: %d checks passed\n", checks);
    return 0;
}
