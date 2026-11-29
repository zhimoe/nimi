#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "nowplaying.h"

typedef HANDLE HSTRING;

typedef HRESULT (WINAPI *RoInitializeFn)(int);
typedef void (WINAPI *RoUninitializeFn)(void);
typedef HRESULT (WINAPI *RoGetActivationFactoryFn)(HSTRING, REFIID, void **);
typedef HRESULT (WINAPI *RoActivateInstanceFn)(HSTRING, void **);
typedef HRESULT (WINAPI *WindowsCreateStringFn)(LPCWSTR, UINT32, HSTRING *);
typedef HRESULT (WINAPI *WindowsDeleteStringFn)(HSTRING);
typedef HRESULT (WINAPI *CreateRandomAccessStreamOverStreamFn)(IStream *, int, REFIID, void **);

typedef struct { void **lpVtbl; } ComObj;

static const GUID kIID_IUnknown =
    {0x00000000, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const GUID kIID_IAgileObject =
    {0x94ea2b94, 0xe9cc, 0x49e0, {0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90}};
static const GUID kIID_SMTCInterop =
    {0xddb0472d, 0xc911, 0x4a1f, {0x86, 0xd9, 0xdc, 0x3d, 0x71, 0xa9, 0x5f, 0x5a}};
static const GUID kIID_SMTC =
    {0x99fa3ff4, 0x1742, 0x42a6, {0x90, 0x2e, 0x08, 0x7d, 0x41, 0xf9, 0x65, 0xec}};
static const GUID kIID_SMTC2 =
    {0xea98d2f6, 0x7f3c, 0x4af2, {0xa5, 0x86, 0x72, 0x88, 0x98, 0x08, 0xef, 0xb1}};
static const GUID kIID_MusicProperties2 =
    {0x00368462, 0x97d3, 0x44b9, {0xb0, 0x0f, 0x00, 0x8a, 0xfc, 0xef, 0xaf, 0x18}};
static const GUID kIID_TimelineProperties =
    {0x5125316a, 0xc3a2, 0x475b, {0x85, 0x07, 0x93, 0x53, 0x4d, 0xc8, 0x8f, 0x15}};
static const GUID kIID_RandomAccessStream =
    {0x905a0fe1, 0xbc53, 0x11df, {0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda}};
static const GUID kIID_RandomAccessStreamRefStatics =
    {0x857309dc, 0x3fbf, 0x4e7d, {0x98, 0x6f, 0xef, 0x3b, 0x1a, 0x07, 0xa9, 0x64}};
static const GUID kIID_ButtonPressedHandler =
    {0x0557e996, 0x7b23, 0x5bae, {0xaa, 0x81, 0xea, 0x0d, 0x67, 0x11, 0x43, 0xa4}};
static const GUID kIID_PositionChangeHandler =
    {0x44e34f15, 0xbdc0, 0x50a7, {0xac, 0xe4, 0x39, 0xe9, 0x1f, 0xb7, 0x53, 0xf1}};

enum {
    CMD_PLAY = 0,
    CMD_PAUSE = 1,
    CMD_TOGGLE = 2,
    CMD_STOP = 3,
    CMD_NEXT = 4,
    CMD_PREVIOUS = 5,
    CMD_SEEK = 6
};

typedef struct {
    int cmd;
    double pos;
} QueuedMediaCmd;

static SRWLOCK g_cmd_lock = SRWLOCK_INIT;
static unsigned int g_command_mask;
static QueuedMediaCmd g_cmds[32];
static int g_cmd_head = 0;
static int g_cmd_tail = 0;
static HWND g_dispatch_hwnd = NULL;

static HMODULE g_combase = NULL;
static HMODULE g_shcore = NULL;
static RoInitializeFn pRoInitialize;
static RoUninitializeFn pRoUninitialize;
static int g_ro_initialized;
static RoGetActivationFactoryFn pRoGetActivationFactory = NULL;
static RoActivateInstanceFn pRoActivateInstance = NULL;
static WindowsCreateStringFn pWindowsCreateString = NULL;
static WindowsDeleteStringFn pWindowsDeleteString = NULL;
static CreateRandomAccessStreamOverStreamFn pCreateRasOverStream = NULL;
static int g_winrt_probed = 0;

static HWND g_smtc_hwnd = NULL;
static void *g_smtc = NULL;
static void *g_smtc2 = NULL;
static int64_t g_button_token, g_seek_token;
static int g_seek_registered;

static void enqueue_media_cmd(int cmd, double pos) {
    AcquireSRWLockExclusive(&g_cmd_lock);
    if ((cmd == CMD_PLAY || cmd == CMD_PAUSE) &&
        !(g_command_mask & (1u << cmd)) && (g_command_mask & (1u << CMD_TOGGLE))) {
        cmd = CMD_TOGGLE;
    }
    int next = (g_cmd_tail + 1) % 32;
    if (g_dispatch_hwnd && (g_command_mask & (1u << cmd)) && next != g_cmd_head) {
        g_cmds[g_cmd_tail].cmd = cmd;
        g_cmds[g_cmd_tail].pos = pos;
        g_cmd_tail = next;
    }
    HWND target = g_dispatch_hwnd;
    ReleaseSRWLockExclusive(&g_cmd_lock);
    if (target) {
        PostMessageW(target, NIMI_MEDIA_READY, 0, 0);
    }
}

int nimi_smtc_pop_command(int *out_cmd, double *out_position_sec) {
    int ok = 0;
    AcquireSRWLockExclusive(&g_cmd_lock);
    if (g_cmd_head != g_cmd_tail) {
        if (out_cmd) *out_cmd = g_cmds[g_cmd_head].cmd;
        if (out_position_sec) *out_position_sec = g_cmds[g_cmd_head].pos;
        g_cmd_head = (g_cmd_head + 1) % 32;
        ok = 1;
    }
    ReleaseSRWLockExclusive(&g_cmd_lock);
    return ok;
}

static void com_release(void *obj) {
    if (obj) {
        typedef ULONG (STDMETHODCALLTYPE *RelFn)(void *);
        ((RelFn)(((ComObj *)obj)->lpVtbl[2]))(obj);
    }
}

static void *com_qi(void *obj, const GUID *iid) {
    if (!obj) return NULL;
    typedef HRESULT (STDMETHODCALLTYPE *QiFn)(void *, REFIID, void **);
    void *out = NULL;
    if (SUCCEEDED(((QiFn)(((ComObj *)obj)->lpVtbl[0]))(obj, iid, &out))) {
        return out;
    }
    return NULL;
}

static int ensure_winrt(void) {
    if (g_winrt_probed) {
        return pRoGetActivationFactory != NULL;
    }
    g_winrt_probed = 1;
    g_combase = LoadLibraryW(L"combase.dll");
    if (!g_combase) return 0;
    pRoInitialize = (RoInitializeFn)GetProcAddress(g_combase, "RoInitialize");
    pRoUninitialize = (RoUninitializeFn)GetProcAddress(g_combase, "RoUninitialize");
    pRoGetActivationFactory = (RoGetActivationFactoryFn)
        GetProcAddress(g_combase, "RoGetActivationFactory");
    pRoActivateInstance = (RoActivateInstanceFn)
        GetProcAddress(g_combase, "RoActivateInstance");
    pWindowsCreateString = (WindowsCreateStringFn)
        GetProcAddress(g_combase, "WindowsCreateString");
    pWindowsDeleteString = (WindowsDeleteStringFn)
        GetProcAddress(g_combase, "WindowsDeleteString");
    if (!pRoInitialize || !pRoUninitialize || !pRoGetActivationFactory || !pRoActivateInstance ||
        !pWindowsCreateString || !pWindowsDeleteString) {
        pRoGetActivationFactory = NULL;
        return 0;
    }
    g_shcore = LoadLibraryW(L"shcore.dll");
    if (g_shcore) {
        pCreateRasOverStream = (CreateRandomAccessStreamOverStreamFn)
            GetProcAddress(g_shcore, "CreateRandomAccessStreamOverStream");
    }
    return 1;
}

static HSTRING make_hstring(const wchar_t *s) {
    if (!s || !*s || !pWindowsCreateString) return NULL;
    HSTRING h = NULL;
    if (FAILED(pWindowsCreateString(s, (UINT32)wcslen(s), &h))) return NULL;
    return h;
}

static void free_hstring(HSTRING h) {
    if (h && pWindowsDeleteString) pWindowsDeleteString(h);
}

static void *activate_factory(const wchar_t *class_name, const GUID *iid) {
    HSTRING hs = make_hstring(class_name);
    if (!hs) return NULL;
    void *factory = NULL;
    HRESULT hr = pRoGetActivationFactory(hs, iid, &factory);
    free_hstring(hs);
    return SUCCEEDED(hr) ? factory : NULL;
}

static void *activate_instance(const wchar_t *class_name) {
    HSTRING hs = make_hstring(class_name);
    if (!hs) return NULL;
    void *inst = NULL;
    HRESULT hr = pRoActivateInstance(hs, &inst);
    free_hstring(hs);
    return SUCCEEDED(hr) ? inst : NULL;
}

/* --- Agile COM event delegates for SMTC ButtonPressed & Seek ------------ */

typedef struct SmtcDelegate {
    void **lpVtbl;
    LONG refs;
    int is_seek;
} SmtcDelegate;

static HRESULT STDMETHODCALLTYPE delegate_qi(void *self, REFIID riid, void **out) {
    if (!out) return E_POINTER;
    SmtcDelegate *d = (SmtcDelegate *)self;
    if (IsEqualIID(riid, &kIID_IUnknown) ||
        IsEqualIID(riid, &kIID_IAgileObject) ||
        (!d->is_seek && IsEqualIID(riid, &kIID_ButtonPressedHandler)) ||
        (d->is_seek && IsEqualIID(riid, &kIID_PositionChangeHandler))) {
        *out = self;
        InterlockedIncrement(&d->refs);
        return S_OK;
    }
    *out = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE delegate_addref(void *self) {
    return (ULONG)InterlockedIncrement(&((SmtcDelegate *)self)->refs);
}

static ULONG STDMETHODCALLTYPE delegate_release(void *self) {
    SmtcDelegate *d = (SmtcDelegate *)self;
    ULONG r = (ULONG)InterlockedDecrement(&d->refs);
    if (r == 0) free(d);
    return r;
}

static HRESULT STDMETHODCALLTYPE button_invoke(void *self, void *sender, void *args) {
    (void)self;
    (void)sender;
    if (!args) return S_OK;
    typedef HRESULT (STDMETHODCALLTYPE *GetBtnFn)(void *, int32_t *);
    int32_t btn = -1;
    if (SUCCEEDED(((GetBtnFn)(((ComObj *)args)->lpVtbl[6]))(args, &btn))) {
        switch (btn) {
        case 0: enqueue_media_cmd(CMD_PLAY, 0.0); break;
        case 1: enqueue_media_cmd(CMD_PAUSE, 0.0); break;
        case 2: enqueue_media_cmd(CMD_STOP, 0.0); break;
        case 6: enqueue_media_cmd(CMD_NEXT, 0.0); break;
        case 7: enqueue_media_cmd(CMD_PREVIOUS, 0.0); break;
        default: break;
        }
    }
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE seek_invoke(void *self, void *sender, void *args) {
    (void)self;
    (void)sender;
    if (!args) return S_OK;
    typedef HRESULT (STDMETHODCALLTYPE *GetPosFn)(void *, int64_t *);
    int64_t ticks_100ns = 0;
    if (SUCCEEDED(((GetPosFn)(((ComObj *)args)->lpVtbl[6]))(args, &ticks_100ns))) {
        double sec = (double)ticks_100ns / 10000000.0;
        if (sec < 0.0) sec = 0.0;
        enqueue_media_cmd(CMD_SEEK, sec);
    }
    return S_OK;
}

static void *g_button_vtbl[4] = {
    (void *)delegate_qi, (void *)delegate_addref,
    (void *)delegate_release, (void *)button_invoke
};

static void *g_seek_vtbl[4] = {
    (void *)delegate_qi, (void *)delegate_addref,
    (void *)delegate_release, (void *)seek_invoke
};

static SmtcDelegate *create_delegate(int is_seek) {
    SmtcDelegate *d = (SmtcDelegate *)calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->lpVtbl = is_seek ? g_seek_vtbl : g_button_vtbl;
    d->refs = 1;
    d->is_seek = is_seek;
    return d;
}

static HRESULT ensure_smtc(void) {
    if (g_smtc) return S_OK;
    if (!ensure_winrt()) return E_NOTIMPL;
    if (!g_ro_initialized) {
        HRESULT hr = pRoInitialize(0); /* RO_INIT_SINGLETHREADED */
        if (FAILED(hr)) return hr;
        g_ro_initialized = 1;
    }

    /* GetForWindow requires a top-level HWND. Keep it independent of app windows. */
    if (!g_smtc_hwnd) {
        g_smtc_hwnd = CreateWindowExW(
            WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            L"STATIC", L"NimiMediaHost", WS_POPUP,
            0, 0, 0, 0, NULL, NULL, GetModuleHandleW(NULL), NULL);
        if (!g_smtc_hwnd) return HRESULT_FROM_WIN32(GetLastError());
    }

    void *interop = activate_factory(
        L"Windows.Media.SystemMediaTransportControls", &kIID_SMTCInterop);
    if (!interop) return E_NOINTERFACE;

    typedef HRESULT (STDMETHODCALLTYPE *GetForWindowFn)(void *, HWND, REFIID, void **);
    void *controls = NULL;
    HRESULT hr = ((GetForWindowFn)(((ComObj *)interop)->lpVtbl[6]))(
        interop, g_smtc_hwnd, &kIID_SMTC, &controls);
    com_release(interop);
    if (FAILED(hr)) return hr;
    if (!controls) return E_NOINTERFACE;

    typedef HRESULT (STDMETHODCALLTYPE *AddHandlerFn)(void *, void *, int64_t *);
    SmtcDelegate *button = create_delegate(0);
    if (!button) {
        com_release(controls);
        return E_OUTOFMEMORY;
    }
    hr = ((AddHandlerFn)(((ComObj *)controls)->lpVtbl[32]))(controls, button, &g_button_token);
    delegate_release(button);
    if (FAILED(hr)) {
        com_release(controls);
        return hr;
    }

    g_smtc2 = com_qi(controls, &kIID_SMTC2);
    if (g_smtc2) {
        SmtcDelegate *seek = create_delegate(1);
        if (seek) {
            hr = ((AddHandlerFn)(((ComObj *)g_smtc2)->lpVtbl[13]))(g_smtc2, seek, &g_seek_token);
            g_seek_registered = SUCCEEDED(hr);
            delegate_release(seek);
        }
    }
    g_smtc = controls;
    return S_OK;
}

static void *create_thumbnail_ref(const uint8_t *artwork, size_t len) {
    if (!artwork || len == 0 || !pCreateRasOverStream) return NULL;
    HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, len);
    if (!mem) return NULL;
    void *locked = GlobalLock(mem);
    if (!locked) {
        GlobalFree(mem);
        return NULL;
    }
    memcpy(locked, artwork, len);
    GlobalUnlock(mem);
    IStream *stream = NULL;
    if (FAILED(CreateStreamOnHGlobal(mem, TRUE, &stream)) || !stream) {
        GlobalFree(mem);
        return NULL;
    }
    void *ras = NULL;
    HRESULT hr = pCreateRasOverStream(stream, 0, &kIID_RandomAccessStream, &ras);
    IStream_Release(stream);
    if (FAILED(hr) || !ras) return NULL;

    void *statics = activate_factory(
        L"Windows.Storage.Streams.RandomAccessStreamReference",
        &kIID_RandomAccessStreamRefStatics);
    if (!statics) {
        com_release(ras);
        return NULL;
    }
    typedef HRESULT (STDMETHODCALLTYPE *CreateFromStreamFn)(void *, void *, void **);
    void *streamRef = NULL;
    ((CreateFromStreamFn)(((ComObj *)statics)->lpVtbl[8]))(statics, ras, &streamRef);
    com_release(statics);
    com_release(ras);
    return streamRef;
}

int32_t nimi_smtc_set(void *dispatch_hwnd, const wchar_t *title, const wchar_t *artist,
                   const wchar_t *album, const uint8_t *artwork, size_t artwork_len,
                   double duration_sec, double position_sec, int playing,
                   unsigned int command_mask) {
    HRESULT hr = ensure_smtc();
    if (FAILED(hr)) return hr;
    AcquireSRWLockExclusive(&g_cmd_lock);
    g_dispatch_hwnd = (HWND)dispatch_hwnd;
    g_command_mask = command_mask;
    ReleaseSRWLockExclusive(&g_cmd_lock);

    void *c = g_smtc;

    typedef HRESULT (STDMETHODCALLTYPE *PutIntFn)(void *, int32_t);
    typedef HRESULT (STDMETHODCALLTYPE *PutBoolFn)(void *, uint8_t);
    typedef HRESULT (STDMETHODCALLTYPE *GetObjFn)(void *, void **);
    typedef HRESULT (STDMETHODCALLTYPE *PutObjFn)(void *, void *);
    typedef HRESULT (STDMETHODCALLTYPE *PutHStrFn)(void *, HSTRING);
    typedef HRESULT (STDMETHODCALLTYPE *VoidFn)(void *);

    hr = ((PutBoolFn)(((ComObj *)c)->lpVtbl[11]))(c, 1); /* put_IsEnabled(true) */
    if (FAILED(hr)) return hr;
    /* MediaPlaybackStatus: Playing=3, Paused=4 */
    ((PutIntFn)(((ComObj *)c)->lpVtbl[7]))(c, playing ? 3 : 4);

    int allowPlay = ((command_mask & (1u << CMD_PLAY)) ||
                     (command_mask & (1u << CMD_TOGGLE))) ? 1 : 0;
    int allowPause = ((command_mask & (1u << CMD_PAUSE)) ||
                      (command_mask & (1u << CMD_TOGGLE))) ? 1 : 0;
    ((PutBoolFn)(((ComObj *)c)->lpVtbl[13]))(c, (uint8_t)allowPlay);
    ((PutBoolFn)(((ComObj *)c)->lpVtbl[17]))(c, (uint8_t)allowPause);
    ((PutBoolFn)(((ComObj *)c)->lpVtbl[15]))(c, (uint8_t)((command_mask & (1u << CMD_STOP)) ? 1 : 0));
    ((PutBoolFn)(((ComObj *)c)->lpVtbl[27]))(c, (uint8_t)((command_mask & (1u << CMD_NEXT)) ? 1 : 0));
    ((PutBoolFn)(((ComObj *)c)->lpVtbl[25]))(c, (uint8_t)((command_mask & (1u << CMD_PREVIOUS)) ? 1 : 0));

    void *updater = NULL;
    if (SUCCEEDED(((GetObjFn)(((ComObj *)c)->lpVtbl[8]))(c, &updater)) && updater) {
        ((PutIntFn)(((ComObj *)updater)->lpVtbl[7]))(updater, 1); /* MediaPlaybackType_Music = 1 */
        void *music = NULL;
        if (SUCCEEDED(((GetObjFn)(((ComObj *)updater)->lpVtbl[12]))(updater, &music)) && music) {
            HSTRING hTitle = make_hstring(title ? title : L"");
            HSTRING hArtist = make_hstring(artist ? artist : L"");
            ((PutHStrFn)(((ComObj *)music)->lpVtbl[7]))(music, hTitle);
            ((PutHStrFn)(((ComObj *)music)->lpVtbl[11]))(music, hArtist);
            free_hstring(hTitle);
            free_hstring(hArtist);

            void *music2 = com_qi(music, &kIID_MusicProperties2);
            if (music2) {
                HSTRING hAlbum = make_hstring(album ? album : L"");
                ((PutHStrFn)(((ComObj *)music2)->lpVtbl[7]))(music2, hAlbum);
                free_hstring(hAlbum);
                com_release(music2);
            }
            com_release(music);
        }
        void *thumb = create_thumbnail_ref(artwork, artwork_len);
        ((PutObjFn)(((ComObj *)updater)->lpVtbl[11]))(updater, thumb);
        com_release(thumb);
        ((VoidFn)(((ComObj *)updater)->lpVtbl[17]))(updater); /* Update() */
        com_release(updater);
    }

    if (g_smtc2) {
        void *tlObj = activate_instance(
            L"Windows.Media.SystemMediaTransportControlsTimelineProperties");
        if (tlObj) {
            void *tl = com_qi(tlObj, &kIID_TimelineProperties);
            if (tl) {
                typedef HRESULT (STDMETHODCALLTYPE *PutI64Fn)(void *, int64_t);
                int64_t endTicks = duration_sec > 0.0
                    ? (int64_t)(duration_sec * 10000000.0) : 0;
                int64_t posTicks = position_sec > 0.0
                    ? (int64_t)(position_sec * 10000000.0) : 0;
                ((PutI64Fn)(((ComObj *)tl)->lpVtbl[9]))(tl, endTicks);
                if (command_mask & (1u << CMD_SEEK)) {
                    ((PutI64Fn)(((ComObj *)tl)->lpVtbl[13]))(tl, endTicks);
                }
                ((PutI64Fn)(((ComObj *)tl)->lpVtbl[15]))(tl, posTicks);
                ((PutObjFn)(((ComObj *)g_smtc2)->lpVtbl[12]))(g_smtc2, tl);
                com_release(tl);
            }
            com_release(tlObj);
        }
        typedef HRESULT (STDMETHODCALLTYPE *PutDoubleFn)(void *, double);
        ((PutDoubleFn)(((ComObj *)g_smtc2)->lpVtbl[11]))(g_smtc2, playing ? 1.0 : 0.0);
    }
    return S_OK;
}

void nimi_smtc_clear(void) {
    AcquireSRWLockExclusive(&g_cmd_lock);
    g_dispatch_hwnd = NULL;
    g_command_mask = 0;
    g_cmd_head = g_cmd_tail = 0;
    ReleaseSRWLockExclusive(&g_cmd_lock);
    if (!g_smtc) return;
    typedef HRESULT (STDMETHODCALLTYPE *PutIntFn)(void *, int32_t);
    typedef HRESULT (STDMETHODCALLTYPE *PutBoolFn)(void *, uint8_t);
    typedef HRESULT (STDMETHODCALLTYPE *GetObjFn)(void *, void **);
    typedef HRESULT (STDMETHODCALLTYPE *VoidFn)(void *);
    void *updater = NULL;
    if (SUCCEEDED(((GetObjFn)(((ComObj *)g_smtc)->lpVtbl[8]))(g_smtc, &updater)) &&
        updater) {
        ((VoidFn)(((ComObj *)updater)->lpVtbl[16]))(updater); /* ClearAll */
        ((VoidFn)(((ComObj *)updater)->lpVtbl[17]))(updater); /* Update */
        com_release(updater);
    }
    ((PutIntFn)(((ComObj *)g_smtc)->lpVtbl[7]))(g_smtc, 0); /* Closed */
    ((PutBoolFn)(((ComObj *)g_smtc)->lpVtbl[11]))(g_smtc, 0);
}

void nimi_smtc_shutdown(void) {
    nimi_smtc_clear();
    typedef HRESULT (STDMETHODCALLTYPE *RemoveHandlerFn)(void *, int64_t);
    if (g_seek_registered) {
        ((RemoveHandlerFn)(((ComObj *)g_smtc2)->lpVtbl[14]))(g_smtc2, g_seek_token);
        g_seek_registered = 0;
    }
    if (g_smtc) {
        ((RemoveHandlerFn)(((ComObj *)g_smtc)->lpVtbl[33]))(g_smtc, g_button_token);
    }
    com_release(g_smtc2);
    g_smtc2 = NULL;
    com_release(g_smtc);
    g_smtc = NULL;
    if (g_smtc_hwnd) {
        DestroyWindow(g_smtc_hwnd);
        g_smtc_hwnd = NULL;
    }
    if (g_ro_initialized) {
        pRoUninitialize();
        g_ro_initialized = 0;
    }
}
