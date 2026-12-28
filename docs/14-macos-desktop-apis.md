# macOS 桌面 API

> 更新于 2026-12-02 · 对应 `src/nimi/platform/darwin/`。
> 跨平台总览见 [开发基线](28-remediation-status.md)，尚未实现与真机验收待办见 [macOS Backlog](backlog/macos.md)，踩坑防回归见 [踩坑记录](pitfalls.md)。

---

## 1. 已实现能力

| 能力 | API | Darwin 实现 |
|---|---|---|
| 显示器与光标 | `screens()`、`primaryDisplay()`、`cursorPosition()`、`onScreensChanged()` | `NSScreen`（左上原点统一换算、工作区扣除菜单栏/Dock） |
| 主题与外观 | `themeInfo()`、`isDark()`、`accentColor()`、`onThemeChanged()` | AppKit 有效外观 + 分布式通知兜底 |
| 窗口焦点与控制 | `focusedWindow()`、`center/minimize/deminimize/zoom/toggleFullScreen/setSize/setPosition/setResizable/setAlwaysOnTop/hide/focus/getSize/getPosition/isVisible/isMinimized/isMaximized` | `NSWindow`（建窗前先登记窗口表，全部写操作带 `not closed` 守卫） |
| 首次激活点击 | `WindowOptions.consumeActivationClick` | 运行时子类 `NimiWebView` / `NimiSurfaceView` 覆盖 `acceptsFirstMouse:` |
| 菜单与右键弹出 | `setMenu`、`setMenuItemEnabled/Checked`、`popupMenu` | `NSMenu` + 运行时 target 按实例隔离回调 |
| 托盘 | `newTray`、`Tray.setTitle/setTooltip/setMenu/remove` | `NSStatusItem` + `NSMenu`（文字标题） |
| 通知 | `notify`、`NotificationOptions.onClick` | 打包应用优先 `UNUserNotificationCenter`（授权与点击回调），非打包环境回退 |
| 全局快捷键 | `registerGlobalShortcut` / `unregister*` | Carbon `RegisterEventHotKey`（无需 Input Monitoring 权限） |
| 对话框 | `dialog.open/save/message/confirm` | `NSOpenPanel` / `NSSavePanel` / `NSAlert`（统一 0-based 按钮索引） |
| 剪贴板与拖放 | 文本 / HTML / 文件 / PNG 剪贴板、原生文件/文本/链接拖入 | `NSPasteboard`、`NSDraggingDestination` |
| 媒体控制 | `setNowPlaying`、`clearNowPlaying`、`onMediaCommand` | 懒加载 `MediaPlayer.framework`（`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` + `MPMediaItemArtwork`） |
| 登录项 | `app.setOpenAtLogin/openAtLogin/wasOpenedAtLogin` | macOS 13+ `SMAppService`，macOS 12 回退 `~/Library/LaunchAgents`；在 `applicationDidFinishLaunching:` 读取 launch Apple Event |

## 2. 关键实现决策

- **屏幕坐标**：统一为左上原点，Darwin 后端负责与 AppKit 左下原点互转；主屏取 `NSScreen.screens[0]`。
- **新建窗口焦点**：终端直接拉起时 AppKit 可能不发首个 key-window 通知，建窗时乐观标记 focused，后续由真实 focus/blur 纠正。
- **登录项边界**：`setOpenAtLogin` 要求运行在 `.app` 包内，未打包进程抛出明确 `BackendError`。

## 3. 验证入口

```sh
NIMI_SMOKE=desktop nim c -r --path:src examples/desktop-native/main.nim
./scripts/test.sh   # 含 test_desktop / test_window_options / test_darwin_login
```

未实现项（Keychain/Secrets、Power/App Nap、Network/Proxy、托盘图标/模板图、拖放源、Dock API、真实媒体键与登录项审批实机验收等）统一跟踪在 [macOS Backlog](backlog/macos.md)。
