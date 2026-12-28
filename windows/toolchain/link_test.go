package main

import (
	"slices"
	"strings"
	"testing"
)

func TestTranslateOptFlags(t *testing.T) {
	const abi = `C:\toolchain\abi.o`

	tests := []struct {
		name    string
		args    []string
		want    []string
		wantErr string
	}{
		{
			name: "OPT:REF converts to --gc-sections",
			args: []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:REF"},
			want: []string{
				"@objs.rsp", abi, mingwTarget,
				"-o", "app.exe",
				"-Wl,--gc-sections",
				"-luser32", "-lgdi32", "-lcomdlg32",
			},
		},
		{
			name: "OPT:SAFEICF converts to --icf=safe",
			args: []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:SAFEICF"},
			want: []string{
				"@objs.rsp", abi, mingwTarget,
				"-o", "app.exe",
				"-Wl,--icf=safe",
				"-luser32", "-lgdi32", "-lcomdlg32",
			},
		},
		{
			name: "OPT:REF and OPT:SAFEICF together",
			args: []string{"@objs.rsp", msvcTarget, "-Wl,/OPT:REF", "-Wl,/OPT:SAFEICF", "-o", "app.exe"},
			want: []string{
				"@objs.rsp", abi, mingwTarget,
				"-Wl,--gc-sections",
				"-Wl,--icf=safe",
				"-o", "app.exe",
				"-luser32", "-lgdi32", "-lcomdlg32",
			},
		},
		{
			name: "OPT:NOREF remains dropped",
			args: []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:NOREF"},
			want: []string{
				"@objs.rsp", abi, mingwTarget,
				"-o", "app.exe",
				"-luser32", "-lgdi32", "-lcomdlg32",
			},
		},
		{
			name:    "unsupported OPT:ICF",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:ICF"},
			wantErr: `unsupported link flag "-Wl,/OPT:ICF"`,
		},
		{
			name:    "unsupported OPT:NOICF",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:NOICF"},
			wantErr: `unsupported link flag "-Wl,/OPT:NOICF"`,
		},
		{
			name:    "unsupported OPT:REF suffix",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/OPT:REF,ICF"},
			wantErr: `unsupported link flag "-Wl,/OPT:REF,ICF"`,
		},
		{
			name:    "unsupported lowercase OPT:REF",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/opt:ref"},
			wantErr: `unsupported link flag "-Wl,/opt:ref"`,
		},
		{
			name:    "unsupported unknown linker flag",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "-Wl,/UNKNOWN"},
			wantErr: `unsupported link flag "-Wl,/UNKNOWN"`,
		},
		{
			name:    "unsupported driver flag",
			args:    []string{"@objs.rsp", msvcTarget, "-o", "app.exe", "--unknown-flag"},
			wantErr: `unsupported link flag "--unknown-flag"`,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got, err := translate(tc.args, abi)
			if tc.wantErr != "" {
				if err == nil {
					t.Fatalf("translate(%v) error = nil, want error containing %q", tc.args, tc.wantErr)
				}
				if !strings.Contains(err.Error(), tc.wantErr) {
					t.Fatalf("translate(%v) error = %q, want error containing %q", tc.args, err.Error(), tc.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatalf("translate(%v) unexpected error: %v", tc.args, err)
			}
			if !slices.Equal(got, tc.want) {
				t.Fatalf("translate(%v)\n got: %q\nwant: %q", tc.args, got, tc.want)
			}
		})
	}
}
