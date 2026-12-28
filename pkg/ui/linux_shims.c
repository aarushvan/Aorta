// Minimal Linux shims for Aorta window-control ABI symbols not yet exported by
// upstream anomalyco/blood v0.0.23's pkg/ui/linux/shell_linux.c.
#include <stdint.h>

uint64_t blood_ui_minimize(uint64_t host) {
    (void)host;
    return 0;
}

uint64_t blood_ui_toggle_maximize(uint64_t host) {
    (void)host;
    return 0;
}
