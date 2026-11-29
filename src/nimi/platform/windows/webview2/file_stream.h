#ifndef NIMI_WEBVIEW2_FILE_STREAM_H
#define NIMI_WEBVIEW2_FILE_STREAM_H
#include <objidl.h>
#include <stdint.h>

IStream *nimi_webview_file_stream(const wchar_t *path, int64_t offset, int64_t length);
#endif
