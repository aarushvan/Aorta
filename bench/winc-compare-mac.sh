#!/usr/bin/env bash
# winc-compare-mac.sh — side-by-side macOS benchmark for Aorta and (optionally) Winc.
#
# Clean-room benchmark harness: no code from either application is embedded or copied.
# It only launches each executable as a black box with an isolated temporary data
# directory and reports wall-clock, memory, and bundle-size numbers as Markdown.
#
# Usage:
#   bench/winc-compare-mac.sh [--aorta <path>] [--winc <path>] [--mb <size>]
#                             [--runs <n>] [--idle <seconds>] [--help]
#
# Defaults:
#   --aorta  .blood/macos-arm64/stage/Aorta.app/Contents/MacOS/aorta  (if it exists),
#            otherwise /Applications/Aorta.app/Contents/MacOS/aorta
#   --winc   (unset; Winc columns are omitted unless --winc is given)
#   --mb     100   size of the synthetic text file opened in the "large file" phase
#   --runs   3     measured repetitions per phase (median is reported)
#   --idle   5     seconds to wait before sampling idle RSS / footprint
#
# Phases (each uses a fresh temp AORTA_DATA_DIR / XDG-style data dir and a fresh process):
#   1. cold-launch  : launch with no file; "launch" ends when the process registers as a
#                     foreground GUI app with WindowServer (lsappinfo), "ready" ends when
#                     RSS stops growing.
#   2. idle         : +<idle> seconds after ready, sample `ps` RSS and `footprint` if available.
#   3. large-file   : launch with the generated file as the first positional argument;
#                     "open" ends when RSS stops growing after launch (file loaded/indexed).
#
# Everything temp lives under one mktemp directory removed on exit; spawned processes are
# terminated (TERM, then KILL) and never touch the user's real Aorta configuration.
#
# Requires macOS utilities: bash 3.2+, ps, stat, du, lsappinfo. Optional: footprint, vmmap.

set -u

SCRIPT_NAME="$(basename "$0")"

usage() {
    sed -n '2,35p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

die() {
    printf '%s: error: %s\n' "$SCRIPT_NAME" "$1" >&2
    exit 2
}

AORTA=""
WINC=""
MB=100
RUNS=3
IDLE=5
SETTLE_MAX=20

while [ "$#" -gt 0 ]; do
    case "$1" in
        --aorta) [ "$#" -ge 2 ] || die "--aorta needs a path"; AORTA="$2"; shift 2 ;;
        --aorta=*) AORTA="${1#--aorta=}"; shift ;;
        --winc) [ "$#" -ge 2 ] || die "--winc needs a path"; WINC="$2"; shift 2 ;;
        --winc=*) WINC="${1#--winc=}"; shift ;;
        --mb) [ "$#" -ge 2 ] || die "--mb needs a number"; MB="$2"; shift 2 ;;
        --mb=*) MB="${1#--mb=}"; shift ;;
        --runs) [ "$#" -ge 2 ] || die "--runs needs a number"; RUNS="$2"; shift 2 ;;
        --runs=*) RUNS="${1#--runs=}"; shift ;;
        --idle) [ "$#" -ge 2 ] || die "--idle needs a number"; IDLE="$2"; shift 2 ;;
        --idle=*) IDLE="${1#--idle=}"; shift ;;
        -h|--help) usage 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

case "$MB" in ''|*[!0-9]*) die "--mb must be a positive integer" ;; esac
case "$RUNS" in ''|*[!0-9]*) die "--runs must be a positive integer" ;; esac
case "$IDLE" in ''|*[!0-9]*) die "--idle must be a non-negative integer" ;; esac
[ "$MB" -ge 1 ] || die "--mb must be at least 1"
[ "$RUNS" -ge 1 ] || die "--runs must be at least 1"

# ---- resolve Aorta default ---------------------------------------------------------------

if [ -z "$AORTA" ]; then
    for candidate in \
        ".blood/macos-arm64/stage/Aorta.app/Contents/MacOS/aorta" \
        "/Applications/Aorta.app/Contents/MacOS/aorta"; do
        if [ -x "$candidate" ]; then AORTA="$candidate"; break; fi
    done
fi

if [ -z "$AORTA" ]; then
    die "no Aorta executable found; pass --aorta <path>"
fi
[ -x "$AORTA" ] || die "Aorta executable not found or not executable: $AORTA"
if [ -n "$WINC" ]; then
    [ -x "$WINC" ] || die "Winc executable not found or not executable: $WINC"
fi

# ---- temp workspace and cleanup ----------------------------------------------------------

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/winc-compare.XXXXXX")" || die "mktemp failed"
LEGACY_PIDS=""

cleanup() {
    # shellcheck disable=SC2086
    for pid in $LEGACY_PIDS; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    sleep 0.1 2>/dev/null || true
    # shellcheck disable=SC2086
    for pid in $LEGACY_PIDS; do
        kill -KILL "$pid" 2>/dev/null || true
    done
    rm -rf "$TMP_ROOT" 2>/dev/null || true
}
trap cleanup EXIT INT TERM HUP

# ---- small helpers -----------------------------------------------------------------------

now_ms() {
    # Millisecond wall clock. perl (always present on macOS) is the fast path; python3 and
    # whole-second date are fallbacks.
    if command -v perl >/dev/null 2>&1; then
        perl -MTime::HiRes=time -e 'printf "%d\n", time()*1000'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import time; print(int(time.time()*1000))'
    else
        printf '%s\n' "$(( $(date +%s) * 1000 ))"
    fi
}

rss_kb() {
    # Resident set size of a pid in KiB, empty when the process is gone.
    ps -o rss= -p "$1" 2>/dev/null | awk 'NR==1 { gsub(/[^0-9]/, "", $0); print $0 }'
}

footprint_mib() {
    # Physical footprint in MiB via `footprint`, empty if unavailable or not permitted.
    command -v footprint >/dev/null 2>&1 || return 0
    local out
    out="$(footprint -p "$1" 2>/dev/null | head -40)" || return 0
    printf '%s\n' "$out" | awk '
        /Footprint:/ {
            for (i = 1; i <= NF; i++) if ($i == "Footprint:") {
                v = $(i+1); u = $(i+2)
                if (u ~ /^KB/) v = v / 1024
                else if (u ~ /^GB/) v = v * 1024
                else if (u ~ /^bytes/) v = v / 1048576
                printf "%.1f\n", v
                exit
            }
        }
    '
}

vmmap_summary_mib() {
    # Fallback physical footprint from `vmmap -summary` if `footprint` gave nothing.
    command -v vmmap >/dev/null 2>&1 || return 0
    vmmap -summary "$1" 2>/dev/null | awk '
        /Physical footprint:/ {
            v = $3; u = $4
            if (u ~ /^K/) v = v / 1024
            else if (u ~ /^G/) v = v * 1024
            else if (u ~ /^bytes/) v = v / 1048576
            printf "%.1f\n", v
            exit
        }
    '
}

is_gui_registered() {
    # A WindowServer/LaunchServices registration looks like: bundleID="..." ... type="Foreground".
    lsappinfo info -pid "$1" 2>/dev/null | grep -q 'bundleID="'
}

# Kill a pid cleanly: TERM, wait up to 2s, then KILL. Never reports failure.
stop_pid() {
    local pid="$1" i=0
    [ -n "$pid" ] || return 0
    kill -0 "$pid" 2>/dev/null || return 0
    kill -TERM "$pid" 2>/dev/null || true
    while [ "$i" -lt 20 ]; do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.1
        i=$((i + 1))
    done
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    return 0
}

# Launch a binary with an isolated data dir; echoes the pid. Extra args follow.
launch_app() {
    local exe="$1" data="$2"; shift 2
    mkdir -p "$data"
    # AORTA_DATA_DIR isolates Aorta's settings/session; Winc (and other Electron-style apps)
    # are also given an isolated HOME/XDG dir so they never touch real user state.
    AORTA_DATA_DIR="$data" \
    XDG_CONFIG_HOME="$data/config" \
    XDG_DATA_HOME="$data/share" \
    XDG_CACHE_HOME="$data/cache" \
    HOME="$data/home" \
    "$exe" "$@" >/dev/null 2>&1 &
    local pid=$!
    LEGACY_PIDS="$LEGACY_PIDS $pid"
    printf '%s\n' "$pid"
}

remove_pid() {
    local target="$1" kept="" pid
    for pid in $LEGACY_PIDS; do
        [ "$pid" = "$target" ] || kept="$kept $pid"
    done
    LEGACY_PIDS="$kept"
}

# Wait until GUI registration (or RSS threshold if the app never registers), return ms.
wait_launch_ms() {
    local pid="$1" t0="$2" deadline_ms="$3"
    local gui="" rss=""
    while :; do
        local t
        t="$(now_ms)"
        if ! kill -0 "$pid" 2>/dev/null; then
            printf 'died\n'
            return 0
        fi
        if [ -z "$gui" ] && is_gui_registered "$pid"; then
            gui="$t"
        fi
        if [ -n "$gui" ]; then
            # Give the window a couple of frames to present, then report launch time.
            printf '%s\n' "$((gui - t0))"
            return 0
        fi
        if [ "$((t - t0))" -ge "$deadline_ms" ]; then
            printf '\n'
            return 0
        fi
        sleep 0.02
    done
}

# Wait until RSS stabilises (unchanged within ~3% for 3 consecutive samples).
# Prints "<ms> <rss_kb>" or "<ms> died".
wait_settle_ms() {
    local pid="$1" t0="$2" max_ms="$3"
    local stable=0 prev="" last_t="" last_rss=""
    while :; do
        local t rss
        t="$(now_ms)"
        if ! kill -0 "$pid" 2>/dev/null; then
            printf '%s died\n' "$((t - t0))"
            return 0
        fi
        rss="$(rss_kb "$pid")"
        if [ -z "$rss" ]; then rss=0; fi
        if [ -n "$prev" ] && [ "$prev" -gt 0 ]; then
            local diff=$((rss - prev)); [ "$diff" -lt 0 ] && diff=$((-diff))
            local tol=$((prev / 30 + 512))
            if [ "$diff" -le "$tol" ]; then
                stable=$((stable + 1))
            else
                stable=0
            fi
        fi
        prev="$rss"; last_t="$t"; last_rss="$rss"
        if [ "$stable" -ge 3 ] && [ "$((t - t0))" -ge 300 ]; then
            printf '%s %s\n' "$((t - t0))" "$last_rss"
            return 0
        fi
        if [ "$((t - t0))" -ge "$max_ms" ]; then
            printf '%s %s\n' "$((last_t - t0))" "$last_rss"
            return 0
        fi
        sleep 0.1
    done
}

# ---- size metrics ------------------------------------------------------------------------

size_kb() {
    du -sk "$1" 2>/dev/null | awk 'NR==1 { print $1 }'
}

find_app_bundle() {
    local p="$1" dir
    dir="$(cd "$(dirname "$p")" 2>/dev/null && pwd)" || return 0
    local i=0
    while [ "$i" -lt 5 ]; do
        case "$dir" in
            *.app) printf '%s\n' "$dir"; return 0 ;;
        esac
        [ "$dir" = "/" ] && break
        dir="$(dirname "$dir")"
        i=$((i + 1))
    done
    return 0
}

mib_from_kb() {
    awk -v kb="$1" 'BEGIN { printf "%.1f", kb / 1024 }'
}

# ---- synthetic large file ----------------------------------------------------------------

generate_file() {
    local path="$1" mb="$2"
    # Deterministic, line-structured text that looks like source: realistic for editors
    # (line index, indentation, mixed tokens, Unicode) but with no semantics.
    local target_bytes=$((mb * 1024 * 1024))
    awk -v target="$target_bytes" '
        BEGIN {
            chunks[1] = "fn compute_%d(rows: Vec<Row>, limit: u64) -> Result<u64, Error> {"
            chunks[2] = "    let mut total = 0u64; // running checksum of the synthetic workload"
            chunks[3] = "    for (i, row) in rows.iter().enumerate() {"
            chunks[4] = "        if row.weight > limit { continue; }"
            chunks[5] = "        total = total.wrapping_add(row.value * (i as u64 + 1));"
            chunks[6] = "    }"
            chunks[7] = "    // note: café, naïve, 日本語コメント, emoji \\360\\237\\223\\230 stay valid UTF-8"
            chunks[8] = "    println!(\"block %d total = {}\", total);"
            chunks[9] = "    Ok(total)"
            chunks[10] = "}"
            chunks[11] = ""
            chunks[12] = "# markdown-like heading for block %d"
            chunks[13] = "| key | value | note |"
            chunks[14] = "|-----|-------|------|"
            chunks[15] = "| k%d | 0x%08X | synthetic row with a longer tail to stress wrapping and soft wrap |"
            n = 0; bytes = 0; line = 1
            while (bytes < target) {
                k = (n % 15) + 1
                if (k == 11) { s = "" }
                else if (k == 12) { s = sprintf(chunks[k], n) }
                else if (k == 15) { s = sprintf(chunks[k], n, n * 2654435761 % 4294967296) }
                else if (k == 1 || k == 8) { s = sprintf(chunks[k], n) }
                else { s = chunks[k] }
                s = s "\n"
                printf "%s", s
                bytes += length(s)
                n++
            }
        }
    ' > "$path"
}

# ---- one benchmark run -------------------------------------------------------------------

# Runs a single phase and prints "launch_ms ready_ms rss_kb fp_mib peak_rss_kb"; "died" on failure.
# $1 exe, $2 data dir, $3 phase ("launch"|"file"), $4 optional file, $5 idle seconds
run_phase() {
    local exe="$1" data="$2" phase="$3" file="$4" idle="$5"
    local t0 pid launch_ms settle_line ready_ms rss_kb_done fp="" peak_kb=0

    if [ "$phase" = "file" ]; then
        pid="$(launch_app "$exe" "$data" "$file")"
    else
        pid="$(launch_app "$exe" "$data")"
    fi
    t0="$(now_ms)"

    # Track peak RSS while waiting.
    local deadline_ms=$((SETTLE_MAX * 1000))
    launch_ms="$(wait_launch_ms "$pid" "$t0" "$deadline_ms")"
    if [ "$launch_ms" = "died" ]; then
        printf 'died\n'
        return 0
    fi

    settle_line="$(wait_settle_ms "$pid" "$t0" "$deadline_ms")"
    ready_ms="${settle_line%% *}"
    rss_kb_done="${settle_line##* }"

    if [ "$phase" = "file" ]; then
        remove_pid "$pid"; stop_pid "$pid"
    else
        # Idle sampling on the same process.
        sleep "$idle" 2>/dev/null || true
        if kill -0 "$pid" 2>/dev/null; then
            rss_kb_done="$(rss_kb "$pid")"
            fp="$(footprint_mib "$pid")"
            if [ -z "$fp" ]; then fp="$(vmmap_summary_mib "$pid")"; fi
        fi
        remove_pid "$pid"; stop_pid "$pid"
    fi

    [ -n "$launch_ms" ] || launch_ms=0
    [ -n "$ready_ms" ] || ready_ms=0
    printf '%s %s %s %s\n' "$launch_ms" "$ready_ms" "${rss_kb_done:-0}" "${fp:-}"
}

median() {
    # Median of newline-separated numbers on stdin (floats allowed).
    sort -n | awk '
        { a[NR] = $1 }
        END {
            if (NR == 0) { print "n/a"; exit }
            if (NR % 2 == 1) printf "%.1f\n", a[(NR + 1) / 2]
            else printf "%.1f\n", (a[NR / 2] + a[NR / 2 + 1]) / 2
        }
    '
}

# Collects runs for one app. Sets globals A_LAUNCH A_READY A_RSS A_FP A_FILE A_FILERSS.
bench_app() {
    local label="$1" exe="$2" file="$3" runs="$4" idle="$5"
    local launch_list="" ready_list="" rss_list="" fp_list="" file_list="" filerss_list=""
    local r launch_ms ready_ms rss_kb_done fp_mib_out parsed

    r=1
    while [ "$r" -le "$runs" ]; do
        parsed="$(run_phase "$exe" "$TMP_ROOT/data-$label-launch-$r" launch "" "$idle")"
        if [ "$parsed" = "died" ]; then
            printf '  %s: process exited during cold-launch run %d\n' "$label" "$r" >&2
        else
            set -- $parsed
            launch_ms="$1"; ready_ms="$2"; rss_kb_done="$3"; fp_mib_out="$4"
            launch_list="$launch_list$launch_ms
"
            ready_list="$ready_list$ready_ms
"
            rss_list="$rss_list$rss_kb_done
"
            if [ -n "${fp_mib_out:-}" ]; then fp_list="$fp_list$fp_mib_out
"; fi
        fi
        parsed="$(run_phase "$exe" "$TMP_ROOT/data-$label-file-$r" file "$file" 0)"
        if [ "$parsed" = "died" ]; then
            printf '  %s: process exited during large-file run %d\n' "$label" "$r" >&2
        else
            set -- $parsed
            file_list="$file_list$2
"
            filerss_list="$filerss_list$3
"
        fi
        r=$((r + 1))
    done

    if [ "$label" = "aorta" ]; then
        A_LAUNCH="$(printf '%s' "$launch_list" | median)"
        A_READY="$(printf '%s' "$ready_list" | median)"
        A_RSS="$(printf '%s' "$rss_list" | median)"
        A_FP="$(printf '%s' "$fp_list" | median)"
        A_FILE="$(printf '%s' "$file_list" | median)"
        A_FILERSS="$(printf '%s' "$filerss_list" | median)"
    else
        W_LAUNCH="$(printf '%s' "$launch_list" | median)"
        W_READY="$(printf '%s' "$ready_list" | median)"
        W_RSS="$(printf '%s' "$rss_list" | median)"
        W_FP="$(printf '%s' "$fp_list" | median)"
        W_FILE="$(printf '%s' "$file_list" | median)"
        W_FILERSS="$(printf '%s' "$filerss_list" | median)"
    fi
}

# ---- run ---------------------------------------------------------------------------------

FILE="$TMP_ROOT/large-$MB.txt"
generate_file "$FILE" "$MB"
FILE_MB_ACTUAL="$(awk -v b="$(stat -f%z "$FILE")" 'BEGIN { printf "%.1f", b / 1048576 }')"

AORTA_BIN_BYTES="$(stat -f%z "$AORTA")"
AORTA_BUNDLE="$(find_app_bundle "$AORTA")"
AORTA_BUNDLE_KB=""
if [ -n "$AORTA_BUNDLE" ]; then AORTA_BUNDLE_KB="$(size_kb "$AORTA_BUNDLE")"; fi

if [ -n "$WINC" ]; then
    WINC_BIN_BYTES="$(stat -f%z "$WINC")"
    WINC_BUNDLE="$(find_app_bundle "$WINC")"
    WINC_BUNDLE_KB=""
    if [ -n "$WINC_BUNDLE" ]; then WINC_BUNDLE_KB="$(size_kb "$WINC_BUNDLE")"; fi
fi

printf 'Running %d measured run(s) per phase; idle %ss; synthetic file %.1f MiB...\n' "$RUNS" "$IDLE" "$FILE_MB_ACTUAL" >&2
bench_app aorta "$AORTA" "$FILE" "$RUNS" "$IDLE"
if [ -n "$WINC" ]; then
    bench_app winc "$WINC" "$FILE" "$RUNS" "$IDLE"
fi

# ---- report ------------------------------------------------------------------------------

AORTA_LABEL="Aorta"
WINC_LABEL="Winc"
printf '\n## Winc comparison on macOS\n\n'
printf -- '- Date: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
printf -- '- Aorta: `%s`\n' "$AORTA"
if [ -n "$WINC" ]; then printf -- '- Winc: `%s`\n' "$WINC"; else printf -- '- Winc: not provided (`--winc <path>` to include)\n'; fi
printf -- '- Runs per phase: %d (median); idle wait: %ss; synthetic file: %.1f MiB (`%d` MB requested)\n' "$RUNS" "$IDLE" "$FILE_MB_ACTUAL" "$MB"
printf -- '- Launch = time until WindowServer GUI registration (`lsappinfo`); ready/open = RSS stable within 3%% for 3 samples (100 ms apart); fresh isolated data dir per process.\n\n'

if [ -n "$WINC" ]; then
    printf '| Metric | %s | %s |\n|---|---:|---:|\n' "$AORTA_LABEL" "$WINC_LABEL"
else
    printf '| Metric | %s |\n|---|---:|\n' "$AORTA_LABEL"
fi

emit_row() {
    if [ -n "$WINC" ]; then printf '| %s | %s | %s |\n' "$1" "$2" "$3"; else printf '| %s | %s |\n' "$1" "$2"; fi
}

AORTA_BUNDLE_MIB="n/a"
[ -n "$AORTA_BUNDLE_KB" ] && AORTA_BUNDLE_MIB="$(mib_from_kb "$AORTA_BUNDLE_KB")"
if [ -n "$WINC" ]; then
    WINC_BUNDLE_MIB="n/a"
    [ -n "$WINC_BUNDLE_KB" ] && WINC_BUNDLE_MIB="$(mib_from_kb "$WINC_BUNDLE_KB")"
fi

emit_row "Binary size (MiB)" "$(awk -v b="$AORTA_BIN_BYTES" 'BEGIN { printf "%.1f", b / 1048576 }')" "${WINC:+$(awk -v b="$WINC_BIN_BYTES" 'BEGIN { printf "%.1f", b / 1048576 }')}"
emit_row "App bundle size (MiB)" "$AORTA_BUNDLE_MIB" "${WINC:+$WINC_BUNDLE_MIB}"
emit_row "Cold launch to GUI (ms)" "$A_LAUNCH" "${WINC:+$W_LAUNCH}"
emit_row "Cold launch to ready / RSS settled (ms)" "$A_READY" "${WINC:+$W_READY}"
emit_row "Idle RSS after ${IDLE}s (MiB)" "$(mib_from_kb "$A_RSS")" "${WINC:+$(mib_from_kb "$W_RSS")}"
emit_row "Idle physical footprint after ${IDLE}s (MiB)" "${A_FP:-n/a}" "${WINC:+${W_FP:-n/a}}"
emit_row "Large file (${FILE_MB_ACTUAL} MiB) open to settle (ms)" "$A_FILE" "${WINC:+$W_FILE}"
emit_row "Large file RSS at settle (MiB)" "$(mib_from_kb "$A_FILERSS")" "${WINC:+$(mib_from_kb "$W_FILERSS")}"

printf '\nNotes:\n'
printf -- '- Idle physical footprint uses `footprint -p <pid>` with `vmmap -summary` as fallback; n/a when neither reports it.\n'
printf -- '- RSS comes from `ps -o rss= -p <pid>` (includes shared pages, so it is not additive across processes).\n'
printf -- '- Each app received an isolated `AORTA_DATA_DIR`, `HOME`, and XDG directories under a temporary folder that was removed on exit.\n'
printf -- '- "Large file" measures a fresh launch with the file as a positional argument until memory settles; it includes launch cost.\n'
