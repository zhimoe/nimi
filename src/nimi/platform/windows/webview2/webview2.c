#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wincrypt.h>
#include "sdk/WebView2.h"
#include "webview2.h"
#include "file_stream.h"

typedef enum {
    NIMI_PENDING_HTML,
    NIMI_PENDING_URL,
    NIMI_PENDING_EVAL,
    NIMI_PENDING_EVAL_ASYNC
} NimiPendingKind;

typedef struct NimiPending {
    NimiPendingKind kind;
    wchar_t *text;
    wchar_t *base;
    uintptr_t request;
    NimiEvalDone eval_done;
    struct NimiPending *next;
} NimiPending;

struct NimiWebView2 {
    HWND hwnd;
    HMODULE loader;
    ICoreWebView2Environment *environment;
    ICoreWebView2Controller *controller;
    ICoreWebView2 *webview;
    ICoreWebView2_3 *webview3;
    NimiWebView2Callbacks callbacks;
    wchar_t *scheme;
    wchar_t *file_root;
    wchar_t *bridge;
    wchar_t *bridge_script_id;
    int bridge_updating;
    NimiPending *pending_head;
    NimiPending *pending_tail;
    EventRegistrationToken message_token;
    int has_message_token;
    EventRegistrationToken resource_token;
    int has_resource_token;
    ICoreWebView2_4 *download_view;
    EventRegistrationToken navigation_token, popup_token, permission_token, download_token;
    unsigned policy_events;
    int com_initialized;
    float scale;
    int visible;
    int ready;
    int closed;
    int failed;
    wchar_t *inline_document_data;
    LONG refs;
    char error[512];
};

typedef struct NimiEnvHandler {
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler iface;
    LONG ref;
    NimiWebView2 *owner;
} NimiEnvHandler;

typedef struct NimiControllerHandler {
    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler iface;
    LONG ref;
    NimiWebView2 *owner;
} NimiControllerHandler;

typedef struct NimiScriptHandler {
    ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler iface;
    LONG ref;
    NimiWebView2 *owner;
} NimiScriptHandler;

typedef struct NimiMessageHandler {
    ICoreWebView2WebMessageReceivedEventHandler iface;
    LONG ref;
    NimiWebView2 *owner;
} NimiMessageHandler;

typedef struct NimiResourceHandler {
    ICoreWebView2WebResourceRequestedEventHandler iface;
    LONG ref;
    NimiWebView2 *owner;
} NimiResourceHandler;

typedef HRESULT (STDAPICALLTYPE *NimiCreateEnvironment)(
    PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions *,
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *);
typedef HRESULT (STDAPICALLTYPE *NimiGetVersion)(PCWSTR, LPWSTR *);

static void owner_addref(NimiWebView2 *owner) {
    InterlockedIncrement(&owner->refs);
}

static void owner_release(NimiWebView2 *owner);
static void free_pending(NimiWebView2 *owner);

static void set_error(char *buffer, int size, const char *message) {
    if (!buffer || size <= 0) return;
    strncpy(buffer, message ? message : "", (size_t)size - 1);
    buffer[size - 1] = 0;
}

static wchar_t *wide_dup(const wchar_t *text) {
    if (!text) return NULL;
    size_t length = wcslen(text) + 1;
    wchar_t *copy = (wchar_t *)malloc(length * sizeof(wchar_t));
    if (copy) memcpy(copy, text, length * sizeof(wchar_t));
    return copy;
}

static wchar_t *utf8_to_wide(const char *utf8) {
    if (!utf8) return NULL;
    int length = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
    if (length <= 0) return NULL;
    wchar_t *wide = (wchar_t *)calloc((size_t)length, sizeof(wchar_t));
    if (!wide) return NULL;
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wide, length);
    return wide;
}

static char *wide_to_utf8(const wchar_t *text) {
    if (!text) return NULL;
    int length = WideCharToMultiByte(CP_UTF8, 0, text, -1, NULL, 0, NULL, NULL);
    if (length <= 0) return NULL;
    char *utf8 = (char *)calloc((size_t)length, 1);
    if (!utf8) return NULL;
    WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8, length, NULL, NULL);
    return utf8;
}

static void fail(NimiWebView2 *owner, const char *message) {
    if (!owner || owner->failed) return;
    owner->failed = 1;
    set_error(owner->error, (int)sizeof(owner->error), message);
    free_pending(owner);
    if (!owner->closed && owner->callbacks.error) {
        owner->callbacks.error(owner->callbacks.context, owner->error);
    }
}

static int pending_add(NimiWebView2 *owner, NimiPendingKind kind,
                       const wchar_t *text, const wchar_t *base) {
    NimiPending *item = (NimiPending *)calloc(1, sizeof(*item));
    if (!item) return 0;
    item->kind = kind;
    item->text = wide_dup(text);
    item->base = base && *base ? wide_dup(base) : NULL;
    if (!item->text || (base && *base && !item->base)) {
        free(item->text);
        free(item->base);
        free(item);
        return 0;
    }
    if (owner->pending_tail) owner->pending_tail->next = item;
    else owner->pending_head = item;
    owner->pending_tail = item;
    return 1;
}

static wchar_t *translate_url(NimiWebView2 *owner, const wchar_t *url) {
    if (!owner->scheme || !*owner->scheme || !url) return NULL;
    size_t schemeLength = wcslen(owner->scheme);
    if (wcsncmp(url, owner->scheme, schemeLength) != 0) return NULL;
    if (url[schemeLength] != L':' || url[schemeLength + 1] != L'/' ||
        url[schemeLength + 2] != L'/') {
        return NULL;
    }
    const wchar_t *host = url + schemeLength + 3;
    if (wcsncmp(host, L"app", 3) != 0) return NULL;
    const wchar_t *tail = host + 3;
    if (*tail == L'/') tail++;
    else if (*tail != 0) return NULL;
    static const wchar_t prefix[] = L"https://app.local/";
    size_t prefixLength = sizeof(prefix) / sizeof(prefix[0]) - 1;
    size_t tailLength = wcslen(tail);
    wchar_t *result = (wchar_t *)malloc((prefixLength + tailLength + 1) *
                                        sizeof(wchar_t));
    if (!result) return NULL;
    memcpy(result, prefix, prefixLength * sizeof(wchar_t));
    memcpy(result + prefixLength, tail, (tailLength + 1) * sizeof(wchar_t));
    return result;
}

static wchar_t *html_with_base(const wchar_t *html, const wchar_t *base) {
    if (!html) return NULL;
    if (!base || !*base) return wide_dup(html);
    size_t baseLength = wcslen(base);
    size_t htmlLength = wcslen(html);
    size_t capacity = baseLength * 6 + htmlLength + 64;
    wchar_t *result = (wchar_t *)malloc(capacity * sizeof(wchar_t));
    if (!result) return NULL;
    wchar_t *out = result;
    static const wchar_t prefix[] = L"<base href=\"";
    for (size_t i = 0; i < sizeof(prefix) / sizeof(prefix[0]) - 1; i++) {
        *out++ = prefix[i];
    }
    for (size_t i = 0; i < baseLength; i++) {
        wchar_t ch = base[i];
        if (ch == L'&') { memcpy(out, L"&amp;", 5 * sizeof(wchar_t)); out += 5; }
        else if (ch == L'"') { memcpy(out, L"&quot;", 6 * sizeof(wchar_t)); out += 6; }
        else if (ch == L'<') { memcpy(out, L"&lt;", 4 * sizeof(wchar_t)); out += 4; }
        else if (ch == L'>') { memcpy(out, L"&gt;", 4 * sizeof(wchar_t)); out += 4; }
        else *out++ = ch;
    }
    memcpy(out, L"\">", 2 * sizeof(wchar_t));
    out += 2;
    memcpy(out, html, (htmlLength + 1) * sizeof(wchar_t));
    return result;
}

static void navigate_html(NimiWebView2 *owner, const wchar_t *html,
                          const wchar_t *base) {
    if (!owner->webview || !html) return;
    wchar_t *document = html_with_base(html, base);
    if (!document) {
        fail(owner, "out of memory while building the HTML document");
        return;
    }
    free(owner->inline_document_data);
    owner->inline_document_data = NULL;
    char *bytes = wide_to_utf8(document);
    if (bytes) {
        DWORD size = 0;
        DWORD flags = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;
        DWORD length = (DWORD)strlen(bytes);
        if (CryptBinaryToStringW((const BYTE *)bytes, length, flags, NULL, &size)) {
            wchar_t *encoded = malloc((size_t)size * sizeof(wchar_t));
            if (encoded && CryptBinaryToStringW((const BYTE *)bytes, length, flags,
                                                encoded, &size))
                owner->inline_document_data = encoded;
            else
                free(encoded);
        }
        free(bytes);
    }
    if (FAILED(ICoreWebView2_NavigateToString(owner->webview, document))) {
        free(owner->inline_document_data);
        owner->inline_document_data = NULL;
        fail(owner, "WebView2 cannot load the inline HTML document");
    }
    free(document);
}

static void navigate_url(NimiWebView2 *owner, const wchar_t *url) {
    if (!owner->webview || !url) return;
    wchar_t *translated = translate_url(owner, url);
    ICoreWebView2_Navigate(owner->webview, translated ? translated : url);
    free(translated);
}

static void eval_js(NimiWebView2 *owner, const wchar_t *js) {
    if (!owner->webview || !js) return;
    ICoreWebView2_ExecuteScript(owner->webview, js, NULL);
}

static int32_t start_eval_async(NimiWebView2 *owner, uintptr_t request,
                                const wchar_t *params_json, NimiEvalDone done);

static void set_scale(NimiWebView2 *owner) {
    if (!owner->controller) return;
    ICoreWebView2Controller3 *controller3 = NULL;
    if (SUCCEEDED(owner->controller->lpVtbl->QueryInterface(
            owner->controller, &IID_ICoreWebView2Controller3,
            (void **)&controller3)) && controller3) {
        ICoreWebView2Controller3_put_RasterizationScale(controller3,
            owner->scale > 0 ? (double)owner->scale : 1.0);
        controller3->lpVtbl->Release(controller3);
    }
}

static void set_bounds(NimiWebView2 *owner) {
    if (!owner->controller || !owner->hwnd) return;
    RECT rect;
    if (!GetClientRect(owner->hwnd, &rect)) return;
    ICoreWebView2Controller_put_Bounds(owner->controller, rect);
}

static void apply_pending(NimiWebView2 *owner) {
    NimiPending *item = owner->pending_head;
    owner->pending_head = NULL;
    owner->pending_tail = NULL;
    while (item) {
        NimiPending *next = item->next;
        switch (item->kind) {
        case NIMI_PENDING_HTML: navigate_html(owner, item->text, item->base); break;
        case NIMI_PENDING_URL: navigate_url(owner, item->text); break;
        case NIMI_PENDING_EVAL: eval_js(owner, item->text); break;
        case NIMI_PENDING_EVAL_ASYNC:
            if (FAILED(start_eval_async(owner, item->request, item->text, item->eval_done))) {
                if (item->eval_done) {
                    char failMsg[] = "WebView2 Runtime.evaluate failed";
                    item->eval_done(owner->callbacks.context, item->request,
                                    NULL, failMsg);
                }
            }
            break;
        }
        free(item->text);
        free(item->base);
        free(item);
        item = next;
    }
}

static void view_ready(NimiWebView2 *owner) {
    if (owner->closed || owner->failed) return;
    owner->ready = 1;
    set_bounds(owner);
    apply_pending(owner);
    if (!owner->closed && owner->callbacks.ready)
        owner->callbacks.ready(owner->callbacks.context);
}

typedef ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler ScriptHandler;

static ULONG STDMETHODCALLTYPE script_addref(ScriptHandler *self) {
    return (ULONG)InterlockedIncrement(&((NimiScriptHandler *)self)->ref);
}

static ULONG STDMETHODCALLTYPE script_release(ScriptHandler *self) {
    NimiScriptHandler *handler = (NimiScriptHandler *)self;
    ULONG refs = (ULONG)InterlockedDecrement(&handler->ref);
    if (!refs) {
        owner_release(handler->owner);
        free(handler);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE script_query(ScriptHandler *self, REFIID iid, void **out) {
    *out = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) &&
        !IsEqualIID(iid, &IID_ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler))
        return E_NOINTERFACE;
    *out = self;
    script_addref(self);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE script_done(ScriptHandler *self, HRESULT status, LPCWSTR id) {
    NimiWebView2 *owner = ((NimiScriptHandler *)self)->owner;
    if (!owner->closed) {
        if (SUCCEEDED(status)) {
            free(owner->bridge_script_id);
            owner->bridge_script_id = wide_dup(id);
            owner->bridge_updating = 0;
            if (!owner->ready) view_ready(owner);
            else apply_pending(owner);
        } else {
            owner->bridge_updating = 0;
            fail(owner, "cannot inject the Nimi bridge script");
        }
    }
    return S_OK;
}

static ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandlerVtbl script_vtbl = {
    script_query, script_addref, script_release, script_done
};

static void install_bridge(NimiWebView2 *owner) {
    if (!owner->bridge || !*owner->bridge) {
        view_ready(owner);
        return;
    }
    NimiScriptHandler *handler = calloc(1, sizeof(*handler));
    if (!handler) {
        fail(owner, "out of memory while installing the Nimi bridge script");
        return;
    }
    handler->iface.lpVtbl = &script_vtbl;
    handler->ref = 1;
    handler->owner = owner;
    owner_addref(owner);
    HRESULT status = ICoreWebView2_AddScriptToExecuteOnDocumentCreated(
        owner->webview, owner->bridge, &handler->iface);
    script_release(&handler->iface);
    if (FAILED(status)) fail(owner, "cannot inject the Nimi bridge script");
}

#include "page_policy.h"

static NimiMessageHandler *message_handler_create(NimiWebView2 *owner);
static NimiResourceHandler *resource_handler_create(NimiWebView2 *owner);

/* --- controller completed handler -------------------------------------- */

static HRESULT STDMETHODCALLTYPE controller_QueryInterface(
    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *This,
    REFIID riid, void **object) {
    if (!object) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) ||
        IsEqualIID(riid,
            &IID_ICoreWebView2CreateCoreWebView2ControllerCompletedHandler)) {
        *object = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE controller_AddRef(
    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *This) {
    NimiControllerHandler *handler = (NimiControllerHandler *)This;
    return (ULONG)InterlockedIncrement(&handler->ref);
}

static ULONG STDMETHODCALLTYPE controller_Release(
    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *This) {
    NimiControllerHandler *handler = (NimiControllerHandler *)This;
    ULONG refs = (ULONG)InterlockedDecrement(&handler->ref);
    if (refs == 0) {
        NimiWebView2 *owner = handler->owner;
        handler->owner = NULL;
        free(handler);
        owner_release(owner);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE controller_Invoke(
    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *This,
    HRESULT errorCode, ICoreWebView2Controller *controller) {
    NimiControllerHandler *handler = (NimiControllerHandler *)This;
    NimiWebView2 *owner = handler->owner;
    if (!owner) return S_OK;
    if (owner->closed || owner->failed) {
        if (controller) ICoreWebView2Controller_Close(controller);
        return S_OK;
    }
    if (FAILED(errorCode) || !controller) {
        fail(owner, "WebView2 controller creation failed");
        return S_OK;
    }
    owner->controller = controller;
    controller->lpVtbl->AddRef(controller);
    if (FAILED(ICoreWebView2Controller_get_CoreWebView2(controller,
                                                         &owner->webview)) ||
        !owner->webview) {
        fail(owner, "cannot access CoreWebView2");
        return S_OK;
    }
    ICoreWebView2Controller_put_IsVisible(controller, owner->visible ? TRUE : FALSE);
    if (owner->scale <= 0) {
        HDC dc = GetDC(owner->hwnd);
        int dpi = dc ? GetDeviceCaps(dc, LOGPIXELSX) : 96;
        if (dc) ReleaseDC(owner->hwnd, dc);
        owner->scale = dpi > 0 ? (float)dpi / 96.0f : 1.0f;
    }
    set_scale(owner);
    set_bounds(owner);

    ICoreWebView2Settings *settings = NULL;
    if (SUCCEEDED(ICoreWebView2_get_Settings(owner->webview, &settings))) {
        ICoreWebView2Settings4 *settings4 = NULL;
        if (SUCCEEDED(ICoreWebView2Settings_QueryInterface(settings,
                &IID_ICoreWebView2Settings4, (void **)&settings4))) {
            ICoreWebView2Settings4_put_IsGeneralAutofillEnabled(settings4, FALSE);
            ICoreWebView2Settings4_put_IsPasswordAutosaveEnabled(settings4, FALSE);
            ICoreWebView2Settings4_Release(settings4);
        }
        ICoreWebView2Settings_Release(settings);
    }

    if (owner->scheme && *owner->scheme && owner->callbacks.serve_resource) {
        /* Route https://app.local/* through Nim's FileServer/VFS rather than
           bypassing FileServer with SetVirtualHostNameToFolderMapping. */
        if (FAILED(ICoreWebView2_AddWebResourceRequestedFilter(
                owner->webview, L"https://app.local/*",
                COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL))) {
            fail(owner, "cannot register custom scheme resource filter");
            return S_OK;
        }
        NimiResourceHandler *resHandler = resource_handler_create(owner);
        if (!resHandler) {
            fail(owner, "out of memory");
            return E_OUTOFMEMORY;
        }
        HRESULT rhr = ICoreWebView2_add_WebResourceRequested(
            owner->webview, &resHandler->iface, &owner->resource_token);
        resHandler->iface.lpVtbl->Release(&resHandler->iface);
        if (FAILED(rhr)) {
            fail(owner, "cannot subscribe to WebView2 resource requests");
            return S_OK;
        }
        owner->has_resource_token = 1;
    } else if (owner->scheme && *owner->scheme && owner->file_root && *owner->file_root) {
        ICoreWebView2_3 *webview3 = NULL;
        if (FAILED(owner->webview->lpVtbl->QueryInterface(owner->webview,
                &IID_ICoreWebView2_3, (void **)&webview3)) || !webview3) {
            fail(owner, "WebView2 runtime does not support virtual host mapping");
            return S_OK;
        }
        if (FAILED(ICoreWebView2_3_SetVirtualHostNameToFolderMapping(webview3,
                L"app.local", owner->file_root,
                COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_ALLOW))) {
            webview3->lpVtbl->Release(webview3);
            fail(owner, "cannot map the custom scheme folder");
            return S_OK;
        }
        owner->webview3 = webview3;
    }

    NimiMessageHandler *messageHandler = message_handler_create(owner);
    if (!messageHandler) {
        fail(owner, "out of memory");
        return E_OUTOFMEMORY;
    }
    HRESULT hr = ICoreWebView2_add_WebMessageReceived(owner->webview,
        &messageHandler->iface, &owner->message_token);
    messageHandler->iface.lpVtbl->Release(&messageHandler->iface);
    if (FAILED(hr)) {
        fail(owner, "cannot subscribe to WebView2 messages");
        return S_OK;
    }
    owner->has_message_token = 1;
    if (!attach_page_policy(owner)) {
        fail(owner, "cannot subscribe to WebView2 page policy");
        return S_OK;
    }
    install_bridge(owner);
    return S_OK;
}

static const ICoreWebView2CreateCoreWebView2ControllerCompletedHandlerVtbl
    controller_vtbl = {
        controller_QueryInterface,
        controller_AddRef,
        controller_Release,
        controller_Invoke
    };

static NimiControllerHandler *controller_handler_create(NimiWebView2 *owner) {
    NimiControllerHandler *handler =
        (NimiControllerHandler *)calloc(1, sizeof(*handler));
    if (!handler) return NULL;
    handler->iface.lpVtbl =
        (ICoreWebView2CreateCoreWebView2ControllerCompletedHandlerVtbl *)
        &controller_vtbl;
    handler->ref = 1;
    handler->owner = owner;
    owner_addref(owner);
    return handler;
}

/* --- web resource requested handler (unified FileServer/VFS) ----------- */

static HRESULT STDMETHODCALLTYPE resource_QueryInterface(
    ICoreWebView2WebResourceRequestedEventHandler *This,
    REFIID riid, void **object) {
    if (!object) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) ||
        IsEqualIID(riid, &IID_ICoreWebView2WebResourceRequestedEventHandler)) {
        *object = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE resource_AddRef(
    ICoreWebView2WebResourceRequestedEventHandler *This) {
    NimiResourceHandler *handler = (NimiResourceHandler *)This;
    return (ULONG)InterlockedIncrement(&handler->ref);
}

static ULONG STDMETHODCALLTYPE resource_Release(
    ICoreWebView2WebResourceRequestedEventHandler *This) {
    NimiResourceHandler *handler = (NimiResourceHandler *)This;
    ULONG refs = (ULONG)InterlockedDecrement(&handler->ref);
    if (refs == 0) {
        NimiWebView2 *owner = handler->owner;
        handler->owner = NULL;
        free(handler);
        owner_release(owner);
    }
    return refs;
}

static IStream *create_memory_stream(const char *data, size_t length) {
    IStream *stream = NULL;
    if (!data || length == 0) {
        CreateStreamOnHGlobal(NULL, TRUE, &stream);
        return stream;
    }
    HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, length);
    if (!mem) return NULL;
    void *locked = GlobalLock(mem);
    if (!locked) {
        GlobalFree(mem);
        return NULL;
    }
    memcpy(locked, data, length);
    GlobalUnlock(mem);
    if (FAILED(CreateStreamOnHGlobal(mem, TRUE, &stream))) {
        GlobalFree(mem);
        return NULL;
    }
    return stream;
}

static HRESULT STDMETHODCALLTYPE resource_Invoke(
    ICoreWebView2WebResourceRequestedEventHandler *This,
    ICoreWebView2 *sender,
    ICoreWebView2WebResourceRequestedEventArgs *args) {
    NimiResourceHandler *handler = (NimiResourceHandler *)This;
    NimiWebView2 *owner = handler->owner;
    (void)sender;
    if (!owner || owner->closed || !owner->environment || !args ||
        !owner->callbacks.serve_resource) {
        return S_OK;
    }
    ICoreWebView2WebResourceRequest *request = NULL;
    if (FAILED(ICoreWebView2WebResourceRequestedEventArgs_get_Request(args, &request)) ||
        !request) {
        return S_OK;
    }
    LPWSTR uri = NULL;
    HRESULT hr = ICoreWebView2WebResourceRequest_get_Uri(request, &uri);
    if (FAILED(hr) || !uri) {
        ICoreWebView2WebResourceRequest_Release(request);
        return S_OK;
    }
    LPWSTR methodWide = NULL;
    ICoreWebView2WebResourceRequest_get_Method(request, &methodWide);
    LPWSTR rangeWide = NULL;
    LPWSTR originWide = NULL;
    ICoreWebView2HttpRequestHeaders *reqHeaders = NULL;
    if (SUCCEEDED(ICoreWebView2WebResourceRequest_get_Headers(request, &reqHeaders)) &&
        reqHeaders) {
        if (FAILED(ICoreWebView2HttpRequestHeaders_GetHeader(reqHeaders, L"Range", &rangeWide))) {
            rangeWide = NULL;
        }
        if (FAILED(ICoreWebView2HttpRequestHeaders_GetHeader(reqHeaders, L"Origin", &originWide))) {
            originWide = NULL;
        }
        ICoreWebView2HttpRequestHeaders_Release(reqHeaders);
    }
    ICoreWebView2WebResourceRequest_Release(request);

    static const wchar_t hostPrefix[] = L"https://app.local";
    size_t prefixLen = sizeof(hostPrefix) / sizeof(hostPrefix[0]) - 1;
    if (_wcsnicmp(uri, hostPrefix, prefixLen) != 0) {
        CoTaskMemFree(uri);
        if (methodWide) CoTaskMemFree(methodWide);
        if (rangeWide) CoTaskMemFree(rangeWide);
        if (originWide) CoTaskMemFree(originWide);
        return S_OK;
    }
    const wchar_t *tail = uri + prefixLen;
    char *utf8Path = wide_to_utf8((*tail) ? tail : L"/");
    char *utf8Method = wide_to_utf8(methodWide ? methodWide : L"GET");
    char *utf8Range = wide_to_utf8(rangeWide ? rangeWide : L"");
    char *utf8Origin = wide_to_utf8(originWide ? originWide : L"");
    CoTaskMemFree(uri);
    if (methodWide) CoTaskMemFree(methodWide);
    if (rangeWide) CoTaskMemFree(rangeWide);
    if (originWide) CoTaskMemFree(originWide);
    if (!utf8Path) {
        free(utf8Method);
        free(utf8Range);
        free(utf8Origin);
        return S_OK;
    }

    NimiWebResource res;
    memset(&res, 0, sizeof(res));
    int handled = owner->callbacks.serve_resource(
        owner->callbacks.context,
        utf8Path,
        utf8Method ? utf8Method : "GET",
        utf8Range ? utf8Range : "",
        utf8Origin ? utf8Origin : "",
        &res);
    free(utf8Path);
    free(utf8Method);
    free(utf8Range);
    free(utf8Origin);
    if (!handled) {
        if (owner->callbacks.free_resource) owner->callbacks.free_resource(&res);
        return S_OK;
    }

    IStream *stream = NULL;
    if (res.file_path) {
        wchar_t *path_wide = utf8_to_wide(res.file_path);
        if (path_wide) {
            stream = nimi_webview_file_stream(path_wide, res.file_offset, res.content_length);
            free(path_wide);
        }
        if (!stream) {
            res.status = 404;
            res.content_length = 0;
            res.accept_ranges = 0;
        }
    }
    if (!stream) stream = create_memory_stream(res.data, res.length);
    int status = res.status > 0 ? res.status : 404;
    const char *mime = (res.mime && *res.mime) ? res.mime : "application/octet-stream";
    int isText = (strncmp(mime, "text/", 5) == 0 ||
                  strcmp(mime, "application/json") == 0 ||
                  strcmp(mime, "application/xml") == 0 ||
                  strcmp(mime, "image/svg+xml") == 0);
    char headerBuf[1024];
    int offset = snprintf(headerBuf, sizeof(headerBuf),
        "Content-Type: %s%s\r\nContent-Length: %lld",
        mime, isText ? "; charset=utf-8" : "", (long long)res.content_length);
    if (res.cors_origin && *res.cors_origin && strcmp(res.cors_origin, "*") != 0 &&
        offset > 0 && (size_t)offset < sizeof(headerBuf)) {
        offset += snprintf(headerBuf + offset, sizeof(headerBuf) - (size_t)offset,
                           "\r\nAccess-Control-Allow-Origin: %s\r\nVary: Origin",
                           res.cors_origin);
    }
    if (res.accept_ranges && offset > 0 && (size_t)offset < sizeof(headerBuf)) {
        offset += snprintf(headerBuf + offset, sizeof(headerBuf) - (size_t)offset,
                           "\r\nAccept-Ranges: bytes");
    }
    if (status != 404 && res.content_range && *res.content_range &&
        offset > 0 && (size_t)offset < sizeof(headerBuf)) {
        snprintf(headerBuf + offset, sizeof(headerBuf) - (size_t)offset,
                 "\r\nContent-Range: %s", res.content_range);
    }
    wchar_t *headersWide = utf8_to_wide(headerBuf);

    if (headersWide && stream) {
        const wchar_t *reason = (status == 200) ? L"OK"
                              : (status == 206) ? L"Partial Content"
                              : (status == 404) ? L"Not Found"
                              : (status == 416) ? L"Range Not Satisfiable"
                              : L"Error";
        ICoreWebView2WebResourceResponse *response = NULL;
        if (SUCCEEDED(ICoreWebView2Environment_CreateWebResourceResponse(
                owner->environment, stream, status, reason, headersWide,
                &response)) && response) {
            ICoreWebView2WebResourceRequestedEventArgs_put_Response(args, response);
            response->lpVtbl->Release(response);
        }
    }
    if (stream) stream->lpVtbl->Release(stream);
    free(headersWide);
    if (owner->callbacks.free_resource) {
        owner->callbacks.free_resource(&res);
    }
    return S_OK;
}

static const ICoreWebView2WebResourceRequestedEventHandlerVtbl resource_vtbl = {
    resource_QueryInterface,
    resource_AddRef,
    resource_Release,
    resource_Invoke
};

static NimiResourceHandler *resource_handler_create(NimiWebView2 *owner) {
    NimiResourceHandler *handler =
        (NimiResourceHandler *)calloc(1, sizeof(*handler));
    if (!handler) return NULL;
    handler->iface.lpVtbl =
        (ICoreWebView2WebResourceRequestedEventHandlerVtbl *)&resource_vtbl;
    handler->ref = 1;
    handler->owner = owner;
    owner_addref(owner);
    return handler;
}

/* --- environment completed handler ------------------------------------- */

static HRESULT STDMETHODCALLTYPE env_QueryInterface(
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *This,
    REFIID riid, void **object) {
    if (!object) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) ||
        IsEqualIID(riid,
            &IID_ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler)) {
        *object = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE env_AddRef(
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *This) {
    NimiEnvHandler *handler = (NimiEnvHandler *)This;
    return (ULONG)InterlockedIncrement(&handler->ref);
}

static ULONG STDMETHODCALLTYPE env_Release(
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *This) {
    NimiEnvHandler *handler = (NimiEnvHandler *)This;
    ULONG refs = (ULONG)InterlockedDecrement(&handler->ref);
    if (refs == 0) {
        NimiWebView2 *owner = handler->owner;
        handler->owner = NULL;
        free(handler);
        owner_release(owner);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE env_Invoke(
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *This,
    HRESULT errorCode, ICoreWebView2Environment *environment) {
    NimiEnvHandler *handler = (NimiEnvHandler *)This;
    NimiWebView2 *owner = handler->owner;
    if (!owner) return S_OK;
    if (owner->closed || owner->failed) {
        return S_OK;
    }
    if (FAILED(errorCode) || !environment) {
        fail(owner, "WebView2 environment creation failed");
        return S_OK;
    }
    owner->environment = environment;
    environment->lpVtbl->AddRef(environment);
    NimiControllerHandler *controllerHandler = controller_handler_create(owner);
    if (!controllerHandler) {
        fail(owner, "out of memory");
        return E_OUTOFMEMORY;
    }
    HRESULT hr = ICoreWebView2Environment_CreateCoreWebView2Controller(
        environment, owner->hwnd, &controllerHandler->iface);
    controllerHandler->iface.lpVtbl->Release(&controllerHandler->iface);
    if (FAILED(hr)) {
        fail(owner, "CreateCoreWebView2Controller failed");
    }
    return S_OK;
}

static const ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandlerVtbl
    env_vtbl = {
        env_QueryInterface,
        env_AddRef,
        env_Release,
        env_Invoke
    };

/* --- web message handler ----------------------------------------------- */

static HRESULT STDMETHODCALLTYPE message_QueryInterface(
    ICoreWebView2WebMessageReceivedEventHandler *This,
    REFIID riid, void **object) {
    if (!object) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) ||
        IsEqualIID(riid, &IID_ICoreWebView2WebMessageReceivedEventHandler)) {
        *object = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE message_AddRef(
    ICoreWebView2WebMessageReceivedEventHandler *This) {
    NimiMessageHandler *handler = (NimiMessageHandler *)This;
    return (ULONG)InterlockedIncrement(&handler->ref);
}

static ULONG STDMETHODCALLTYPE message_Release(
    ICoreWebView2WebMessageReceivedEventHandler *This) {
    NimiMessageHandler *handler = (NimiMessageHandler *)This;
    ULONG refs = (ULONG)InterlockedDecrement(&handler->ref);
    if (refs == 0) {
        NimiWebView2 *owner = handler->owner;
        handler->owner = NULL;
        free(handler);
        owner_release(owner);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE message_Invoke(
    ICoreWebView2WebMessageReceivedEventHandler *This,
    ICoreWebView2 *sender, ICoreWebView2WebMessageReceivedEventArgs *args) {
    NimiMessageHandler *handler = (NimiMessageHandler *)This;
    NimiWebView2 *owner = handler->owner;
    (void)sender;
    if (!owner || owner->closed || !args) return S_OK;
    LPWSTR source = NULL;
    if (FAILED(ICoreWebView2WebMessageReceivedEventArgs_get_Source(args, &source)))
        return S_OK;
    LPWSTR text = NULL;
    HRESULT hr = ICoreWebView2WebMessageReceivedEventArgs_TryGetWebMessageAsString(
        args, &text);
    if (FAILED(hr)) {
        hr = ICoreWebView2WebMessageReceivedEventArgs_get_WebMessageAsJson(
            args, &text);
    }
    if (SUCCEEDED(hr) && text) {
        char *utf8 = wide_to_utf8(text);
        CoTaskMemFree(text);
        if (utf8) {
            char *source_utf8 = wide_to_utf8(source);
            if (source_utf8 && owner->callbacks.message)
                owner->callbacks.message(owner->callbacks.context, source_utf8, utf8);
            free(source_utf8);
            free(utf8);
        }
    }
    CoTaskMemFree(source);
    return S_OK;
}

static const ICoreWebView2WebMessageReceivedEventHandlerVtbl message_vtbl = {
    message_QueryInterface,
    message_AddRef,
    message_Release,
    message_Invoke
};

static NimiMessageHandler *message_handler_create(NimiWebView2 *owner) {
    NimiMessageHandler *handler =
        (NimiMessageHandler *)calloc(1, sizeof(*handler));
    if (!handler) return NULL;
    handler->iface.lpVtbl =
        (ICoreWebView2WebMessageReceivedEventHandlerVtbl *)&message_vtbl;
    handler->ref = 1;
    handler->owner = owner;
    owner_addref(owner);
    return handler;
}

/* --- cookie manager ----------------------------------------------------- */

typedef struct {
    ICoreWebView2GetCookiesCompletedHandler iface;
    LONG refs;
    NimiWebView2 *owner;
    uintptr_t request;
    NimiCookiesDone done;
} CookieRequest;

static HRESULT STDMETHODCALLTYPE cookie_query(
    ICoreWebView2GetCookiesCompletedHandler *self, REFIID iid, void **value) {
    if (!value) return E_POINTER;
    *value = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) &&
        !IsEqualIID(iid, &IID_ICoreWebView2GetCookiesCompletedHandler)) return E_NOINTERFACE;
    *value = self;
    ICoreWebView2GetCookiesCompletedHandler_AddRef(self);
    return S_OK;
}
static ULONG STDMETHODCALLTYPE cookie_addref(ICoreWebView2GetCookiesCompletedHandler *self) {
    return (ULONG)InterlockedIncrement(&((CookieRequest *)self)->refs);
}
static ULONG STDMETHODCALLTYPE cookie_release(ICoreWebView2GetCookiesCompletedHandler *self) {
    CookieRequest *request = (CookieRequest *)self;
    ULONG refs = (ULONG)InterlockedDecrement(&request->refs);
    if (!refs) {
        owner_release(request->owner);
        free(request);
    }
    return refs;
}
static HRESULT STDMETHODCALLTYPE cookie_result(ICoreWebView2GetCookiesCompletedHandler *self,
                                                HRESULT status, ICoreWebView2CookieList *list) {
    CookieRequest *request = (CookieRequest *)self;
    if (request->owner->closed) return S_OK;
    UINT count = 0, read = 0;
    NimiCookie *cookies = NULL;
    if (SUCCEEDED(status) && list) status = ICoreWebView2CookieList_get_Count(list, &count);
    if (SUCCEEDED(status) && count) {
        cookies = calloc(count, sizeof(*cookies));
        if (!cookies) status = E_OUTOFMEMORY;
    }
    for (UINT i = 0; SUCCEEDED(status) && i < count; ++i) {
        ICoreWebView2Cookie *cookie = NULL;
        status = ICoreWebView2CookieList_GetValueAtIndex(list, i, &cookie);
        if (FAILED(status)) break;
        NimiCookie *out = &cookies[read++];
        status = ICoreWebView2Cookie_get_Name(cookie, &out->name);
        if (SUCCEEDED(status)) status = ICoreWebView2Cookie_get_Value(cookie, &out->value);
        if (SUCCEEDED(status)) status = ICoreWebView2Cookie_get_Domain(cookie, &out->domain);
        if (SUCCEEDED(status)) status = ICoreWebView2Cookie_get_Path(cookie, &out->path);
        if (SUCCEEDED(status)) status = ICoreWebView2Cookie_get_IsSecure(cookie, &out->secure);
        if (SUCCEEDED(status)) status = ICoreWebView2Cookie_get_IsHttpOnly(cookie, &out->http_only);
        ICoreWebView2Cookie_Release(cookie);
    }
    request->done(request->owner->callbacks.context, request->request, cookies,
                  SUCCEEDED(status) ? read : 0, status);
    for (UINT i = 0; i < read; ++i) {
        CoTaskMemFree(cookies[i].name);
        CoTaskMemFree(cookies[i].value);
        CoTaskMemFree(cookies[i].domain);
        CoTaskMemFree(cookies[i].path);
    }
    free(cookies);
    return S_OK;
}
static ICoreWebView2GetCookiesCompletedHandlerVtbl cookie_vtbl = {
    cookie_query, cookie_addref, cookie_release, cookie_result
};

static HRESULT cookie_manager(NimiWebView2 *view, ICoreWebView2CookieManager **manager) {
    if (!nimi_webview2_ready(view)) return E_UNEXPECTED;
    ICoreWebView2_2 *webview2 = NULL;
    HRESULT hr = ICoreWebView2_QueryInterface(view->webview, &IID_ICoreWebView2_2,
                                             (void **)&webview2);
    if (SUCCEEDED(hr)) {
        hr = ICoreWebView2_2_get_CookieManager(webview2, manager);
        ICoreWebView2_2_Release(webview2);
    }
    return hr;
}

int32_t nimi_webview2_read_cookies(NimiWebView2 *view, uintptr_t id, NimiCookiesDone done) {
    ICoreWebView2CookieManager *manager = NULL;
    HRESULT hr = cookie_manager(view, &manager);
    if (FAILED(hr)) return hr;
    CookieRequest *request = calloc(1, sizeof(*request));
    if (!request) hr = E_OUTOFMEMORY;
    else {
        request->iface.lpVtbl = &cookie_vtbl;
        request->refs = 1;
        request->owner = view;
        request->request = id;
        request->done = done;
        owner_addref(view);
        hr = ICoreWebView2CookieManager_GetCookies(manager, L"", &request->iface);
        ICoreWebView2GetCookiesCompletedHandler_Release(&request->iface);
    }
    ICoreWebView2CookieManager_Release(manager);
    return hr;
}

int32_t nimi_webview2_clear_cookies(NimiWebView2 *view) {
    ICoreWebView2CookieManager *manager = NULL;
    HRESULT hr = cookie_manager(view, &manager);
    if (SUCCEEDED(hr)) {
        hr = ICoreWebView2CookieManager_DeleteAllCookies(manager);
        ICoreWebView2CookieManager_Release(manager);
    }
    return hr;
}

/* --- DevTools Runtime.evaluate handler --------------------------------- */

typedef struct {
    ICoreWebView2CallDevToolsProtocolMethodCompletedHandler iface;
    LONG refs;
    NimiWebView2 *owner;
    uintptr_t request;
    NimiEvalDone done;
} EvalRequest;

static HRESULT STDMETHODCALLTYPE eval_query(
    ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *self,
    REFIID iid, void **value) {
    if (!value) return E_POINTER;
    *value = NULL;
    if (!IsEqualIID(iid, &IID_IUnknown) &&
        !IsEqualIID(iid, &IID_ICoreWebView2CallDevToolsProtocolMethodCompletedHandler)) {
        return E_NOINTERFACE;
    }
    *value = self;
    self->lpVtbl->AddRef(self);
    return S_OK;
}

static ULONG STDMETHODCALLTYPE eval_addref(
    ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *self) {
    return (ULONG)InterlockedIncrement(&((EvalRequest *)self)->refs);
}

static ULONG STDMETHODCALLTYPE eval_release(
    ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *self) {
    EvalRequest *req = (EvalRequest *)self;
    ULONG refs = (ULONG)InterlockedDecrement(&req->refs);
    if (!refs) {
        owner_release(req->owner);
        free(req);
    }
    return refs;
}

static HRESULT STDMETHODCALLTYPE eval_result(
    ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *self,
    HRESULT status, LPCWSTR resultJson) {
    EvalRequest *req = (EvalRequest *)self;
    if (!req->done) return S_OK;
    if (!req->owner || req->owner->closed) {
        char closedMsg[] = "Window closed";
        req->done(req->owner ? req->owner->callbacks.context : NULL,
                  req->request, NULL, closedMsg);
        return S_OK;
    }
    if (FAILED(status)) {
        char failMsg[] = "WebView2 Runtime.evaluate failed";
        req->done(req->owner->callbacks.context, req->request,
                  NULL, failMsg);
        return S_OK;
    }
    char emptyObj[] = "{}";
    char *utf8 = wide_to_utf8(resultJson ? resultJson : L"{}");
    req->done(req->owner->callbacks.context, req->request,
              utf8 ? utf8 : emptyObj, NULL);
    free(utf8);
    return S_OK;
}

static ICoreWebView2CallDevToolsProtocolMethodCompletedHandlerVtbl eval_vtbl = {
    eval_query, eval_addref, eval_release, eval_result
};

static int32_t start_eval_async(NimiWebView2 *owner, uintptr_t request,
                                const wchar_t *params_json, NimiEvalDone done) {
    if (!owner || !owner->webview || !params_json) return E_UNEXPECTED;
    EvalRequest *req = (EvalRequest *)calloc(1, sizeof(*req));
    if (!req) return E_OUTOFMEMORY;
    req->iface.lpVtbl = &eval_vtbl;
    req->refs = 1;
    req->owner = owner;
    req->request = request;
    req->done = done;
    owner_addref(owner);
    HRESULT hr = ICoreWebView2_CallDevToolsProtocolMethod(
        owner->webview, L"Runtime.evaluate", params_json, &req->iface);
    req->iface.lpVtbl->Release(&req->iface);
    return hr;
}

/* --- owner lifetime ----------------------------------------------------- */

static void free_pending(NimiWebView2 *owner) {
    NimiPending *item = owner->pending_head;
    owner->pending_head = NULL;
    owner->pending_tail = NULL;
    while (item) {
        NimiPending *next = item->next;
        if (item->kind == NIMI_PENDING_EVAL_ASYNC && item->eval_done) {
            char defaultMsg[] = "Window closed";
            char *msg = (owner && owner->failed && owner->error[0])
                ? owner->error : defaultMsg;
            item->eval_done(owner ? owner->callbacks.context : NULL,
                            item->request, NULL, msg);
        }
        free(item->text);
        free(item->base);
        free(item);
        item = next;
    }
}

static void owner_release(NimiWebView2 *owner) {
    if (!owner) return;
    if (InterlockedDecrement(&owner->refs) != 0) return;
    if (owner->webview3) {
        owner->webview3->lpVtbl->Release(owner->webview3);
        owner->webview3 = NULL;
    }
    if (owner->webview) {
        owner->webview->lpVtbl->Release(owner->webview);
        owner->webview = NULL;
    }
    if (owner->controller) {
        owner->controller->lpVtbl->Release(owner->controller);
        owner->controller = NULL;
    }
    if (owner->environment) {
        owner->environment->lpVtbl->Release(owner->environment);
        owner->environment = NULL;
    }
    if (owner->com_initialized) {
        CoUninitialize();
        owner->com_initialized = 0;
    }
    if (owner->loader) {
        FreeLibrary(owner->loader);
        owner->loader = NULL;
    }
    free_pending(owner);
    free(owner->scheme);
    free(owner->file_root);
    free(owner->bridge);
    free(owner->bridge_script_id);
    free(owner->inline_document_data);
    if (owner->callbacks.finalized) {
        owner->callbacks.finalized(owner->callbacks.context);
    }
    free(owner);
}

/* --- public API --------------------------------------------------------- */

int nimi_webview2_available(const wchar_t *loader_hint) {
    int owned = 0;
    HMODULE loader = GetModuleHandleW(L"WebView2Loader.dll");
    if (!loader) {
        loader = LoadLibraryExW(L"WebView2Loader.dll", NULL,
            LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!loader && loader_hint && *loader_hint) {
            loader = LoadLibraryExW(loader_hint, NULL,
                LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        }
        if (!loader) return 0;
        owned = 1;
    }
    int ok = 0;
    NimiGetVersion getVersion = (NimiGetVersion)GetProcAddress(loader,
        "GetAvailableCoreWebView2BrowserVersionString");
    if (getVersion) {
        LPWSTR version = NULL;
        HRESULT hr = getVersion(NULL, &version);
        if (SUCCEEDED(hr) && version && *version) {
            ok = 1;
        }
        if (version) CoTaskMemFree(version);
    }
    if (owned) FreeLibrary(loader);
    return ok;
}

NimiWebView2 *nimi_webview2_create(void *parent, const wchar_t *user_data_folder,
    const wchar_t *loader_hint, const wchar_t *scheme, const wchar_t *file_root,
    const wchar_t *bridge_script, NimiWebView2Callbacks callbacks,
    char *error, int error_size) {
    if (error && error_size > 0) error[0] = 0;
    NimiWebView2 *owner = (NimiWebView2 *)calloc(1, sizeof(*owner));
    if (!owner) {
        set_error(error, error_size, "out of memory");
        return NULL;
    }
    owner->refs = 1;
    owner->hwnd = (HWND)parent;
    owner->callbacks = callbacks;
    owner->scale = 1.0f;
    owner->visible = 1;
    owner->scheme = wide_dup(scheme);
    owner->file_root = wide_dup(file_root);
    owner->bridge = wide_dup(bridge_script);
    if ((scheme && !owner->scheme) || (file_root && !owner->file_root) ||
        (bridge_script && !owner->bridge)) {
        set_error(error, error_size, "out of memory");
        owner_release(owner);
        return NULL;
    }

    HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED |
                                      COINIT_DISABLE_OLE1DDE);
    if (FAILED(hr)) {
        set_error(error, error_size,
                  "WebView2 requires a single-threaded COM apartment");
        owner_release(owner);
        return NULL;
    }
    if (SUCCEEDED(hr)) owner->com_initialized = 1;

    HMODULE loader = LoadLibraryExW(L"WebView2Loader.dll", NULL,
        LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!loader && loader_hint && *loader_hint) {
        loader = LoadLibraryExW(loader_hint, NULL,
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    }
    if (!loader) {
        set_error(error, error_size,
                  "WebView2Loader.dll was not found next to the application");
        owner_release(owner);
        return NULL;
    }
    owner->loader = loader;

    NimiGetVersion getVersion = (NimiGetVersion)GetProcAddress(loader,
        "GetAvailableCoreWebView2BrowserVersionString");
    if (getVersion) {
        LPWSTR version = NULL;
        HRESULT versionResult = getVersion(NULL, &version);
        if (FAILED(versionResult) || !version) {
            set_error(error, error_size,
                      "the WebView2 Runtime is not installed");
            owner_release(owner);
            return NULL;
        }
        CoTaskMemFree(version);
    }

    NimiCreateEnvironment createEnvironment = (NimiCreateEnvironment)
        GetProcAddress(loader, "CreateCoreWebView2EnvironmentWithOptions");
    if (!createEnvironment) {
        set_error(error, error_size,
                  "WebView2Loader.dll does not export the environment factory");
        owner_release(owner);
        return NULL;
    }

    NimiEnvHandler *handler = (NimiEnvHandler *)calloc(1, sizeof(*handler));
    if (!handler) {
        set_error(error, error_size, "out of memory");
        owner_release(owner);
        return NULL;
    }
    handler->iface.lpVtbl =
        (ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandlerVtbl *)
        &env_vtbl;
    handler->ref = 1;
    handler->owner = owner;
    owner_addref(owner);
    const wchar_t *effectiveFolder =
        (user_data_folder && *user_data_folder) ? user_data_folder : NULL;
    hr = createEnvironment(NULL, effectiveFolder, NULL, &handler->iface);
    handler->iface.lpVtbl->Release(&handler->iface);
    if (FAILED(hr)) {
        set_error(error, error_size,
                  "CreateCoreWebView2EnvironmentWithOptions failed");
        owner_release(owner);
        return NULL;
    }
    return owner;
}

int nimi_webview2_ready(NimiWebView2 *view) {
    return view && view->ready && !view->closed && !view->failed;
}

void nimi_webview2_resize(NimiWebView2 *view, int width, int height,
                          float scale) {
    if (!view || view->closed) return;
    view->scale = scale > 0 ? scale : 1.0f;
    if (!view->ready || !view->controller) return;
    RECT rect = {0, 0, width > 0 ? width : 1, height > 0 ? height : 1};
    ICoreWebView2Controller_put_Bounds(view->controller, rect);
    set_scale(view);
}

void nimi_webview2_show(NimiWebView2 *view, int visible) {
    if (!view || view->closed) return;
    view->visible = visible;
    if (view->controller)
        ICoreWebView2Controller_put_IsVisible(view->controller, visible ? TRUE : FALSE);
}

void nimi_webview2_focus(NimiWebView2 *view) {
    if (!view || view->closed || !view->controller) return;
    ICoreWebView2Controller_MoveFocus(view->controller,
        COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
}

void nimi_webview2_set_bridge(NimiWebView2 *view, const wchar_t *bridge_script) {
    if (!view || view->closed || view->failed) return;
    wchar_t *copy = wide_dup(bridge_script);
    if (bridge_script && !copy) {
        fail(view, "out of memory");
        return;
    }
    free(view->bridge);
    view->bridge = copy;
    if (view->ready && view->webview) {
        if (view->bridge_script_id) {
            ICoreWebView2_RemoveScriptToExecuteOnDocumentCreated(
                view->webview, view->bridge_script_id);
            free(view->bridge_script_id);
            view->bridge_script_id = NULL;
        }
        if (view->bridge && *view->bridge) {
            view->bridge_updating = 1;
            install_bridge(view);
        } else {
            view->bridge_updating = 0;
            apply_pending(view);
        }
    }
}

void nimi_webview2_load_html(NimiWebView2 *view, const wchar_t *html,
                             const wchar_t *base_url) {
    if (!view || view->closed || view->failed || !html) return;
    if (view->ready && !view->bridge_updating && view->webview) {
        navigate_html(view, html, base_url);
        return;
    }
    if (!pending_add(view, NIMI_PENDING_HTML, html, base_url)) {
        fail(view, "out of memory");
    }
}

void nimi_webview2_load_url(NimiWebView2 *view, const wchar_t *url) {
    if (!view || view->closed || view->failed || !url) return;
    if (view->ready && !view->bridge_updating && view->webview) {
        navigate_url(view, url);
        return;
    }
    if (!pending_add(view, NIMI_PENDING_URL, url, NULL)) {
        fail(view, "out of memory");
    }
}

void nimi_webview2_eval(NimiWebView2 *view, const wchar_t *js) {
    if (!view || view->closed || view->failed || !js) return;
    if (view->ready && !view->bridge_updating && view->webview) {
        eval_js(view, js);
        return;
    }
    if (!pending_add(view, NIMI_PENDING_EVAL, js, NULL)) {
        fail(view, "out of memory");
    }
}

int32_t nimi_webview2_eval_async(NimiWebView2 *view, uintptr_t request,
                                 const wchar_t *params_json, NimiEvalDone done) {
    if (!view || view->closed || view->failed || !params_json) return E_UNEXPECTED;
    if (view->ready && !view->bridge_updating && view->webview) {
        return start_eval_async(view, request, params_json, done);
    }
    NimiPending *item = (NimiPending *)calloc(1, sizeof(*item));
    if (!item) return E_OUTOFMEMORY;
    item->kind = NIMI_PENDING_EVAL_ASYNC;
    item->text = wide_dup(params_json);
    item->request = request;
    item->eval_done = done;
    if (!item->text) {
        free(item);
        return E_OUTOFMEMORY;
    }
    if (view->pending_tail) view->pending_tail->next = item;
    else view->pending_head = item;
    view->pending_tail = item;
    return S_OK;
}

void nimi_webview2_close(NimiWebView2 *view) {
    if (!view || view->closed) return;
    view->closed = 1;
    detach_page_policy(view);
    if (view->webview && view->has_resource_token) {
        ICoreWebView2_remove_WebResourceRequested(view->webview,
                                                  view->resource_token);
        view->has_resource_token = 0;
    }
    if (view->webview && view->has_message_token) {
        ICoreWebView2_remove_WebMessageReceived(view->webview,
                                                view->message_token);
        view->has_message_token = 0;
    }
    if (view->controller) {
        ICoreWebView2Controller_Close(view->controller);
    }
    owner_release(view);
}
