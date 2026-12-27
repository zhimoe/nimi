# 从 0.8 迁移到 0.9

升级时将 CLI、框架源码和构建缓存放在同一版本上。重新运行 `nimi version`、`nimi doctor`、`nimi generate <项目目录>` 及 `nimi build <项目目录>`。0.9 分支的版本号为 0.9.0，正式安装包以 GitHub Releases 为准。

## Linux

最低桌面依赖是 GTK 4.14。WebView 改用 WebKitGTK 6.0 和 libsoup 3。GTK3、旧版 WebKitGTK、libsoup 2 的加载路径已移除。依赖内部模块的应用请改用 `import nimi` 和公开窗口接口，移除项目中的 `-d:nimiGtk4`。无法升级桌面的用户可继续使用 0.8。

Ubuntu 24.04 默认构建环境可使用以下命令。

```sh
sudo apt-get update
sudo apt-get install build-essential libgtk-4-1 libwebkitgtk-6.0-4 libsoup-3.0-0 \
  libvulkan-dev libnotify4 shared-mime-info gstreamer1.0-plugins-base gstreamer1.0-plugins-good
```

生成的 deb 默认依赖 WebKitGTK。仅使用原生窗口时，在 `nimi.json` 的根对象加入 `"linux": {"webView": false}` 可去掉 WebKit 和 libsoup 的直接依赖。此选项不会禁止应用主动加载 WebView。Wayland 不提供全局绝对坐标和 X11 式全局按键抓取，应用需要处理快捷键注册返回 false。托盘显示需要桌面提供 StatusNotifierWatcher。

## 原生窗口

| 环境 | 首选路径 | 软件回退 |
| --- | --- | --- |
| macOS 12+ | CAMetalLayer + Metal | CoreGraphics |
| Windows 10/11 | D3D11 + DirectComposition，支持 WARP | GDI |
| Linux X11 / Wayland | Vulkan 1.3 → GDK 纹理 | Cairo |

Windows 默认构建需要能编译 C++ 的 MinGW-w64。Linux 默认构建需要 Vulkan 头文件和加载器，部署时需要 `libvulkan1`。纯 WebView 页面仍由系统 WebView 绘制。自定义 `Content.renderer` 会覆盖框架默认渲染器。

- 运行时设 `NIMI_FORCE_SOFTWARE=1` 可排查驱动或图像问题。
- 构建时将 `"nimFlags": ["-d:nimiCpuOnly"]` 写入项目配置，可关闭默认 GPU 呈现并移除生成 deb 对 Vulkan 的直接依赖。单写进 `config.nims` 不会改变打包元数据。
- `-d:nimiGpu` 用于在软件 Vulkan 上显式运行 GPU 验收。默认在 CPU 类型的 Vulkan 设备上优先使用 Cairo。不要同时设置两个编译开关。
- 文本、图片由平台栅格化后按场景顺序合成。多边形、任意旋转等仍可能触发整帧回退。更换驱动、缩放比例或字体后，请检查真实窗口和 CPU 参考图。

## 上线前检查

先在隔离的用户目录验证首次启动、已有配置、Cookie、深链、下载、文件关联和退出。保留旧安装包和用户数据备份，跨 WebKitGTK 大版本不要假定 Cookie 自动迁移。用 Release 工作流选中待验证分支，保持 tag 为空，确认三个安装任务通过且 publish 跳过。生产签名、公证和升级回滚需要独立验收。
