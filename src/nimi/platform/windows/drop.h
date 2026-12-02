#ifndef NIMI_WINDOWS_DROP_H
#define NIMI_WINDOWS_DROP_H
#include <wchar.h>
typedef void (*NimiFileItem)(void *context, wchar_t *path);
typedef int (*NimiDrop)(void *window, void *files, wchar_t *url, wchar_t *text);
int nimi_enable_drop(void *window, NimiDrop callback);
void nimi_disable_drop(void *window);
void nimi_file_items(void *files, NimiFileItem callback, void *context);
#endif
