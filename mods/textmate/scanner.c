#include "onig/oniguruma.h"
#include <stdint.h>
#include <stdlib.h>
#ifdef _WIN32
// Minimal Win32 declarations so this C file does not pull in windows.h (which conflicts with
// the hand-written QueryPerformanceCounter prototypes below).
typedef void *HMODULE;
typedef void *HKEY;
typedef void *PVOID;
typedef void *FARPROC;
typedef unsigned long DWORD;
typedef unsigned long *LPDWORD;
typedef long LONG;
typedef const wchar_t *LPCWSTR;
__declspec(dllimport) HMODULE __stdcall LoadLibraryW(LPCWSTR);
__declspec(dllimport) FARPROC __stdcall GetProcAddress(HMODULE, const char *);
__declspec(dllimport) int __stdcall FreeLibrary(HMODULE);
#define AORTA_HKCU ((HKEY)(uintptr_t)0x80000001u)
#endif

// Windows AppsUseLightTheme (HKCU\...\Themes\Personalize). Returns 1 dark, 0 light, -1 unknown.
// advapi32 is resolved dynamically so no extra import library is needed by the editor link.
int32_t aorta_tm_system_dark(void) {
#ifdef _WIN32
    HMODULE adv = LoadLibraryW(L"advapi32.dll");
    if (!adv) return -1;
    typedef LONG (__stdcall *RegGetValueW_t)(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);
    RegGetValueW_t fn = (RegGetValueW_t)(void *)GetProcAddress(adv, "RegGetValueW");
    if (!fn) { FreeLibrary(adv); return -1; }
    DWORD value = 1, size = sizeof(value), type = 0;
    LONG rc = fn(AORTA_HKCU, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"AppsUseLightTheme", 0x0000FFFFu, &type, &value, &size);
    FreeLibrary(adv);
    if (rc != 0 || type != 4u || size != sizeof(value)) return -1;
    return value == 0 ? 1 : 0;
#else
    return -1;
#endif
}

static int search_region(OnigRegex re, const unsigned char *s, size_t n, size_t at,
                         unsigned flags, int32_t *pairs, size_t count, OnigRegion *r) {
    if (!re || at > n) return -2;
    onig_region_clear(r);
    int pos = onig_search(re, s, s+n, s+at, s+n, r, flags);
    if (pos >= 0) {
        for (size_t i=0; i<count/2; ++i) {
            pairs[2*i] = i < r->num_regs ? r->beg[i] : -1;
            pairs[2*i+1] = i < r->num_regs ? r->end[i] : -1;
        }
    }
    return pos;
}

static int search(OnigRegex re, const unsigned char *s, size_t n, size_t at,
                  unsigned flags, int32_t *pairs, size_t count) {
    OnigRegion r;
    onig_region_init(&r);
    int pos = search_region(re, s, n, at, flags, pairs, count, &r);
    onig_region_free(&r, 0);
    return pos;
}

static OnigRegex compile(const unsigned char *p, size_t len) {
    OnigRegex re = NULL;
    OnigErrorInfo err;
    if (onig_new(&re, p, p+len, ONIG_OPTION_CAPTURE_GROUP,
                 ONIG_ENCODING_UTF8, ONIG_SYNTAX_DEFAULT, &err)) return NULL;
    return re;
}

static void limits(void) {
    onig_set_time_limit(2); onig_set_retry_limit_in_match(30000);
    onig_set_retry_limit_in_search(100000);
    onig_set_match_stack_limit_size(1024*1024);
}

int32_t aorta_tm_probe(const unsigned char *p, size_t len, const unsigned char *s,
                        size_t n, int32_t *out, size_t count) {
    limits();
    OnigRegex re = compile(p, len);
    int pos = search(re, s, n, 0, 0, out, count);
    if (re) onig_free(re);
    return pos;
}

#include <string.h>
#include "grammar.h"
#ifdef _WIN32
__declspec(dllimport) int __stdcall QueryPerformanceCounter(int64_t *);
__declspec(dllimport) int __stdcall QueryPerformanceFrequency(int64_t *);
#else
#include <time.h>
#endif
uint64_t aorta_tm_clock(void) {
#ifdef _WIN32
    int64_t ticks, freq;
    QueryPerformanceCounter(&ticks);
    QueryPerformanceFrequency(&freq);
    return (ticks/freq)*1000000 + (ticks%freq)*1000000/freq;
#else
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec*1000000ULL + now.tv_nsec/1000;
#endif
}

#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
uint32_t aorta_tm_word(uint32_t table, uint32_t i) {
    if (table==0) return i<COUNT(rules) ? rules[i] : 0;
    if (table==1) return i<COUNT(lists) ? lists[i] : 0;
    if (table==3) return (i<COUNT(strings) && strings[i][0]=='>' && strings[i][1]=='\0') ? 1u : 0u;
    return i<COUNT(styles) ? styles[i] : 0;
}

uint32_t aorta_tm_prefix(uint32_t scope, uint32_t parent) {
    if (scope>=COUNT(strings) || parent>=COUNT(strings)) return 0;
    size_t len=strlen(strings[parent]);
    const char *s=strings[scope];
    return !strncmp(s, strings[parent], len) && (!s[len] || s[len]=='.');
}

uint32_t aorta_tm_text(uint32_t id, unsigned char *out, size_t capacity) {
    if (id>=COUNT(strings)) return 0;
    size_t n=strlen(strings[id]);
    if (n<=capacity && n) memcpy(out,strings[id],n);
    return n;
}

// Compiled expressions are bounded by the read-only registry. User-derived
// terminators live only for the duration of one search. One editor thread
// owns the scanner. No handles or borrowed line pointers escape to Blood.
//
// A 4096-slot set-associative recycling cache keeps compiled regexes bounded
// independently of the registry size. Evicted expressions are freed so the
// cache cannot grow into a full-registry allocation. Empty keys (0) are free
// slots; a live key with a NULL expression caches a compile failure.
#define REGEX_CACHE_SLOTS 4096u
#define REGEX_CACHE_WAYS 4u
#define REGEX_CACHE_SETS (REGEX_CACHE_SLOTS / REGEX_CACHE_WAYS)
typedef struct {
    uint32_t key;
    OnigRegex re;
} RegexSlot;
static RegexSlot regex_cache[REGEX_CACHE_SLOTS];
static unsigned char regex_next[REGEX_CACHE_SETS];

static uint32_t regex_hash(uint32_t x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

static OnigRegex expression(uint32_t id) {
    if (!id || id>=COUNT(strings)) return NULL;
    uint32_t set_index=regex_hash(id) % REGEX_CACHE_SETS;
    RegexSlot *set=regex_cache + set_index * REGEX_CACHE_WAYS;
    for (uint32_t i=0; i<REGEX_CACHE_WAYS; ++i) {
        if (set[i].key==id) return set[i].re;
    }
    uint32_t slot=regex_next[set_index]++ % REGEX_CACHE_WAYS;
    RegexSlot *victim=set + slot;
    if (victim->key && victim->re) {
        onig_free(victim->re);
    }
    limits();
    OnigRegex re=compile((const unsigned char *)strings[id],strlen(strings[id]));
    victim->key=id;
    victim->re=re;
    return re;
}

// A scanner list is zero terminated. The terminator can take priority at
// either end of the list. Mode 1 scans only a while expression, 2 only children.
int32_t aorta_tm_find(uint32_t id, uint32_t mode, const unsigned char *s, size_t n,
                       size_t at, uint32_t anchors, const unsigned char *dynamic,
                       size_t len, int32_t *pairs, size_t count, uint64_t deadline) {
    if (id>=COUNT(rules)/9 || at>n || count>256 || n>65536) return -2;
    const uint32_t *r=rules+9*id;
    uint32_t children=mode==1?0:r[4];
    uint32_t close=mode==2 || (mode==0 && (r[7]&1)) ? 0:r[1];
    unsigned flags=(anchors&1?0:ONIG_OPTION_NOT_BEGIN_STRING) |
                   (anchors&2?0:ONIG_OPTION_NOT_BEGIN_POSITION);
    int best=(int)n+1, result=0;
    int32_t indices[256];
    OnigRegion region;
    onig_region_init(&region);
    uint32_t iter = 0;
    while (close || lists[children]) {
        if ((iter & 7u) == 0u && aorta_tm_clock()>=deadline) {
            onig_region_free(&region, 0);
            return -2;
        }
        iter++;
        int end=close && (!(r[7]&2) || !lists[children]);
        int32_t rule=end?-1:(int32_t)lists[children++];
        uint32_t key=end?close:rules[9*rule];
        if (end) close=0;
        int temporary=end && len;
        OnigRegex re=temporary?compile(dynamic,len):expression(key);
        if (!re) continue;
        int pos=search_region(re,s,n,at,flags,indices,count,&region);
        if (temporary) onig_free(re);
        if (pos < -1) {
            onig_region_free(&region, 0);
            return -2;
        }
        if (pos>=0 && pos<best) {
            best=pos;
            result=rule;
            memcpy(pairs,indices,sizeof(*pairs)*count);
            if ((size_t)pos==at) break;
        }
    }
    onig_region_free(&region, 0);
    return result;
}

