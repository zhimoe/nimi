# EnvMan · 原生环境变量管理器

使用 Nim 和 `nimi/ui` 自绘实现的跨平台原生环境变量管理器（Windows 下管理真实用户/系统注册表变量并支持 UAC 提权，macOS / Linux 或传入 `--demo` 时自动使用内置内存示例数据运行演示模式）。项目关闭 WebView 分发，界面不加载 HTML 或 JavaScript。

![主窗口，macOS 离屏预览](doc/env-main.png)

## 功能特性

支持搜索、筛选、多选、复制、导出、PATH 展开与排序、批量差异预览、写入前备份、撤销、恢复和浅色/深色/跟随系统主题切换。Windows 写入系统变量时可经 UAC 提权，保存前会检查目标变量冲突。

[编辑抽屉](doc/env-sheet.png) · [批量差异](doc/env-batch-diff.png) · [深色界面](doc/env-dark.png)

## 运行与构建

在仓库根目录执行：

```sh
# 直接运行（macOS / Linux 自动进入演示模式；Windows 管理真实注册表，可加 --demo 试用）
nim c -r --path:src examples/envman/main.nim

# 或使用 nimi CLI 开发 / 打包
./nimi dev examples/envman
./nimi build examples/envman
```

- Windows 正式模式的设置和最近 20 份备份放在 `%LOCALAPPDATA%\EnvMan`；演示模式默认使用独立配置目录，也可用 `--data-dir=<路径>` 指定数据目录。
- 离屏截图生成（macOS）：

```sh
nim c -r --path:src examples/envman/capture.nim examples/envman/doc main
nim c -r --path:src examples/envman/capture.nim examples/envman/doc sheet
nim c -r --path:src examples/envman/capture.nim examples/envman/doc batch-diff
nim c -r --path:src examples/envman/capture.nim examples/envman/doc dark
```

## 测试

```sh
./scripts/test.sh test_environment
```

Windows CI 额外运行真实 Win32 绘制与 HKCU 临时变量测试：`tests/test_environment_windows.nim` 与 `tests/test_environment_app_windows.nim`。
