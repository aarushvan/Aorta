// One foreground preview, with the same begin/poll/take ABI as wic.c.
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Only the UI thread calls begin/poll/take and touches active. Between dispatch
// and poll's acquire, the worker exclusively owns pixels, width and height.
static struct {
    bool active;
    atomic_bool done;
    uint8_t *pixels;
    size_t width, height;
} job;

// Read the same descriptor we checked. Reopening a URL after stat would allow
// a file swap, and an mmap could fault if an editor truncates the file.
static CFDataRef read_image(const char *path) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return NULL;
    struct stat st;
    uint8_t *bytes = NULL;
    CFDataRef data = NULL;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size <= 0 || st.st_size > 67108864) goto out;
    size_t size = (size_t)st.st_size;
    bytes = malloc(size);
    if (!bytes) goto out;
    for (size_t pos = 0; pos < size;) {
        ssize_t n = read(fd, bytes + pos, size - pos);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) goto out;
        pos += (size_t)n;
    }
    data = CFDataCreateWithBytesNoCopy(NULL, bytes, (CFIndex)size, kCFAllocatorMalloc);
out:
    if (!data) free(bytes);
    close(fd);
    return data;
}

static bool valid_size(size_t w, size_t h) {
    // Match WIC's bounds before any multiply, including the RGBA byte count.
    return w && h && w <= 16384 && h <= 16384 && w <= 16777216 / h;
}

static size_t positive_property(CFDictionaryRef properties, CFStringRef key) {
    CFNumberRef n = CFDictionaryGetValue(properties, key);
    int64_t value;
    if (!n || CFGetTypeID(n) != CFNumberGetTypeID() ||
        !CFNumberGetValue(n, kCFNumberSInt64Type, &value) || value <= 0) return 0;
    return (size_t)value;
}

static CGImageRef first_frame(CGImageSourceRef src, size_t *orientation) {
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
    if (!props) return NULL;
    size_t w = positive_property(props, kCGImagePropertyPixelWidth);
    size_t h = positive_property(props, kCGImagePropertyPixelHeight);
    *orientation = positive_property(props, kCGImagePropertyOrientation);
    CFRelease(props);
    if (!valid_size(w, h)) return NULL;

    // A damaged PNG can report Complete and produce a blank transformed
    // thumbnail. Force the original provider to decode before drawing (a
    // CGContextDrawImage failure has no return value).
    CGImageRef image = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    if (!image) return NULL;
    if (!valid_size(CGImageGetWidth(image), CGImageGetHeight(image)) ||
        CGImageSourceGetStatusAtIndex(src, 0) != kCGImageStatusComplete) {
        CGImageRelease(image);
        return NULL;
    }
    CGDataProviderRef provider = CGImageGetDataProvider(image);
    CFDataRef decoded = provider ? CGDataProviderCopyData(provider) : NULL;
    if (!decoded) {
        CGImageRelease(image);
        return NULL;
    }
    CFRelease(decoded);
    return image;
}

// Map EXIF's top-left orientations to Quartz's bottom-left drawing space.
// Orientations 5..8 swap the output axes. All transforms are pixel-aligned.
static CGAffineTransform exif_transform(size_t orientation, CGFloat w, CGFloat h) {
    switch (orientation) {
        case 2: return CGAffineTransformMake(-1,  0,  0,  1, w, 0);
        case 3: return CGAffineTransformMake(-1,  0,  0, -1, w, h);
        case 4: return CGAffineTransformMake( 1,  0,  0, -1, 0, h);
        case 5: return CGAffineTransformMake( 0, -1, -1,  0, h, w);
        case 6: return CGAffineTransformMake( 0, -1,  1,  0, 0, w);
        case 7: return CGAffineTransformMake( 0,  1,  1,  0, 0, 0);
        case 8: return CGAffineTransformMake( 0,  1, -1,  0, h, 0);
        default: return CGAffineTransformIdentity;
    }
}

static uint8_t *copy_rgba(CGImageRef image, size_t orientation) {
    size_t iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
    bool swap = orientation >= 5 && orientation <= 8;
    size_t w = swap ? ih : iw, h = swap ? iw : ih;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return NULL;
    uint8_t *pixels = calloc(w * h, 4);
    CGContextRef ctx = pixels ? CGBitmapContextCreate(pixels, w, h, 8, 4 * w, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    CGColorSpaceRelease(space);
    if (!ctx) {
        free(pixels);
        return NULL;
    }
    CGContextSetBlendMode(ctx, kCGBlendModeCopy);
    CGContextConcatCTM(ctx, exif_transform(orientation, iw, ih));
    CGContextDrawImage(ctx, CGRectMake(0, 0, iw, ih), image);
    CGContextRelease(ctx);

    // The renderer takes straight-alpha sRGB. Round to nearest and saturate
    // any channels that exceed alpha after color conversion.
    for (size_t i = 0; i < w * h * 4; i += 4) {
        uint8_t *p = pixels + i;
        unsigned a = p[3];
        if (a == 255) continue;
        if (!a) {
            p[0] = p[1] = p[2] = 0;
            continue;
        }
        for (int j = 0; j < 3; ++j) {
            unsigned v = (p[j] * 255u + a / 2) / a;
            p[j] = (uint8_t)(v > 255 ? 255 : v);
        }
    }
    job.width = w;
    job.height = h;
    return pixels;
}

static void decode(void *path) {
    CFDataRef data = read_image(path);
    free(path);
    CGImageSourceRef src = data ? CGImageSourceCreateWithData(data, NULL) : NULL;
    if (data) CFRelease(data);
    if (src) {
        size_t orientation;
        CGImageRef image = first_frame(src, &orientation);
        if (image) {
            job.pixels = copy_rgba(image, orientation);
            CGImageRelease(image);
        }
        CFRelease(src);
    }
    atomic_store_explicit(&job.done, true, memory_order_release);
}

uint64_t aorta_wic_begin(const char *path, uint64_t len) {
    if (job.active || !path || !len || len > 131072 || memchr(path, 0, len)) return 0;
    char *copy = strndup(path, len);
    if (!copy) return 0;
    free(job.pixels); // A previously polled result may have been abandoned.
    job.pixels = NULL;
    job.active = true;
    atomic_store_explicit(&job.done, false, memory_order_relaxed);
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), copy, decode);
    return 1;
}

uint64_t aorta_wic_poll(void) {
    if (!job.active) return 1;
    if (!atomic_load_explicit(&job.done, memory_order_acquire)) return 0;
    job.active = false;
    return job.pixels ? ((uint64_t)job.width << 32) | job.height : 1;
}

uint64_t aorta_wic_take(uint8_t *dst, uint64_t len) {
    if (job.active || !job.pixels) return 0;
    bool ok = dst && len == job.width * job.height * 4;
    if (ok) memcpy(dst, job.pixels, len);
    free(job.pixels);
    job.pixels = NULL;
    return ok;
}
