#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <wincodec.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "clipboard_image.h"

static HRESULT factory_create(IWICImagingFactory **factory) {
    return CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
                            &IID_IWICImagingFactory, (void **)factory);
}

HBITMAP nimi_bitmap_from_png(const char *png, size_t length) {
    if (!length || length > UINT_MAX) return NULL;
    HRESULT apartment = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE) return NULL;
    IWICImagingFactory *factory = NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *converter = NULL;
    HBITMAP bitmap = NULL;
    if (FAILED(factory_create(&factory)) ||
        FAILED(IWICImagingFactory_CreateStream(factory, &stream)) ||
        FAILED(IWICStream_InitializeFromMemory(stream, (BYTE *)png, (DWORD)length)) ||
        FAILED(IWICImagingFactory_CreateDecoderFromStream(factory, (IStream *)stream, NULL,
            WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame)) ||
        FAILED(IWICImagingFactory_CreateFormatConverter(factory, &converter)) ||
        FAILED(IWICFormatConverter_Initialize(converter, (IWICBitmapSource *)frame,
            &GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, NULL, 0,
            WICBitmapPaletteTypeCustom)))
        goto done;
    UINT width = 0, height = 0;
    if (FAILED(IWICFormatConverter_GetSize(converter, &width, &height)) ||
        !width || !height || width > INT_MAX / 4 || height > INT_MAX ||
        width * 4 > UINT_MAX / height)
        goto done;
    BITMAPINFO info = {0};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -(LONG)height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void *pixels = NULL;
    bitmap = CreateDIBSection(NULL, &info, DIB_RGB_COLORS, &pixels, NULL, 0);
    if (bitmap && FAILED(IWICFormatConverter_CopyPixels(converter, NULL, width * 4,
            width * height * 4, pixels))) {
        DeleteObject(bitmap);
        bitmap = NULL;
    }
done:
    if (converter) IWICFormatConverter_Release(converter);
    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (stream) IWICStream_Release(stream);
    if (factory) IWICImagingFactory_Release(factory);
    if (SUCCEEDED(apartment)) CoUninitialize();
    return bitmap;
}

int nimi_bitmap_to_png(HBITMAP bitmap, char **png, size_t *length) {
    HRESULT apartment = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE) return 0;
    IWICImagingFactory *factory = NULL;
    IWICBitmap *image = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *frame = NULL;
    IStream *stream = NULL;
    int success = 0;
    if (FAILED(factory_create(&factory)) ||
        FAILED(IWICImagingFactory_CreateBitmapFromHBITMAP(factory, bitmap, NULL,
            WICBitmapIgnoreAlpha, &image)) ||
        FAILED(CreateStreamOnHGlobal(NULL, TRUE, &stream)) ||
        FAILED(IWICImagingFactory_CreateEncoder(factory, &GUID_ContainerFormatPng,
            NULL, &encoder)) ||
        FAILED(IWICBitmapEncoder_Initialize(encoder, stream, WICBitmapEncoderNoCache)) ||
        FAILED(IWICBitmapEncoder_CreateNewFrame(encoder, &frame, NULL)) ||
        FAILED(IWICBitmapFrameEncode_Initialize(frame, NULL)) ||
        FAILED(IWICBitmapFrameEncode_WriteSource(frame, (IWICBitmapSource *)image, NULL)) ||
        FAILED(IWICBitmapFrameEncode_Commit(frame)) || FAILED(IWICBitmapEncoder_Commit(encoder)))
        goto done;
    HGLOBAL data = NULL;
    STATSTG stats = {0};
    if (SUCCEEDED(GetHGlobalFromStream(stream, &data)) &&
        SUCCEEDED(IStream_Stat(stream, &stats, STATFLAG_NONAME)) &&
        stats.cbSize.QuadPart && stats.cbSize.QuadPart <= PTRDIFF_MAX) {
        size_t size = (size_t)stats.cbSize.QuadPart;
        void *bytes = GlobalLock(data);
        if (bytes) {
            if ((*png = malloc(size))) {
                memcpy(*png, bytes, size);
                *length = size;
                success = 1;
            }
            GlobalUnlock(data);
        }
    }
done:
    if (frame) IWICBitmapFrameEncode_Release(frame);
    if (encoder) IWICBitmapEncoder_Release(encoder);
    if (image) IWICBitmap_Release(image);
    if (stream) IStream_Release(stream);
    if (factory) IWICImagingFactory_Release(factory);
    if (SUCCEEDED(apartment)) CoUninitialize();
    return success;
}
