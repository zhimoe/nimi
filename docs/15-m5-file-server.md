# 自定义协议与本地 FileServer

> 更新于 2026-12-02 · 共享 `FileServer` 由 macOS `WKURLSchemeHandler`、Windows WebView2 资源回调和 Linux WebKitGTK URI scheme 统一承载。
> 相关安全与跨平台踩坑（裸 MIME、Origin CORS、Linux GStreamer loopback、CoW 快照、`embedAssets` 编译期校验）见 [踩坑记录](pitfalls.md)。

---

## 1. 当前能力

- **`FileServer` 与多挂载点 VFS**：
  - `newFileServer(root, scheme = "nimi")`、多挂载点内存/磁盘映射与 `embedAssets` 编译期资源内嵌（目录缺失直接编译期报错）。
  - 内部挂载表采用 CoW 不可变 `MountSnapshot` 引用，每请求 O(1) 获取快照，避免高并发下深拷贝内存表。
  - 安全路径规范化（`expandFilename` 后做前缀检查，拒绝 `..` 路径穿越）、目录回退 `index.html` 与常用 MIME 映射。
  - 磁盘分块读取、单段 `Range: bytes=…`（返回 `206` / `416` + `Content-Range`）及 `HEAD` 元数据支持。
- **媒体地址 `window.nimi.fileURL`**：
  - 页面中 `<audio>` / `<video>` 使用 `window.nimi.fileURL("/media/clip.webm")` 获取可流式 seek 地址。
  - Linux WebKitGTK 的 GStreamer 管线不支持自定义协议（[WebKit #301092](https://bugs.webkit.org/show_bug.cgi?id=301092)），因此自动通过带 128-bit 随机路径 token、校验 `Host` 与请求 `Origin` 的窗口专属 loopback HTTP 入口代理访问同一个 `FileServer`，关窗销毁。
- **CORS 与协议边界**：
  - 三端自定义协议与媒体服务按请求 `Origin` 收紧 `Access-Control-Allow-Origin`，不向外部第三方 `http(s)` 来源暴露 `*`。
  - `PageTrust.allowBlank` 仅对显式内联 HTML 窗口生效，URL/FileServer 窗口不信任 `about:blank`。
- **深链与会话隔离**：
  - `nimi.json` 的 `resources` 自动打入发布包资源目录；`urlSchemes` 写入平台注册项并经 `app.onOpenURL` 回调。
  - `WindowOptions.session = smPersistent | smEphemeral` 隔离持久化与临时浏览器数据存储。

## 2. 验证入口

```sh
nim c -r --path:src tests/test_fileserver.nim
NIMI_SMOKE=protocol nim c -r --path:src examples/protocol-native/main.nim
```

## 3. 尚未完成

- 应用自定义路由的异步流式响应接口。
- 每窗口多 scheme / 多 root 注册与自定义缓存策略。
- 按 Session 隔离的 Cookie 写入、单项删除与站点数据清理。
- 内容规则、HTTP 认证与证书错误自定义回调。

详见 [Core Backlog](backlog/core.md)。
