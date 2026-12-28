// Tiny program for the lldb-dap demo (mods/dap/lldb_demo.blood).
// Breakpoint goes on line 4; x is already 41 there, step over computes y = 42.
int main(void) {
    int x = 41;
    int y = x + 1;
    if (y == 42) {
        return 0;
    }
    return 1;
}
