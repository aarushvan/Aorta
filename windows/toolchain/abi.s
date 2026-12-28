# MSVC symbols that Blood's objects reference, mapped to the MinGW runtime.
.data
.globl _fltused
_fltused: .long 0x9875
.text
.globl __chkstk
__chkstk: jmp ___chkstk_ms
