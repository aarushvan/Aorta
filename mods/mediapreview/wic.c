// Single foreground preview. Only the UI thread calls begin/poll/take.
// A completed thread handle is the publication fence for the decoded pixels.
#define COBJMACROS
#include <windows.h>
#include <wincodec.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static struct {
    HANDLE thread;
    WCHAR path[32768];
    BYTE *pixels;
    UINT width, height;
} job;

// Decode the same bounded bytes that were checked, even if the path is
// replaced or the file is truncated while the preview is loading.
static BYTE *read_image(const WCHAR *path, DWORD *length) {
    const DWORD max_bytes = 67108864;
    HANDLE file = CreateFileW(path, GENERIC_READ,
                             FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                             NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (file == INVALID_HANDLE_VALUE) return NULL;
    BY_HANDLE_FILE_INFORMATION info;
    BYTE *bytes = NULL;
    if (GetFileType(file) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(file, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
        info.nFileSizeHigh || !info.nFileSizeLow || info.nFileSizeLow > max_bytes) goto done;
    bytes = malloc(info.nFileSizeLow);
    if (!bytes) goto done;
    for (DWORD pos = 0; pos < info.nFileSizeLow;) {
        DWORD count = 0;
        if (!ReadFile(file, bytes + pos, info.nFileSizeLow - pos, &count, NULL) || !count) {
            free(bytes);
            bytes = NULL;
            goto done;
        }
        pos += count;
    }
    *length = info.nFileSizeLow;
done:
    CloseHandle(file);
    return bytes;
}

static DWORD WINAPI decode(void *unused) {
    IWICImagingFactory *factory = NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *converter = NULL;
    UINT w = 0, h = 0;
    BYTE *pixels = NULL;
    DWORD length = 0;
    BYTE *bytes = read_image(job.path, &length);
    if (!bytes) return 0;
    if (FAILED(CoInitializeEx(NULL, COINIT_MULTITHREADED))) {
        free(bytes);
        return 0;
    }
#define CHECK(call) if (FAILED(call)) goto cleanup
    CHECK(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
                           &IID_IWICImagingFactory, (void **)&factory));
    CHECK(IWICImagingFactory_CreateStream(factory, &stream));
    CHECK(IWICStream_InitializeFromMemory(stream, bytes, length));
    CHECK(IWICImagingFactory_CreateDecoderFromStream(factory, (IStream *)stream, NULL,
                                                      WICDecodeMetadataCacheOnDemand, &decoder));
    CHECK(IWICBitmapDecoder_GetFrame(decoder, 0, &frame));
    CHECK(IWICBitmapFrameDecode_GetSize(frame, &w, &h));
    if (!w || !h || w > 16384 || h > 16384 || (uint64_t)w*h > 16777216) goto cleanup;
    CHECK(IWICImagingFactory_CreateFormatConverter(factory, &converter));
    CHECK(IWICFormatConverter_Initialize(converter, (IWICBitmapSource *)frame,
          &GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, NULL, 0, WICBitmapPaletteTypeCustom));
    pixels = malloc(w*h*4);
    if (!pixels) goto cleanup;
    CHECK(IWICFormatConverter_CopyPixels(converter, NULL, w*4, w*h*4, pixels));
    job.pixels = pixels;
    job.width = w;
    job.height = h;
    pixels = NULL;
cleanup:
    free(pixels);
    if (converter) IWICFormatConverter_Release(converter);
    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (stream) IWICStream_Release(stream);
    if (factory) IWICImagingFactory_Release(factory);
    CoUninitialize();
    free(bytes);
    return 0;
}

uint64_t aorta_wic_begin(const char *path, uint64_t len) {
    if (job.thread || !path || !len || len > 131072 || memchr(path, 0, len)) return 0;
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, (int)len, job.path, 32767);
    if (!n) return 0;
    job.path[n] = 0;
    // A completed result may be abandoned when the user switches tabs. Do not
    // publish its pixels again if the following decode fails.
    free(job.pixels);
    job.pixels = NULL;
    job.thread = CreateThread(NULL, 0, decode, NULL, 0, NULL);
    return job.thread != NULL;
}

uint64_t aorta_wic_poll(void) {
    if (!job.thread) return 1;
    if (WaitForSingleObject(job.thread, 0) != WAIT_OBJECT_0) return 0;
    CloseHandle(job.thread);
    job.thread = NULL;
    return job.pixels ? ((uint64_t)job.width << 32) | job.height : 1;
}

uint64_t aorta_wic_take(BYTE *dst, uint64_t len) {
    if (job.thread || !job.pixels) return 0;
    uint64_t size = (uint64_t)job.width * job.height * 4;
    int ok = dst && len == size;
    if (ok) memcpy(dst, job.pixels, size);
    free(job.pixels);
    job.pixels = NULL;
    return ok;
}
