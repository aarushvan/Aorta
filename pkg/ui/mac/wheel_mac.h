// AppKit scrollingDelta{X,Y} already include the user's natural-scroll setting.
// HostEvent.input changes content motion to viewport motion exactly once.
#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include "../ui_host_abi.h"

static inline uint32_t ui_mac_wheel_mods(uint32_t keys, uint32_t phase, uint32_t momentum, bool precise) {
    return keys | ((phase << UI_WHEEL_PHASE_SHIFT) & UI_WHEEL_PHASE_MASK)
        | ((momentum << UI_WHEEL_MOMENTUM_SHIFT) & UI_WHEEL_MOMENTUM_MASK)
        | (precise ? UI_WHEEL_PRECISE : UI_WHEEL_DETENT);
}

static inline int32_t ui_mac_wheel_delta(double delta, bool precise, double inv_ui) {
    // Trackpad points follow the pointer's logical scale (independent of Retina).
    // A wheel step is one default three-row notch. Keep fractional steps intact.
    if (!isfinite(delta) || !isfinite(inv_ui)) return 0;
    double wire = precise ? (delta * inv_ui) * 16.0 : delta * 360.0;
    if (wire >= (double)INT32_MAX) return INT32_MAX;
    if (wire <= (double)INT32_MIN) return INT32_MIN;
    return (int32_t)lround(wire);
}
