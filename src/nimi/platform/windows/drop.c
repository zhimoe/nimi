#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <stdlib.h>
#include "drop.h"

static const wchar_t drop_property[] = L"Nimi.DropTarget";

typedef struct {
    IDropTarget iface;
    LONG refs;
    HWND window;
    NimiDrop callback;
    int supported;
} FileDrop;

static ULONG STDMETHODCALLTYPE add_ref(IDropTarget *self) {
    return (ULONG)InterlockedIncrement(&((FileDrop *)self)->refs);
}
static ULONG STDMETHODCALLTYPE release(IDropTarget *self) {
    ULONG refs = (ULONG)InterlockedDecrement(&((FileDrop *)self)->refs);
    if (!refs) free(self);
    return refs;
}
static HRESULT STDMETHODCALLTYPE query(IDropTarget *self, REFIID iid, void **out) {
    *out = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_IDropTarget))
        return E_NOINTERFACE;
    *out = self;
    add_ref(self);
    return S_OK;
}

static FORMATETC data_format(UINT type) {
    FORMATETC fmt = {(CLIPFORMAT)type, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    return fmt;
}
static int supports(IDataObject *data, UINT type) {
    if (!type) return 0;
    FORMATETC fmt = data_format(type);
    return IDataObject_QueryGetData(data, &fmt) == S_OK;
}
static wchar_t *get_text(IDataObject *data, UINT type, STGMEDIUM *storage) {
    if (!type) return NULL;
    FORMATETC fmt = data_format(type);
    if (FAILED(IDataObject_GetData(data, &fmt, storage))) return NULL;
    wchar_t *text = GlobalLock(storage->hGlobal);
    if (text && !wmemchr(text, 0, GlobalSize(storage->hGlobal) / sizeof(wchar_t))) {
        GlobalUnlock(storage->hGlobal);
        return NULL;
    }
    return text;
}

void nimi_file_items(void *files, NimiFileItem callback, void *context) {
    if (!files || !callback) return;
    UINT count = DragQueryFileW((HDROP)files, 0xffffffff, NULL, 0);
    for (UINT i = 0; i < count; ++i) {
        UINT length = DragQueryFileW((HDROP)files, i, NULL, 0);
        if (!length || length > 32767) continue;
        wchar_t *path = malloc((length + 1) * sizeof(wchar_t));
        if (!path) return;
        if (DragQueryFileW((HDROP)files, i, path, length + 1) == length)
            callback(context, path);
        free(path);
    }
}

static HRESULT STDMETHODCALLTYPE enter(IDropTarget *self, IDataObject *data,
        DWORD keys, POINTL point, DWORD *effect) {
    FileDrop *drop = (FileDrop *)self;
    drop->supported = supports(data, CF_HDROP) || supports(data, CF_UNICODETEXT) ||
        supports(data, RegisterClipboardFormatW(L"UniformResourceLocatorW"));
    *effect = drop->supported ? *effect & DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE over(IDropTarget *self, DWORD keys, POINTL point, DWORD *effect) {
    *effect = ((FileDrop *)self)->supported ? *effect & DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE leave(IDropTarget *self) {
    ((FileDrop *)self)->supported = 0;
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE drop_data(IDropTarget *self, IDataObject *data,
        DWORD keys, POINTL point, DWORD *effect) {
    if (!(*effect & DROPEFFECT_COPY)) return S_OK;
    FileDrop *drop = (FileDrop *)self;
    FORMATETC fmt = data_format(CF_HDROP);
    STGMEDIUM files = {0}, url = {0}, text = {0};
    IDataObject_GetData(data, &fmt, &files);
    wchar_t *link = get_text(data, RegisterClipboardFormatW(L"UniformResourceLocatorW"), &url);
    wchar_t *value = get_text(data, CF_UNICODETEXT, &text);
    int accepted = drop->callback(drop->window, files.hGlobal, link, value);
    if (value) GlobalUnlock(text.hGlobal);
    if (link) GlobalUnlock(url.hGlobal);
    if (files.tymed) ReleaseStgMedium(&files);
    if (url.tymed) ReleaseStgMedium(&url);
    if (text.tymed) ReleaseStgMedium(&text);
    *effect = accepted ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
}

static IDropTargetVtbl drop_vtbl = {query, add_ref, release, enter, over, leave, drop_data};

int nimi_enable_drop(void *window, NimiDrop callback) {
    if (FAILED(OleInitialize(NULL))) return 0;
    FileDrop *drop = calloc(1, sizeof(*drop));
    if (!drop) { OleUninitialize(); return 0; }
    drop->iface.lpVtbl = &drop_vtbl;
    drop->refs = 1;
    drop->window = window;
    drop->callback = callback;
    HRESULT hr = RegisterDragDrop(window, &drop->iface);
    IDropTarget_Release(&drop->iface);
    if (FAILED(hr)) { OleUninitialize(); return 0; }
    if (!SetPropW(window, drop_property, (HANDLE)1)) {
        RevokeDragDrop(window);
        OleUninitialize();
        return 0;
    }
    return 1;
}

void nimi_disable_drop(void *window) {
    if (RemovePropW(window, drop_property)) {
        RevokeDragDrop(window);
        OleUninitialize();
    }
}
