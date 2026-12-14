#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <stdlib.h>
#include "file_stream.h"

typedef struct {
    IStream iface;
    LONG refs;
    SRWLOCK lock;
    HANDLE file;
    uint64_t begin, length, position;
} FileStream;

static const GUID agile_object_iid =
    {0x94ea2b94, 0xe9cc, 0x49e0, {0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90}};

static HRESULT STDMETHODCALLTYPE file_query(IStream *self, REFIID iid, void **out) {
    if (!out) return E_POINTER;
    *out = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_IStream) &&
        !IsEqualIID(iid, &IID_ISequentialStream) && !IsEqualIID(iid, &agile_object_iid)) {
        return E_NOINTERFACE;
    }
    *out = self;
    IStream_AddRef(self);
    return S_OK;
}

static ULONG STDMETHODCALLTYPE file_addref(IStream *self) {
    return (ULONG)InterlockedIncrement(&((FileStream *)self)->refs);
}

static ULONG STDMETHODCALLTYPE file_release(IStream *self) {
    FileStream *stream = (FileStream *)self;
    ULONG refs = (ULONG)InterlockedDecrement(&stream->refs);
    if (!refs) {
        CloseHandle(stream->file);
        free(stream);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE file_read(IStream *self, void *buffer, ULONG size, ULONG *read) {
    FileStream *stream = (FileStream *)self;
    DWORD count = 0;
    HRESULT hr = S_OK;
    AcquireSRWLockExclusive(&stream->lock);
    uint64_t remaining = stream->position < stream->length
        ? stream->length - stream->position : 0;
    DWORD requested = size < remaining ? size : (DWORD)remaining;
    if (requested) {
        LARGE_INTEGER offset;
        offset.QuadPart = stream->begin + stream->position;
        if (SetFilePointerEx(stream->file, offset, NULL, FILE_BEGIN) &&
            ReadFile(stream->file, buffer, requested, &count, NULL)) {
            stream->position += count;
        } else {
            hr = STG_E_READFAULT;
        }
    }
    ReleaseSRWLockExclusive(&stream->lock);
    if (read) *read = count;
    return FAILED(hr) ? hr : (count == size ? S_OK : S_FALSE);
}

static HRESULT STDMETHODCALLTYPE file_write(IStream *self, const void *data,
                                             ULONG size, ULONG *written) {
    if (written) *written = 0;
    return STG_E_ACCESSDENIED;
}

static HRESULT STDMETHODCALLTYPE file_seek(IStream *self, LARGE_INTEGER move, DWORD origin,
                                            ULARGE_INTEGER *position) {
    FileStream *stream = (FileStream *)self;
    if (origin > STREAM_SEEK_END) return STG_E_INVALIDFUNCTION;
    AcquireSRWLockExclusive(&stream->lock);
    uint64_t base = origin == STREAM_SEEK_SET ? 0 :
                    origin == STREAM_SEEK_CUR ? stream->position : stream->length;
    HRESULT hr = STG_E_INVALIDFUNCTION;
    if (move.QuadPart >= -(int64_t)base && move.QuadPart <= INT64_MAX - (int64_t)base) {
        stream->position = base + move.QuadPart;
        if (position) position->QuadPart = stream->position;
        hr = S_OK;
    }
    ReleaseSRWLockExclusive(&stream->lock);
    return hr;
}

static HRESULT STDMETHODCALLTYPE file_set_size(IStream *self, ULARGE_INTEGER size) {
    return STG_E_ACCESSDENIED;
}

static HRESULT STDMETHODCALLTYPE file_copy(IStream *self, IStream *out, ULARGE_INTEGER size,
                                            ULARGE_INTEGER *read, ULARGE_INTEGER *written) {
    char buffer[65536];
    uint64_t total_read = 0, total_written = 0;
    HRESULT hr = S_OK;
    while (total_read < size.QuadPart) {
        uint64_t remaining = size.QuadPart - total_read;
        ULONG requested = remaining < sizeof(buffer) ? (ULONG)remaining : sizeof(buffer);
        ULONG count = 0, sent = 0;
        hr = IStream_Read(self, buffer, requested, &count);
        if (FAILED(hr) || count == 0) break;
        total_read += count;
        hr = IStream_Write(out, buffer, count, &sent);
        total_written += sent;
        if (FAILED(hr)) break;
        if (sent != count) {
            hr = STG_E_MEDIUMFULL;
            break;
        }
    }
    if (read) read->QuadPart = total_read;
    if (written) written->QuadPart = total_written;
    return hr;
}

static HRESULT STDMETHODCALLTYPE file_commit(IStream *self, DWORD flags) { return S_OK; }
static HRESULT STDMETHODCALLTYPE file_revert(IStream *self) { return STG_E_INVALIDFUNCTION; }
static HRESULT STDMETHODCALLTYPE file_region(IStream *self, ULARGE_INTEGER offset,
                                              ULARGE_INTEGER size, DWORD kind) {
    return STG_E_INVALIDFUNCTION;
}

static HRESULT STDMETHODCALLTYPE file_stat(IStream *self, STATSTG *stat, DWORD flags) {
    if (!stat) return E_POINTER;
    ZeroMemory(stat, sizeof(*stat));
    stat->type = STGTY_STREAM;
    stat->cbSize.QuadPart = ((FileStream *)self)->length;
    stat->grfMode = STGM_READ;
    return S_OK;
}

static IStream *new_stream(HANDLE file, uint64_t offset, uint64_t length, uint64_t position);

static HRESULT STDMETHODCALLTYPE file_clone(IStream *self, IStream **out) {
    if (!out) return E_POINTER;
    *out = NULL;
    FileStream *stream = (FileStream *)self;
    AcquireSRWLockShared(&stream->lock);
    uint64_t position = stream->position;
    ReleaseSRWLockShared(&stream->lock);
    HANDLE copy = ReOpenFile(stream->file, GENERIC_READ,
                             FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, 0);
    if (copy == INVALID_HANDLE_VALUE) return HRESULT_FROM_WIN32(GetLastError());
    *out = new_stream(copy, stream->begin, stream->length, position);
    return *out ? S_OK : E_OUTOFMEMORY;
}

static IStreamVtbl file_vtable = {
    file_query, file_addref, file_release, file_read, file_write, file_seek,
    file_set_size, file_copy, file_commit, file_revert, file_region, file_region,
    file_stat, file_clone
};

static IStream *new_stream(HANDLE file, uint64_t offset, uint64_t length, uint64_t position) {
    FileStream *stream = calloc(1, sizeof(*stream));
    if (!stream) {
        CloseHandle(file);
        return NULL;
    }
    stream->iface.lpVtbl = &file_vtable;
    stream->refs = 1;
    InitializeSRWLock(&stream->lock);
    stream->file = file;
    stream->begin = offset;
    stream->length = length;
    stream->position = position;
    return &stream->iface;
}

IStream *nimi_webview_file_stream(const wchar_t *path, int64_t offset, int64_t length) {
    if (!path || offset < 0 || length < 0 || offset > INT64_MAX - length) return NULL;
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              NULL, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, NULL);
    if (file == INVALID_HANDLE_VALUE) return NULL;
    LARGE_INTEGER size;
    if (!GetFileSizeEx(file, &size) || offset + length > size.QuadPart) {
        CloseHandle(file);
        return NULL;
    }
    return new_stream(file, offset, length, 0);
}
