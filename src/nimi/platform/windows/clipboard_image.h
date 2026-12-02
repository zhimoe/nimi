#ifndef NIMI_WINDOWS_CLIPBOARD_IMAGE_H
#define NIMI_WINDOWS_CLIPBOARD_IMAGE_H
#include <stddef.h>
#include <windows.h>

HBITMAP nimi_bitmap_from_png(const char *png, size_t length);
int nimi_bitmap_to_png(HBITMAP bitmap, char **png, size_t *length);

#endif
