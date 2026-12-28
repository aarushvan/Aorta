// POSIX implementation (macOS and Linux) of the Win32 shell/file symbols used by `aorta.files`.
// Compiled on macOS and Linux via `c_sources: ["files_mac.c"]`; the filename stays for macOS stability.
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__APPLE__) && !defined(RENAME_EXCL)
#define RENAME_EXCL 0x00000004u
#endif
#if defined(__linux__) && !defined(RENAME_NOREPLACE)
#define RENAME_NOREPLACE (1 << 0)
#endif

static _Thread_local uint32_t g_last_error = 0;

static uint32_t errno_to_win32(int e) {
    switch (e) {
        case 0: return 0;
        case ENOENT: return 2;
        case EACCES:
        case EPERM: return 5;
        case EEXIST:
#ifdef ENOTEMPTY
        case ENOTEMPTY:
#endif
            return 80;
        case EXDEV: return 17;
        case EINVAL:
        case ENAMETOOLONG: return 123;
        default: return (uint32_t)e;
    }
}

// True when `name` is an exact directory entry of the directory containing `path`. Used to tell
// a case/normalization alias spelling (no exact entry for the destination name) from two distinct
// hard links (both names are exact entries even though they share one inode).
static int dir_has_exact_entry(const char *path, const char *name) {
    char dir[PATH_MAX * 2];
    const char *slash = strrchr(path, '/');
    if (!slash) {
        snprintf(dir, sizeof(dir), ".");
    } else if (slash == path) {
        snprintf(dir, sizeof(dir), "/");
    } else {
        size_t n = (size_t)(slash - path);
        if (n >= sizeof(dir)) return 0;
        memcpy(dir, path, n);
        dir[n] = '\0';
    }
    DIR *d = opendir(dir);
    if (!d) return 0;
    int found = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, name) == 0) { found = 1; break; }
    }
    closedir(d);
    return found;
}

// Renames without ever replacing an existing destination. `rename(2)` replaces an existing
// target on POSIX, so use the platform's exclusive rename first (Darwin `renamex_np`, Linux
// `renameat2` with RENAME_NOREPLACE). A case-only or Unicode-normalization rename of the same
// entry is allowed to fall back to plain rename so `Foo` -> `foo` (and NFC -> NFD on APFS) still
// works, but two distinct hard links sharing an inode stay a collision.
static int rename_no_replace(const char *from, const char *to) {
#if defined(__APPLE__)
    if (renamex_np(from, to, RENAME_EXCL) == 0) return 0;
#elif defined(__linux__)
    if (renameat2(AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE) == 0) return 0;
    if (errno == ENOSYS || errno == EINVAL) {
        // Filesystem or kernel without RENAME_NOREPLACE support: emulate it with lstat+rename.
        // This is racy under concurrency but keeps non-replacing semantics on older setups.
        struct stat existing;
        if (lstat(to, &existing) == 0) {
            errno = EEXIST;
            return -1;
        }
        return rename(from, to);
    }
#endif
    if (errno == EEXIST
#ifdef ENOTEMPTY
        || errno == ENOTEMPTY
#endif
    ) {
        struct stat a;
        struct stat b;
        if (lstat(from, &a) == 0 && lstat(to, &b) == 0 &&
            a.st_dev == b.st_dev && a.st_ino == b.st_ino) {
            const char *fa = strrchr(from, '/');
            const char *fb = strrchr(to, '/');
            const char *la = fa ? fa + 1 : from;
            const char *lb = fb ? fb + 1 : to;
            if (strcmp(la, lb) != 0 && dir_has_exact_entry(from, la) &&
                dir_has_exact_entry(to, lb)) {
                errno = EEXIST;
                return -1;
            }
            return rename(from, to);
        }
        errno = EEXIST;
    }
    return -1;
}

static int utf16_to_utf8_checked(const uint16_t *src, char *dst, size_t cap) {
    if (!src || !dst || cap == 0) return 0;
    size_t out = 0;
    for (size_t i = 0; src[i] != 0; i++) {
        uint32_t cp = src[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && src[i + 1] >= 0xDC00 && src[i + 1] <= 0xDFFF) {
            cp = 0x10000 + (((cp - 0xD800) << 10) | (src[i + 1] - 0xDC00));
            i++;
        }
        if (cp < 0x80) {
            if (out + 1 >= cap) return 0;
            dst[out++] = (char)cp;
        } else if (cp < 0x800) {
            if (out + 2 >= cap) return 0;
            dst[out++] = (char)(0xC0 | (cp >> 6));
            dst[out++] = (char)(0x80 | (cp & 0x3F));
        } else if (cp < 0x10000) {
            if (out + 3 >= cap) return 0;
            dst[out++] = (char)(0xE0 | (cp >> 12));
            dst[out++] = (char)(0x80 | ((cp >> 6) & 0x3F));
            dst[out++] = (char)(0x80 | (cp & 0x3F));
        } else {
            if (out + 4 >= cap) return 0;
            dst[out++] = (char)(0xF0 | (cp >> 18));
            dst[out++] = (char)(0x80 | ((cp >> 12) & 0x3F));
            dst[out++] = (char)(0x80 | ((cp >> 6) & 0x3F));
            dst[out++] = (char)(0x80 | (cp & 0x3F));
        }
    }
    dst[out] = '\0';
    return 1;
}

static uint32_t utf8_to_utf16_checked(const char *src, uint16_t *dst, uint32_t cap, int *ok) {
    if (ok) *ok = 0;
    if (!src || !dst || cap == 0) return 0;
    uint32_t out = 0;
    const unsigned char *p = (const unsigned char *)src;
    while (*p) {
        uint32_t cp = 0;
        if (*p < 0x80) {
            cp = *p++;
        } else if ((*p & 0xE0) == 0xC0 && p[1]) {
            cp = ((uint32_t)(p[0] & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
            p += 2;
        } else if ((*p & 0xF0) == 0xE0 && p[1] && p[2]) {
            cp = ((uint32_t)(p[0] & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
            p += 3;
        } else if ((*p & 0xF8) == 0xF0 && p[1] && p[2] && p[3]) {
            cp = ((uint32_t)(p[0] & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12) |
                 ((uint32_t)(p[2] & 0x3F) << 6) | (uint32_t)(p[3] & 0x3F);
            p += 4;
        } else {
            cp = *p++;
        }
        if (cp < 0x10000) {
            if (out + 1 >= cap) return 0;
            dst[out++] = (uint16_t)cp;
        } else {
            if (out + 2 >= cap) return 0;
            cp -= 0x10000;
            dst[out++] = (uint16_t)(0xD800 + (cp >> 10));
            dst[out++] = (uint16_t)(0xDC00 + (cp & 0x3FF));
        }
    }
    dst[out] = 0;
    if (ok) *ok = 1;
    return out;
}

static void strip_win_prefix_and_slashes(char *path) {
    if (strncmp(path, "\\\\?\\", 4) == 0) {
        memmove(path, path + 4, strlen(path + 4) + 1);
    }
    for (char *p = path; *p; p++) {
        if (*p == '\\') *p = '/';
    }
}

static int copy_file_posix(const char *from, const char *to, int fail_if_exists) {
    struct stat st;
    if (lstat(from, &st) != 0) {
        g_last_error = errno_to_win32(errno);
        return 0;
    }
    if (!S_ISREG(st.st_mode)) {
        g_last_error = errno_to_win32(EINVAL);
        return 0;
    }
    int in_fd = open(from, O_RDONLY | O_NOFOLLOW);
    if (in_fd < 0) {
        g_last_error = errno_to_win32(errno);
        return 0;
    }
    int flags = O_WRONLY | O_CREAT | O_NOFOLLOW | (fail_if_exists ? O_EXCL : O_TRUNC);
    int out_fd = open(to, flags, st.st_mode & 0777);
    if (out_fd < 0) {
        g_last_error = errno_to_win32(errno);
        close(in_fd);
        return 0;
    }
    // Preserve the source's permission bits exactly (including executable bits) regardless of
    // the process umask that `open` applied.
    if (fchmod(out_fd, st.st_mode & 0777) != 0) {
        /* best effort: keep copying with the mode open() already gave the file */
    }
    char buf[65536];
    ssize_t n;
    for (;;) {
        n = read(in_fd, buf, sizeof(buf));
        if (n >= 0 || errno != EINTR) break;
    }
    while (n > 0) {
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(out_fd, buf + off, (size_t)(n - off));
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) {
                int werr = (w < 0) ? errno : EIO;
                g_last_error = errno_to_win32(werr);
                close(in_fd);
                close(out_fd);
                if (fail_if_exists) unlink(to);
                return 0;
            }
            off += w;
        }
        for (;;) {
            n = read(in_fd, buf, sizeof(buf));
            if (n >= 0 || errno != EINTR) break;
        }
    }
    int read_err = (n < 0) ? errno : 0;
    close(in_fd);
    if (close(out_fd) != 0 && read_err == 0) read_err = errno;
    if (read_err != 0) {
        g_last_error = errno_to_win32(read_err);
        if (fail_if_exists) unlink(to);
        return 0;
    }
    g_last_error = 0;
    return 1;
}

uint32_t GetLastError(void) {
    return g_last_error;
}

uint64_t lstrcpyW(uint16_t *dst, const uint16_t *src) {
    if (!dst || !src) return 0;
    size_t i = 0;
    while (src[i] != 0) {
        dst[i] = src[i];
        i++;
    }
    dst[i] = 0;
    return (uint64_t)(uintptr_t)dst;
}

uint32_t GetFullPathNameW(const uint16_t *path, uint32_t cap, uint16_t *out, uint64_t file_part) {
    (void)file_part;
    char raw[PATH_MAX * 2];
    char joined[PATH_MAX * 2];
    if (!utf16_to_utf8_checked(path, raw, sizeof(raw))) {
        g_last_error = errno_to_win32(ENAMETOOLONG);
        return 0;
    }
    strip_win_prefix_and_slashes(raw);
    int jlen;
    if (raw[0] == '/') {
        jlen = snprintf(joined, sizeof(joined), "%s", raw);
    } else {
        char cwd[PATH_MAX];
        if (!getcwd(cwd, sizeof(cwd))) {
            g_last_error = errno_to_win32(errno);
            return 0;
        }
        jlen = snprintf(joined, sizeof(joined), "%s/%s", cwd, raw);
    }
    if (jlen < 0 || (size_t)jlen >= sizeof(joined)) {
        g_last_error = errno_to_win32(ENAMETOOLONG);
        return 0;
    }
    // Lexical normalization of `.` and `..` without following symlinks.
    const char *segs[512];
    size_t seg_lens[512];
    size_t depth = 0;
    const char *p = joined;
    while (*p) {
        while (*p == '/') p++;
        if (!*p) break;
        const char *start = p;
        while (*p && *p != '/') p++;
        size_t len = (size_t)(p - start);
        if (len == 1 && start[0] == '.') continue;
        if (len == 2 && start[0] == '.' && start[1] == '.') {
            if (depth > 0) depth--;
            continue;
        }
        if (depth >= 512) {
            g_last_error = errno_to_win32(ENAMETOOLONG);
            return 0;
        }
        segs[depth] = start;
        seg_lens[depth] = len;
        depth++;
    }
    char norm[PATH_MAX * 2];
    size_t pos = 0;
    if (depth == 0) {
        norm[pos++] = '/';
    } else {
        for (size_t i = 0; i < depth; i++) {
            if (pos + 1 + seg_lens[i] >= sizeof(norm)) {
                g_last_error = errno_to_win32(ENAMETOOLONG);
                return 0;
            }
            norm[pos++] = '/';
            memcpy(norm + pos, segs[i], seg_lens[i]);
            pos += seg_lens[i];
        }
    }
    norm[pos] = '\0';
    int ok = 0;
    uint32_t out_len = utf8_to_utf16_checked(norm, out, cap, &ok);
    if (!ok) {
        g_last_error = errno_to_win32(ENAMETOOLONG);
        return 0;
    }
    g_last_error = 0;
    return out_len;
}

int32_t MoveFileExW(const uint16_t *from, const uint16_t *to, uint32_t flags) {
    char a[PATH_MAX * 2];
    char b[PATH_MAX * 2];
    if (!utf16_to_utf8_checked(from, a, sizeof(a)) ||
        !utf16_to_utf8_checked(to, b, sizeof(b))) {
        g_last_error = errno_to_win32(ENAMETOOLONG);
        return 0;
    }
    strip_win_prefix_and_slashes(a);
    strip_win_prefix_and_slashes(b);
    if (rename_no_replace(a, b) == 0) {
        g_last_error = 0;
        return 1;
    }
    int err = errno;
    if (err == EXDEV && (flags & 0x00000002u)) {
        struct stat st;
        if (lstat(a, &st) == 0 && S_ISREG(st.st_mode)) {
            if (copy_file_posix(a, b, 1)) {
                if (unlink(a) == 0) {
                    g_last_error = 0;
                    return 1;
                }
                int uerr = errno;
                unlink(b);
                g_last_error = errno_to_win32(uerr);
                return 0;
            }
            return 0;
        }
    }
    g_last_error = errno_to_win32(err);
    return 0;
}

int32_t CopyFileExW(const uint16_t *from, const uint16_t *to, uint64_t progress,
                    uint64_t data, uint64_t cancel, uint32_t flags) {
    (void)progress;
    (void)data;
    (void)cancel;
    char a[PATH_MAX * 2];
    char b[PATH_MAX * 2];
    if (!utf16_to_utf8_checked(from, a, sizeof(a)) ||
        !utf16_to_utf8_checked(to, b, sizeof(b))) {
        g_last_error = errno_to_win32(ENAMETOOLONG);
        return 0;
    }
    strip_win_prefix_and_slashes(a);
    strip_win_prefix_and_slashes(b);
    return copy_file_posix(a, b, (flags & 0x00000001u) != 0);
}

int32_t SHFileOperationW(uint64_t *op) {
    if (!op || op[2] == 0) return EINVAL;
    const uint16_t *from_w = (const uint16_t *)(uintptr_t)op[2];
    char from[PATH_MAX * 2];
    if (!utf16_to_utf8_checked(from_w, from, sizeof(from))) return ENAMETOOLONG;
    strip_win_prefix_and_slashes(from);
    const char *home = getenv("HOME");
    if (!home || !*home) return ENOENT;
    const char *leaf = strrchr(from, '/');
    leaf = leaf ? leaf + 1 : from;
    if (!*leaf) return EINVAL;

    // Caveat: this always uses `$HOME/.Trash`, matching macOS. On Linux, freedesktop trash is
    // `$XDG_DATA_HOME/Trash` (with `.trashinfo` metadata and per-mount trash), so files recycled
    // here may not show up in desktop trash UIs. Kept simple for now; don't over-engineer.
    char trash_dir[PATH_MAX];
    int tlen = snprintf(trash_dir, sizeof(trash_dir), "%s/.Trash", home);
    if (tlen < 0 || (size_t)tlen >= sizeof(trash_dir)) return ENAMETOOLONG;
    mkdir(trash_dir, 0700);

    char dest[PATH_MAX * 2];
    int dlen = snprintf(dest, sizeof(dest), "%s/%s", trash_dir, leaf);
    if (dlen < 0 || (size_t)dlen >= sizeof(dest)) return ENAMETOOLONG;
    struct stat st;
    for (int n = 1; n < 1000 && lstat(dest, &st) == 0; n++) {
        dlen = snprintf(dest, sizeof(dest), "%s/%s (%d)", trash_dir, leaf, n);
        if (dlen < 0 || (size_t)dlen >= sizeof(dest)) return ENAMETOOLONG;
    }
    if (lstat(dest, &st) == 0) return EEXIST;
    if (rename_no_replace(from, dest) == 0) {
        return 0;
    }
    return errno;
}

int32_t SHQueryRecycleBinW(const uint16_t *root, uint64_t *info) {
    (void)root;
    (void)info;
    return -1;
}
