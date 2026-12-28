## The platform contract. Every backend implements this; core policy lives
## above it. Calls and callbacks are main-thread only unless noted.

import ../keys
import ../text/range
export keys, range

type
  PlatformCapability* = enum
    pcWebView
    pcNativeUI
    pcCustomScheme
    pcTray
    pcNotification
    pcGlobalShortcut
    pcLoginItem
    pcNowPlaying
    pcFileWatch
    pcPopupMenu
    pcClipboardHTML
    pcSingleInstance

  AppOptions* = object
    name*: string
    identifier*: string

  PlatformPoint* = object
    x*, y*: float32

  PlatformRect* = object
    x*, y*, w*, h*: float32

  MouseButton* = enum
    mbLeft
    mbRight
    mbMiddle

  CursorShape* = enum
    csDefault
    csPointer
    csText
    csMove
    csEwResize
    csNsResize

  PlatformDisplay* = object
    id*: string
    name*: string
    x*, y*: float32
    width*, height*: float32
    workX*, workY*: float32
    workWidth*, workHeight*: float32
    scale*: float32
    primary*: bool

  PlatformTheme* = object
    dark*: bool
    accentR*, accentG*, accentB*: float32

  PlatformSchemeRequest* = object
    path*: string
    httpMethod*: string
    rangeHeader*: string

  PlatformResource* = object
    status*: int
    mime*: string
    data*: string
    contentLength*: int64
    contentRange*: string
    acceptRanges*: bool
    filePath*: string        ## A disk body uses fileOffset and contentLength.
    fileOffset*: int64

  PlatformSchemeHandler* = proc(req: PlatformSchemeRequest): PlatformResource {.closure, gcsafe.}
  PlatformEvalCallback* = proc(resultJson: string, error: string) {.closure.}

  PageNavigation* = object
    url*: string
    userInitiated*: bool

  PagePermissionKind* = enum
    ppCamera, ppMicrophone, ppGeolocation, ppNotifications, ppClipboardRead,
    ppOther

  PagePermissionRequest* = object
    origin*: string
    kinds*: set[PagePermissionKind]

  PageDownloadRequest* = object
    url*, suggestedFilename*: string

  PageTrust* = object
    origins*: seq[string]
    scheme*: string
    mappedScheme*: string
    allowBlank*: bool

  PageOptions* = object
    trustedOrigins*: seq[string]  ## Additional exact HTTP(S) origins.
    preload*: string              ## Runs in trusted main frames after the bridge.
    onNavigate*: proc(request: PageNavigation): bool {.closure.}
    onNewWindow*: proc(request: PageNavigation) {.closure.}
    onPermission*: proc(request: PagePermissionRequest): bool {.closure.}
    onDownload*: proc(request: PageDownloadRequest): string {.closure.}

  DropData* = object
    files*: seq[string]
    urls*: seq[string]
    text*: string

  PlatformWindowOptions* = object
    title*: string
    width*, height*: int # Client dimensions in logical pixels (Windows: 96-DPI DIPs).
    resizable*: bool
    html*: string
    url*: string
    secret*: string
    token*: string
    content*: bool
    scheme*: string
    fileRoot*: string
    serveScheme*: PlatformSchemeHandler
    userDataDir*: string
    ephemeral*: bool
    page*: PageOptions
    acceptDrops*: bool
    ime*: bool
    # Withhold the click that makes a non-key window key from its content
    # (macOS). Other platforms ignore it.
    consumeActivationClick*: bool

  SurfaceTarget* = object
    handle*: pointer     ## NSView (macOS), HWND (Windows), GtkPicture (Linux)
    context*: pointer    ## CGContext (macOS), HDC (Windows), cairo_t (Linux)
    scale*: float32

  EditCommand* = enum
    ecNone
    ecMoveLeft, ecMoveRight, ecMoveUp, ecMoveDown
    ecSelectLeft, ecSelectRight, ecSelectUp, ecSelectDown
    ecMoveHome, ecMoveEnd
    ecDeleteBackward, ecDeleteForward
    ecInsertNewline
    ecPageUp, ecPageDown
    ecInsertTab, ecInsertBacktab
    ecCancel
    ecSelectAll, ecCopy, ecCut, ecPaste, ecUndo, ecRedo

  MenuRole* = enum
    mrNone = ""
    mrQuit = "quit"
    mrAbout = "about"
    mrHide = "hide"
    mrHideOthers = "hideOthers"
    mrShowAll = "showAll"
    mrBringAllToFront = "bringAllToFront"
    mrClose = "close"
    mrMinimize = "minimize"
    mrZoom = "zoom"
    mrFullScreen = "fullscreen"
    mrUndo = "undo"
    mrRedo = "redo"
    mrCut = "cut"
    mrCopy = "copy"
    mrPaste = "paste"
    mrSelectAll = "selectAll"
    mrDelete = "delete"

  SurfaceHandler* = object
    windowId*: uint64
    draw*: proc(ctx: pointer, width, height: float32) {.closure.}
    drawTarget*: proc(target: SurfaceTarget, width, height: float32) {.closure.}
    detach*: proc(targetHandle: pointer) {.closure.}
    mouseDown*: proc(x, y: float32, clicks: int) {.closure.}
    mouseDownEx*: proc(x, y: float32, clicks: int, button: MouseButton,
                       modifiers: uint32) {.closure.}
    mouseUp*: proc(x, y: float32) {.closure.}
    mouseUpEx*: proc(x, y: float32, button: MouseButton,
                     modifiers: uint32) {.closure.}
    mouseMoved*: proc(x, y: float32) {.closure.}
    mouseLeave*: proc() {.closure.}
    scroll*: proc(x, y, dy: float32) {.closure.}
    scrollHorizontal*: proc(x, y, dx: float32): bool {.closure.}
    keyDown*: proc(key: string, modifiers: uint32) {.closure.}
    keyUp*: proc(key: string, modifiers: uint32) {.closure.}
    copy*: proc() {.closure.}
    cut*: proc() {.closure.}
    paste*: proc() {.closure.}
    selectAll*: proc() {.closure.}
    cancelInput*: proc(composition: bool) {.closure.}
    undo*: proc() {.closure.}
    redo*: proc() {.closure.}
    insertText*: proc(text: string, replacement: TextRange) {.closure.}
    setMarkedText*: proc(text: string, selected, replacement: TextRange) {.closure.}
    unmarkText*: proc() {.closure.}
    hasMarkedText*: proc(): bool {.closure.}
    textInputActive*: proc(): bool {.closure.}
    markedRange*: proc(): TextRange {.closure.}
    selectedRange*: proc(): TextRange {.closure.}
    attributedSubstring*: proc(range: TextRange): string {.closure.}
    textLength*: proc(): int {.closure.}
    characterIndexAt*: proc(x, y: float32): int {.closure.}
    caretRect*: proc(): PlatformRect {.closure.}
    command*: proc(cmd: EditCommand): bool {.closure.}

  WindowHandler* = object
    windowId*: uint64
    shouldClose*: proc(id: uint64): bool {.closure.}
    closed*: proc(id: uint64) {.closure.}
    message*: proc(id: uint64, msg: string) {.closure.}
    titleChanged*: proc(id: uint64, title: string) {.closure.}
    focused*: proc(id: uint64) {.closure.}
    blurred*: proc(id: uint64) {.closure.}
    frame*: proc(id: uint64, time, dt: float64) {.closure.}
    drop*: proc(data: DropData): bool {.closure.}
    surface*: SurfaceHandler

  AppHandler* = object
    ready*: proc() {.closure.}
    quitRequested*: proc(): bool {.closure.}
    terminated*: proc() {.closure.}
    openURL*: proc(url: string) {.closure.}
    openFiles*: proc(paths: seq[string]) {.closure.}
    dispatch*: proc() {.closure.}

  PlatformMenuItemKind* = enum
    pmiNormal
    pmiSeparator
    pmiSubmenu
    pmiCheckbox

  PlatformMenuItem* = object
    label*: string
    kind*: PlatformMenuItemKind
    role*: MenuRole
    accelerator*: string
    id*: uint32
    checked*: bool
    enabled*: bool
    submenu*: seq[PlatformMenuItem]

  PlatformMenu* = object
    items*: seq[PlatformMenuItem]

  MenuHandler* = object
    select*: proc(id: uint32) {.closure.}

  PlatformCookie* = object
    name*, value*, domain*, path*: string
    secure*, httpOnly*: bool

  PlatformFileEventKind* = enum
    pfeCreated, pfeModified, pfeRemoved, pfeRenamed

  PlatformFileEvent* = object
    path*: string
    kind*: PlatformFileEventKind

  NativeFileWatcher* = ref object
    id*: uint64
    close*: proc() {.closure.}

  PlatformNotification* = object
    title*, subtitle*, body*: string
    onClick*: proc() {.closure.}

  PlatformMediaCommand* = enum
    pmcPlay, pmcPause, pmcTogglePlayPause, pmcStop, pmcNext, pmcPrevious, pmcSeek

  PlatformNowPlayingInfo* = object
    title*, artist*, album*: string
    artwork*: seq[byte]
    duration*, position*: float64
    playing*: bool
    commands*: set[PlatformMediaCommand]

  PlatformTrayOptions* = object
    title*, tooltip*: string

  NativeTray* = ref object
    id*: uint64
    setTitle*: proc(title: string) {.closure.}
    setTooltip*: proc(tooltip: string) {.closure.}
    setMenu*: proc(menu: PlatformMenu, h: MenuHandler) {.closure.}
    remove*: proc() {.closure.}

  Dialogs* = ref object
    open*: proc(title, defaultPath: string, multiple, directory: bool): seq[string] {.closure.}
    openWith*: proc(title, defaultPath: string, multiple, directory: bool,
                    filters: seq[string]): seq[string] {.closure.}
    save*: proc(title, defaultPath: string): string {.closure.}
    saveWith*: proc(title, defaultPath, defaultExtension: string,
                    filters: seq[string]): string {.closure.}
    message*: proc(title, text: string): int {.closure.}
    messageWith*: proc(title, text: string,
                       buttons: seq[string]): int {.closure.}

  Clipboard* = ref object
    readText*: proc(): string {.closure.}
    writeText*: proc(text: string) {.closure.}
    readHTML*: proc(): string {.closure.}
    writeHTML*: proc(html: string) {.closure.}
    readFiles*: proc(): seq[string] {.closure.}
    writeFiles*: proc(paths: seq[string]) {.closure.}
    readImage*: proc(): string {.closure.}
    writeImage*: proc(png: string) {.closure.}
    clear*: proc() {.closure.}

  NativeWindow* = ref object
    id*: uint64
    setTitle*: proc(title: string) {.closure.}
    show*: proc() {.closure.}
    hide*: proc() {.closure.}
    focus*: proc() {.closure.}
    close*: proc() {.closure.}
    center*: proc() {.closure.}
    minimize*: proc() {.closure.}
    deminimize*: proc() {.closure.}
    zoom*: proc() {.closure.}
    toggleFullScreen*: proc() {.closure.}
    isFullScreen*: proc(): bool {.closure.}
    isFocused*: proc(): bool {.closure.}
    isVisible*: proc(): bool {.closure.}
    isMinimized*: proc(): bool {.closure.}
    isMaximized*: proc(): bool {.closure.}
    setSize*: proc(width, height: int) {.closure.}
    setPosition*: proc(x, y: int) {.closure.}
    getSize*: proc(width, height: var int) {.closure.}
    getPosition*: proc(x, y: var int) {.closure.}
    setAppearance*: proc(dark: bool) {.closure.}
    setResizable*: proc(resizable: bool) {.closure.}
    setAlwaysOnTop*: proc(always: bool) {.closure.}
    setCursor*: proc(cursor: CursorShape) {.closure.}
    popupMenu*: proc(menu: PlatformMenu, h: MenuHandler, x, y: int) {.closure.}
    loadHTML*: proc(html: string, baseURL: string) {.closure.}
    loadURL*: proc(url: string) {.closure.}
    updatePageTrust*: proc(trust: PageTrust) {.closure.}
    eval*: proc(js: string) {.closure.}
    evalWithResult*: proc(js: string, cb: PlatformEvalCallback) {.closure.}
    requestFrame*: proc() {.closure.}
    startAnimation*: proc(fps: int) {.closure.}
    stopAnimation*: proc() {.closure.}
    testClick*: proc(x, y: float32) {.closure.}
    testKey*: proc(keyCode: int) {.closure.}
    testKeyText*: proc(text: string) {.closure.}
    testKeyMods*: proc(keyCode: int, modifiers: uint32) {.closure.}
    testMenuKey*: proc(keyCode: int, modifiers: uint32) {.closure.}
    destroy*: proc() {.closure.}

  Backend* = ref object
    name*: string
    capabilities*: proc(): set[PlatformCapability] {.closure.}
    webViewAvailable*: proc(): bool {.closure.}
    init*: proc(h: AppHandler, opts: AppOptions) {.closure.}
    run*: proc() {.closure.}
    quit*: proc() {.closure.}
    shutdown*: proc() {.closure.}
    signal*: proc() {.closure.}
    step*: proc() {.closure.}
    wake*: proc() {.closure.}
    isMainThread*: proc(): bool {.closure.}
    newWindow*: proc(opts: PlatformWindowOptions,
                     h: WindowHandler): NativeWindow {.closure.}
    setMenu*: proc(menu: PlatformMenu, h: MenuHandler) {.closure.}
    newTray*: proc(opts: PlatformTrayOptions): NativeTray {.closure.}
    notify*: proc(n: PlatformNotification) {.closure.}
    setNowPlaying*: proc(info: PlatformNowPlayingInfo) {.closure.}
    clearNowPlaying*: proc() {.closure.}
    setMediaCommandHandler*: proc(fn: proc(cmd: PlatformMediaCommand,
                                           position: float64)) {.closure.}
    watchFiles*: proc(path: string,
                      h: proc(e: PlatformFileEvent)): NativeFileWatcher {.closure.}
    getCookies*: proc(cb: proc(cookies: seq[PlatformCookie])) {.closure.}
    clearCookies*: proc(cb: proc()) {.closure.}
    registerShortcut*: proc(accel: string, fn: proc()): bool {.closure.}
    unregisterShortcut*: proc(accel: string): bool {.closure.}
    unregisterAllShortcuts*: proc() {.closure.}
    setOpenAtLogin*: proc(enabled: bool) {.closure.}
    openAtLogin*: proc(): bool {.closure.}
    wasOpenedAtLogin*: proc(): bool {.closure.}
    screens*: proc(): seq[PlatformDisplay] {.closure.}
    cursorPosition*: proc(): PlatformPoint {.closure.}
    themeInfo*: proc(): PlatformTheme {.closure.}
    onDisplayChanged*: proc(cb: proc()) {.closure.}
    onThemeChanged*: proc(cb: proc()) {.closure.}
    dialogs*: Dialogs
    clipboard*: Clipboard

  BackendError* = object of CatchableError
  ClipboardError* = object of BackendError
  UnsupportedBackendError* = object of BackendError

var currentBackend*: Backend

proc parseMenuRole*(role: string): MenuRole =
  ## Convert a role name string to `MenuRole`, raising `ValueError` on typos.
  case role
  of "": mrNone
  of "quit": mrQuit
  of "about": mrAbout
  of "hide": mrHide
  of "hideOthers": mrHideOthers
  of "showAll": mrShowAll
  of "bringAllToFront": mrBringAllToFront
  of "close": mrClose
  of "minimize": mrMinimize
  of "zoom": mrZoom
  of "fullscreen": mrFullScreen
  of "undo": mrUndo
  of "redo": mrRedo
  of "cut": mrCut
  of "copy": mrCopy
  of "paste": mrPaste
  of "selectAll": mrSelectAll
  of "delete": mrDelete
  else:
    raise newException(ValueError, "Unknown menu role: " & role)
