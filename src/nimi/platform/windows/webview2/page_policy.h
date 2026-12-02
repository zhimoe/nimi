/* WebView2 event handlers. Included by webview2.c after its owner helpers. */

static HRESULT navigation_policy(NimiWebView2 *owner, ICoreWebView2 *sender,
        ICoreWebView2NavigationStartingEventArgs *args) {
    LPWSTR uri = NULL;
    BOOL initiated = FALSE;
    ICoreWebView2NavigationStartingEventArgs_get_Uri(args, &uri);
    ICoreWebView2NavigationStartingEventArgs_get_IsUserInitiated(args, &initiated);
    /* NavigateToString reports its internal data URL while starting;
       the committed document and web messages use about:blank. */
    const wchar_t *payload = !initiated && uri && wcsncmp(uri, L"data:text/html", 14) == 0
        ? wcschr(uri, L',') : NULL;
    int inline_html = payload && owner->inline_document_data &&
        wcscmp(payload + 1, owner->inline_document_data) == 0;
    if (inline_html) {
        free(owner->inline_document_data);
        owner->inline_document_data = NULL;
    }
    char *url = wide_to_utf8(inline_html ? L"about:blank" : uri);
    int allow = url && (!owner->callbacks.navigation ||
        owner->callbacks.navigation(owner->callbacks.context, url, initiated, 0));
    if (!allow) ICoreWebView2NavigationStartingEventArgs_put_Cancel(args, TRUE);
    free(url);
    CoTaskMemFree(uri);
    return S_OK;
}

static HRESULT popup_policy(NimiWebView2 *owner, ICoreWebView2 *sender,
        ICoreWebView2NewWindowRequestedEventArgs *args) {
    ICoreWebView2NewWindowRequestedEventArgs_put_Handled(args, TRUE);
    if (!owner->callbacks.navigation) return S_OK;
    LPWSTR uri = NULL;
    BOOL initiated = FALSE;
    ICoreWebView2NewWindowRequestedEventArgs_get_Uri(args, &uri);
    ICoreWebView2NewWindowRequestedEventArgs_get_IsUserInitiated(args, &initiated);
    char *url = wide_to_utf8(uri);
    if (url) owner->callbacks.navigation(owner->callbacks.context, url, initiated, 1);
    free(url);
    CoTaskMemFree(uri);
    return S_OK;
}

static HRESULT permission_policy(NimiWebView2 *owner, ICoreWebView2 *sender,
        ICoreWebView2PermissionRequestedEventArgs *args) {
    LPWSTR uri = NULL, source = NULL;
    COREWEBVIEW2_PERMISSION_KIND kind = COREWEBVIEW2_PERMISSION_KIND_UNKNOWN_PERMISSION;
    ICoreWebView2_get_Source(sender, &source);
    ICoreWebView2PermissionRequestedEventArgs_get_Uri(args, &uri);
    ICoreWebView2PermissionRequestedEventArgs_get_PermissionKind(args, &kind);
    char *url = wide_to_utf8(uri);
    char *page = wide_to_utf8(source);
    int allow = url && page && owner->callbacks.permission &&
        owner->callbacks.permission(owner->callbacks.context, page, url, kind);
    ICoreWebView2PermissionRequestedEventArgs3 *args3 = NULL;
    if (SUCCEEDED(ICoreWebView2PermissionRequestedEventArgs_QueryInterface(
            args, &IID_ICoreWebView2PermissionRequestedEventArgs3, (void **)&args3))) {
        ICoreWebView2PermissionRequestedEventArgs3_put_SavesInProfile(args3, FALSE);
        ICoreWebView2PermissionRequestedEventArgs3_Release(args3);
    }
    ICoreWebView2PermissionRequestedEventArgs_put_State(args,
        allow ? COREWEBVIEW2_PERMISSION_STATE_ALLOW : COREWEBVIEW2_PERMISSION_STATE_DENY);
    free(page);
    free(url);
    CoTaskMemFree(source);
    CoTaskMemFree(uri);
    return S_OK;
}

static HRESULT download_policy(NimiWebView2 *owner, ICoreWebView2 *sender,
        ICoreWebView2DownloadStartingEventArgs *args) {
    ICoreWebView2DownloadStartingEventArgs_put_Handled(args, TRUE);
    wchar_t *destination = NULL;
    if (owner->callbacks.download) {
        ICoreWebView2DownloadOperation *operation = NULL;
        LPWSTR uri = NULL, path = NULL, source = NULL;
        if (SUCCEEDED(ICoreWebView2DownloadStartingEventArgs_get_DownloadOperation(args, &operation))) {
            ICoreWebView2DownloadOperation_get_Uri(operation, &uri);
            ICoreWebView2DownloadOperation_Release(operation);
        }
        ICoreWebView2DownloadStartingEventArgs_get_ResultFilePath(args, &path);
        ICoreWebView2_get_Source(sender, &source);
        const wchar_t *filename = path ? wcsrchr(path, L'\\') : NULL;
        char *page = wide_to_utf8(source);
        char *url = wide_to_utf8(uri);
        char *name = wide_to_utf8(filename ? filename + 1 : path);
        if (page && url && name) {
            char *chosen = owner->callbacks.download(owner->callbacks.context, page, url, name);
            if (chosen) {
                destination = utf8_to_wide(chosen);
                owner->callbacks.free_string(chosen);
            }
        }
        free(page);
        free(url);
        free(name);
        CoTaskMemFree(source);
        CoTaskMemFree(uri);
        CoTaskMemFree(path);
    }
    if (!destination || FAILED(ICoreWebView2DownloadStartingEventArgs_put_ResultFilePath(
            args, destination)))
        ICoreWebView2DownloadStartingEventArgs_put_Cancel(args, TRUE);
    free(destination);
    return S_OK;
}

/* Each event uses its SDK vtable type and one retained reference to the view owner. */
#define PAGE_HANDLER(prefix, Interface, Args, policy) \
    typedef struct { Interface iface; LONG refs; NimiWebView2 *owner; } prefix##_handler; \
    static ULONG STDMETHODCALLTYPE prefix##_addref(Interface *self) { \
        return (ULONG)InterlockedIncrement(&((prefix##_handler *)self)->refs); \
    } \
    static ULONG STDMETHODCALLTYPE prefix##_release(Interface *self) { \
        prefix##_handler *handler = (prefix##_handler *)self; \
        ULONG refs = (ULONG)InterlockedDecrement(&handler->refs); \
        if (!refs) { owner_release(handler->owner); free(handler); } \
        return refs; \
    } \
    static HRESULT STDMETHODCALLTYPE prefix##_query(Interface *self, REFIID iid, void **out) { \
        *out = NULL; \
        if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_##Interface)) \
            return E_NOINTERFACE; \
        *out = self; \
        prefix##_addref(self); \
        return S_OK; \
    } \
    static HRESULT STDMETHODCALLTYPE prefix##_invoke(Interface *self, ICoreWebView2 *sender, Args *args) { \
        NimiWebView2 *owner = ((prefix##_handler *)self)->owner; \
        return owner->closed || !args ? S_OK : policy(owner, sender, args); \
    } \
    static Interface##Vtbl prefix##_vtbl = {prefix##_query, prefix##_addref, prefix##_release, prefix##_invoke}; \
    static Interface *prefix##_create(NimiWebView2 *owner) { \
        prefix##_handler *handler = calloc(1, sizeof(*handler)); \
        if (!handler) return NULL; \
        handler->iface.lpVtbl = &prefix##_vtbl; \
        handler->refs = 1; \
        handler->owner = owner; \
        owner_addref(owner); \
        return &handler->iface; \
    }

PAGE_HANDLER(navigation, ICoreWebView2NavigationStartingEventHandler,
             ICoreWebView2NavigationStartingEventArgs, navigation_policy)
PAGE_HANDLER(popup, ICoreWebView2NewWindowRequestedEventHandler,
             ICoreWebView2NewWindowRequestedEventArgs, popup_policy)
PAGE_HANDLER(permission, ICoreWebView2PermissionRequestedEventHandler,
             ICoreWebView2PermissionRequestedEventArgs, permission_policy)
PAGE_HANDLER(download, ICoreWebView2DownloadStartingEventHandler,
             ICoreWebView2DownloadStartingEventArgs, download_policy)
#undef PAGE_HANDLER

enum { PAGE_NAVIGATION = 1, PAGE_POPUP = 2, PAGE_PERMISSION = 4, PAGE_DOWNLOAD = 8 };

static void detach_page_policy(NimiWebView2 *owner) {
    if (owner->policy_events & PAGE_NAVIGATION)
        ICoreWebView2_remove_NavigationStarting(owner->webview, owner->navigation_token);
    if (owner->policy_events & PAGE_POPUP)
        ICoreWebView2_remove_NewWindowRequested(owner->webview, owner->popup_token);
    if (owner->policy_events & PAGE_PERMISSION)
        ICoreWebView2_remove_PermissionRequested(owner->webview, owner->permission_token);
    if (owner->download_view) {
        if (owner->policy_events & PAGE_DOWNLOAD)
            ICoreWebView2_4_remove_DownloadStarting(owner->download_view, owner->download_token);
        ICoreWebView2_4_Release(owner->download_view);
        owner->download_view = NULL;
    }
    owner->policy_events = 0;
}

static int attach_page_policy(NimiWebView2 *owner) {
    if (FAILED(ICoreWebView2_QueryInterface(owner->webview, &IID_ICoreWebView2_4,
            (void **)&owner->download_view))) return 0;
#define ADD_POLICY(event, iface, add, view, bit) do { \
        iface *callback = event##_create(owner); \
        if (!callback) goto failed; \
        HRESULT status = add(view, callback, &owner->event##_token); \
        callback->lpVtbl->Release(callback); \
        if (FAILED(status)) goto failed; \
        owner->policy_events |= bit; \
    } while (0)
    ADD_POLICY(navigation, ICoreWebView2NavigationStartingEventHandler,
               ICoreWebView2_add_NavigationStarting, owner->webview, PAGE_NAVIGATION);
    ADD_POLICY(popup, ICoreWebView2NewWindowRequestedEventHandler,
               ICoreWebView2_add_NewWindowRequested, owner->webview, PAGE_POPUP);
    ADD_POLICY(permission, ICoreWebView2PermissionRequestedEventHandler,
               ICoreWebView2_add_PermissionRequested, owner->webview, PAGE_PERMISSION);
    ADD_POLICY(download, ICoreWebView2DownloadStartingEventHandler,
               ICoreWebView2_4_add_DownloadStarting, owner->download_view, PAGE_DOWNLOAD);
#undef ADD_POLICY
    return 1;
failed:
    detach_page_policy(owner);
    return 0;
}
