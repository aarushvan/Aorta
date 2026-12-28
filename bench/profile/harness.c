// Hidden-desktop launch harness for measuring Aorta startup and idle cost from outside.
// Usage: harness.exe <exe> <cwd> <data_dir> <perf_file> <hold_ms> [app args...]
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static DWORD pid;
static HWND wnd;

static BOOL CALLBACK find(HWND h, LPARAM l) {
    DWORD p;
    (void)l;
    GetWindowThreadProcessId(h, &p);
    if (p == pid && IsWindowVisible(h) && !GetWindow(h, GW_OWNER)) { wnd = h; return FALSE; }
    return TRUE;
}

static double qpc_ms(LARGE_INTEGER a, LARGE_INTEGER b, LARGE_INTEGER f) {
    return (double)(b.QuadPart - a.QuadPart) * 1000.0 / (double)f.QuadPart;
}

int main(int argc, char **argv) {
    if (argc < 6) { printf("usage: harness exe cwd data perf hold_ms [args]\n"); return 1; }
    char name[90], path[120], args[4096], envbuf[2048];
    sprintf(name, "AortaProf%lu", GetCurrentProcessId());
    HWINSTA st = CreateWindowStationA(name, 0, WINSTA_ALL_ACCESS, NULL);
    int own_station = 0;
    if (st && SetProcessWindowStation(st)) {
        own_station = 1;
    }
    char dname[90];
    sprintf(dname, "AortaDesk%lu", GetCurrentProcessId());
    HDESK d = CreateDesktopA(dname, NULL, NULL, 0, GENERIC_ALL, NULL);
    if (!d || !SetThreadDesktop(d)) { printf("desktop failed %lu\n", GetLastError()); return 3; }
    if (own_station) sprintf(path, "%s\\%s", name, dname); else sprintf(path, "%s", dname);

    SetEnvironmentVariableA("AORTA_DATA_DIR", argv[3]);
    SetEnvironmentVariableA("AORTA_PERF", argv[4]);

    args[0] = 0;
    strncat(args, "\"", sizeof(args) - strlen(args) - 1);
    strncat(args, argv[1], sizeof(args) - strlen(args) - 1);
    strncat(args, "\"", sizeof(args) - strlen(args) - 1);
    for (int i = 6; i < argc; i++) {
        strncat(args, " \"", sizeof(args) - strlen(args) - 1);
        strncat(args, argv[i], sizeof(args) - strlen(args) - 1);
        strncat(args, "\"", sizeof(args) - strlen(args) - 1);
    }
    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    si.lpDesktop = path;
    ZeroMemory(&pi, sizeof(pi));
    LARGE_INTEGER freq, t0, t1;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&t0);
    if (!CreateProcessA(argv[1], args, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, argv[2], &si, &pi)) {
        printf("CreateProcess failed %lu\n", GetLastError());
        return 4;
    }
    pid = pi.dwProcessId;
    for (int i = 0; i < 300 && !wnd; i++) {
        Sleep(10);
        EnumDesktopWindows(d, find, 0);
    }
    QueryPerformanceCounter(&t1);
    double window_ms = wnd ? qpc_ms(t0, t1, freq) : -1.0;
    printf("window_ms %.1f\n", window_ms);
    fflush(stdout);

    int hold_ms = atoi(argv[5]);
    int prev_cpu_bucket = -1;
    FILETIME c0, e0, k0, u0, ct, et, kt, ut;
    LARGE_INTEGER now;
    GetProcessTimes(pi.hProcess, &c0, &e0, &k0, &u0);
    int printed[64];
    memset(printed, 0, sizeof(printed));
    int keys_total = getenv("HARNESS_KEYS") ? atoi(getenv("HARNESS_KEYS")) : 0;
    int key_gap = getenv("HARNESS_GAP_MS") ? atoi(getenv("HARNESS_GAP_MS")) : 80;
    int key_delay = getenv("HARNESS_KEY_DELAY_MS") ? atoi(getenv("HARNESS_KEY_DELAY_MS")) : 1200;
    int keys_left = keys_total;
    double next_key_ms = (double)key_delay;
    int keys_sent = 0;
    while (true) {
        QueryPerformanceCounter(&now);
        double real = qpc_ms(t0, now, freq);
        if (real >= (double)hold_ms) break;
        if (wnd && keys_left > 0 && real >= next_key_ms) {
            PostMessageA(wnd, 0x0102, 0x78, 1); // WM_CHAR 'x'
            keys_left--;
            keys_sent++;
            next_key_ms = real + key_gap;
            QueryPerformanceCounter(&now);
            real = qpc_ms(t0, now, freq);
        }
        GetProcessTimes(pi.hProcess, &ct, &et, &kt, &ut);
        unsigned long long kd = (((unsigned long long)kt.dwHighDateTime << 32) | kt.dwLowDateTime) - (((unsigned long long)k0.dwHighDateTime << 32) | k0.dwLowDateTime);
        unsigned long long ud = (((unsigned long long)ut.dwHighDateTime << 32) | ut.dwLowDateTime) - (((unsigned long long)u0.dwHighDateTime << 32) | u0.dwLowDateTime);
        double cpu_ms = ((double)kd + (double)ud) / 10000.0;
        if (pid && WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) {
            printf("exited_at_ms %.0f\n", real);
            break;
        }
        int bucket = (int)(real / 1000.0);
        if (bucket > prev_cpu_bucket && bucket < 64) {
            prev_cpu_bucket = bucket;
            PROCESS_MEMORY_COUNTERS_EX pmc;
            pmc.cb = sizeof(pmc);
            GetProcessMemoryInfo(pi.hProcess, (PROCESS_MEMORY_COUNTERS *)&pmc, sizeof(pmc));
            printf("t_ms %.0f cpu_ms %.1f ws_mib %.1f peak_ws_mib %.1f private_mib %.1f\n",
                real, cpu_ms, pmc.WorkingSetSize / 1048576.0, pmc.PeakWorkingSetSize / 1048576.0, pmc.PrivateUsage / 1048576.0);
            fflush(stdout);
        }
        Sleep(5);
    }
    printf("keys_sent %d\n", keys_sent);
    // Let the perf file get written, then stop only the process started here.
    TerminateProcess(pi.hProcess, 0);
    WaitForSingleObject(pi.hProcess, 3000);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 0;
}
