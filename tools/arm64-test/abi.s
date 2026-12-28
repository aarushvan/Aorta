# MSVC symbol that Blood's ARM64 objects reference, mapped to the MinGW runtime.
# The x64 __chkstk bridge is not needed on AArch64.
.data
.globl _fltused
_fltused: .long 0x9875
