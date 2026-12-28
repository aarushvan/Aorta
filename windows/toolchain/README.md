# Windows toolchain bootstrap

Tests and builds Aorta on Windows x64 without the Windows SDK or Visual
Studio. These files are build tooling only. Aorta itself is written in Blood,
and none of this code is linked into it except the two symbols in `abi.s`.

## Prerequisites

Install or extract these yourself. The script downloads nothing.

| Tool | Tested version | Expected path |
| --- | --- | --- |
| Blood | 0.0.23 (`5451f8f8`, store `ce5d0f30`) | `<BloodHome>\bin\blood.exe`, with `share\blood` beside `bin` |
| llvm-mingw | `20261215-ucrt-x86_64` (clang 23.1.8) | `<LlvmHome>\bin\clang.exe` |
| Go | 1.27.5 | `go` on PATH, or pass `-Go` |

Keep each distribution's own layout: extract the whole archive, not only `bin`.

SHA-256 of the archives used for testing:

- `blood-0.0.23-windows-x86_64.zip`:
  `5db3eb5c56217271f373b0000e5e6f8943a2eb22bf043af9d9da8aa95a2869dc`
- `llvm-mingw-20261215-ucrt-x86_64.zip`:
  `3a8a99a53ba23f48e8f9c41214e3170a97aeb1b0b7d9dd2eb4e2c514669a2797`

The script checks the reported Blood and clang versions, not archive hashes. A
different version stops the build unless you pass `-AllowUnpinned`.

## Run

From any directory, in Windows PowerShell 5.1:

```powershell
$env:AORTA_BLOOD_HOME = 'C:\tools\blood-0.0.23'
$env:AORTA_LLVM_HOME = 'C:\tools\llvm-mingw-20261215-ucrt-x86_64'
powershell -ExecutionPolicy Bypass -File C:\src\Aorta\windows\toolchain\Bootstrap.ps1
```

You can pass `-BloodHome` and `-LlvmHome` instead of setting the variables.
Paths may contain spaces.

| Option | Effect |
| --- | --- |
| `-Test all` | Default. Runs native tests, then VM tests, before building. |
| `-Test native`, `vm` or `none` | Runs one engine, or only builds. |
| `-Output PATH` | Executable to write. Default `.blood/aorta.exe`. Relative paths start at the repository root. |
| `-AdapterOnly` | Builds the link adapter and stops. |

Any test failure stops the script before the build. The VM refuses tests that
need native code, and only that refusal is allowed. Other refusals stop the
script, including tests that do not compile.

Blood 0.0.23 moved its default workspace and object cache outside the checkout
(`%LOCALAPPDATA%\blood\cache` on Windows; override with `BLOOD_CACHE_DIR`).
`tools\hb.ps1` still passes `--db .blood\db\<lane>` for the per-lane compiler
database and keeps its lane workspace view under `.blood\ws\<lane>`. When moving an
existing checkout from Blood 0.0.19 to 0.0.23, delete the old `.blood\db\<lane>`
directories once if the compiler reports retired cache/K2 definitions.

Generated files go in the Git-ignored `.blood` directory. The script does not
change PATH, and it restores the environment variables it sets.

To call Blood directly after `-AdapterOnly`, run this from the repository root:

```powershell
$env:BLOOD_CC = (Resolve-Path .blood\toolchain\link.exe).Path
& "$env:AORTA_BLOOD_HOME\bin\blood.exe" build aorta.main --dev --db .blood\db\main -o .blood/aorta.exe
```

Run the script again if you move the repository or llvm-mingw, because the
adapter stores the absolute path of clang.

## How it works

Blood asks its C compiler, named by `BLOOD_CC`, to compile and link for
`x86_64-pc-windows-msvc`.

- `link.go` passes compile calls to clang unchanged. It rewrites link calls for
  the MinGW runtime and adds `user32`, `gdi32` and `comdlg32`. It stops on any
  link flag it does not recognize.
- `abi.s` supplies `_fltused` and `__chkstk`, which Blood's objects expect from
  the MSVC runtime.
- `Bootstrap.ps1` builds both, then runs Blood with a clean set of `BLOOD_*`
  variables.

## Limits

- Tested only with `--dev` executables and Blood's native test runner. Release,
  shared library and sanitizer builds are untested.
- No PDB file is produced.
- The executable is unsigned and imports the Universal C Runtime, which is part
  of Windows 10 and later.
- With the tested tools, the same source and output file name give the same
  SHA-256, even in different directories. The script prints it. Changing the
  file name, including its letter case, changes the hash.
