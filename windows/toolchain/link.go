// Command link is the BLOOD_CC adapter for building Aorta with llvm-mingw.
//
// Blood compiles and links for x86_64-pc-windows-msvc, which normally needs the
// Windows SDK and MSVC runtime. Compile and query calls pass through to clang
// unchanged. Link calls are rewritten for the MinGW runtime, with abi.o
// supplying the two MSVC symbols that Blood's objects expect.
//
// Bootstrap.ps1 places two files next to the built executable: abi.o and
// clang.path, which holds the absolute path of clang.exe.
package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

const (
	msvcTarget  = "--target=x86_64-pc-windows-msvc"
	mingwTarget = "--target=x86_64-w64-windows-gnu"
	stackFlag   = "-Wl,/STACK:"
)

// MSVC-only link flags with no MinGW equivalent that Aorta needs.
var dropped = []string{
	"-fms-runtime-lib=dll", "-fuse-ld=lld",
	"-Wl,/NODEFAULTLIB:libcmt", "-Wl,/OPT:NOREF", "-Wl,/INCREMENTAL:NO",
	"-Wl,/DEBUG", "-Wl,/DEBUG:NONE", "-Wl,/pdbaltpath:%_PDB%", "-Wl,/MANIFEST:NO",
	// clang's MinGW driver adds its own C runtime and kernel32.
	"-lkernel32", "-llegacy_stdio_definitions", "-lmsvcrt", "-lucrt", "-lvcruntime",
}

// Libraries linked even when Blood does not ask for them.
var windowLibs = []string{"-luser32", "-lgdi32", "-lcomdlg32"}

// compileArgs retargets C sources, such as Blood's UI host, to the MinGW headers.
// Blood's own LLVM IR keeps the MSVC target it was generated for.
func compileArgs(args []string, include string) []string {
	if !strings.HasSuffix(args[len(args)-1], ".c") {
		return args
	}
	// MinGW hides Windows 10 APIs such as per-monitor DPI by default.
	out := []string{"-I" + include, "-D_WIN32_WINNT=0x0A00", "-DWINVER=0x0A00", "-DNTDDI_VERSION=0x0A00000C"}
	for _, a := range args {
		switch a {
		case msvcTarget:
			out = append(out, mingwTarget)
		case "-fms-runtime-lib=dll":
		default:
			out = append(out, a)
		}
	}
	return out
}

func contains(list []string, s string) bool {
	for _, item := range list {
		if item == s {
			return true
		}
	}
	return false
}

// translate returns the clang arguments for one call. A link flag it does not
// know is an error, because dropping it could produce a wrong executable.
func translate(args []string, abi string) ([]string, error) {
	if len(args) == 0 {
		return args, nil
	}
	if !strings.HasPrefix(args[0], "@") {
		return compileArgs(args, filepath.Join(filepath.Dir(abi), "include")), nil
	}
	if !contains(args, msvcTarget) {
		return nil, errors.New("unsupported link target, expected " + msvcTarget)
	}
	out := []string{args[0], abi, mingwTarget}
	var libs []string
	hasOutput := false
	for i := 1; i < len(args); i++ {
		a := args[i]
		switch {
		case a == "-o" && i+1 < len(args):
			i++
			out = append(out, "-o", args[i])
			hasOutput = true
		case a == "-Xlinker" && i+1 < len(args) && strings.HasPrefix(args[i+1], "/PDB:"):
			i++
		case a == "-Wl,/Brepro":
			out = append(out, "-Wl,--no-insert-timestamp")
		// Release link optimization: MSVC's /OPT:REF enables section GC and
		// /OPT:SAFEICF enables safe identical COMDAT folding. Map both to
		// their lld equivalents instead of dropping them.
		case a == "-Wl,/OPT:REF":
			out = append(out, "-Wl,--gc-sections")
		case a == "-Wl,/OPT:SAFEICF":
			out = append(out, "-Wl,--icf=safe")
		case strings.HasPrefix(a, stackFlag):
			out = append(out, "-Wl,--stack,"+strings.TrimPrefix(a, stackFlag))
		case a == msvcTarget || contains(dropped, a):
		case strings.HasPrefix(a, "-l"):
			libs = append(libs, a)
		default:
			return nil, fmt.Errorf("unsupported link flag %q", a)
		}
	}
	if !hasOutput {
		return nil, errors.New("link call has no -o")
	}
	for _, lib := range windowLibs {
		if !contains(libs, lib) {
			libs = append(libs, lib)
		}
	}
	return append(out, libs...), nil
}

func run() (int, error) {
	self, err := os.Executable()
	if err != nil {
		return 1, err
	}
	dir := filepath.Dir(self)
	clang, err := os.ReadFile(filepath.Join(dir, "clang.path"))
	if err != nil {
		return 1, fmt.Errorf("%w (run Bootstrap.ps1 again)", err)
	}
	args, err := translate(os.Args[1:], filepath.Join(dir, "abi.o"))
	if err != nil {
		return 1, err
	}
	cmd := exec.Command(strings.TrimSpace(string(clang)), args...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	err = cmd.Run()
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		return exit.ExitCode(), nil
	}
	if err != nil {
		return 1, err
	}
	return 0, nil
}

func main() {
	code, err := run()
	if err != nil {
		fmt.Fprintln(os.Stderr, "aorta link adapter:", err)
	}
	os.Exit(code)
}
