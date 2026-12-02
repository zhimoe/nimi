# macOS CI 与构建产物

> 更新于 2026-11-30（v0.6.8 开发版）。覆盖 M7 中的自动化静态门禁、测试发现、示例打包与多平台 Release 工作流。

## 工作流

[macOS CI](../.github/workflows/macos.yml) 在 `macos-15` runner 上安装 Nim 2.4.0，首先运行
`./scripts/check.sh`（跨三平台静态类型与 `UnusedImport` 校验），再执行 `./scripts/test.sh`，编译 CLI，并构建 `desktop-native`、`protocol-native`、
`notes`、`music`、`shred-native`、`shred-metal` 的 `.app` 与 DMG。
DMG 通过带重试的 `hdiutil verify` 校验后作为 `nimi-demo-dmgs` 上传，保留 7 天。推送 `v*` 标签时，[Release workflow](../.github/workflows/release.yml) 自动构建三平台 CLI 与代表性安装包并上传至 GitHub Release。

CLI 按构建架构使用 `dist/darwin-arm64/` 或 `dist/darwin-amd64/`。当前 workflow
使用单一 runner。发布版双架构、Developer ID 签名、公证与升级验证见 [macOS backlog](backlog/macos.md)。

## 验证结果

- 2026-11-30 本机 macOS 27.2 arm64 与 Nim 2.4.2 通过 38 个测试文件，CI 清单中的 6 个示例 DMG 构建并通过 `hdiutil verify`。解压 v0.6.8 候选 CLI 包后，`init`、`generate` 和生成结果的 TypeScript 检查均通过。
- 2026-11-29（v0.6.0），本地 macOS arm64 / Nim 2.4.2 通过三端静态检查、36 个测试文件（202 项断言）与 11 项窗口/WebView/Metal 冒烟测试，8 个示例 DMG 均通过 `hdiutil verify` 校验。
- 2026-11-24，本地 macOS arm64 / Nim 2.4.2 全量测试通过，共 192 项。CI 清单中的六个示例均重新构建并通过 DMG 校验。
- 2026-11-22，GitHub Actions 的测试与 CLI 构建通过。示例构建阶段执行
  `hdiutil verify` 检查 `nimi-protocol-0.1.0.dmg` 时返回 `Resource temporarily unavailable`，随后跳过 DMG 上传。
  [失败运行](https://github.com/zhimoe/nimi/actions/runs/44978676441)
- v0.6.0 的 `fdffc03` 通过了测试、示例 DMG 校验及上传。[成功运行](https://github.com/zhimoe/nimi/actions/runs/46169960534)
- 后续 `90a76b4` 的 WebView 媒体 seek 测试在目标 4.5 秒处提前收到位置 0，导致构建步骤跳过。v0.6.8 测试等待媒体可播放，并以到达目标位置判定 seek 成功。远端复核待新提交运行。[失败运行](https://github.com/zhimoe/nimi/actions/runs/46239757805)

## 本地复核

```sh
./scripts/test.sh
nim c -d:release --hints:off -o:nimi src/nimi/cli.nim

for example in desktop-native protocol-native notes music shred-native shred-metal; do
  ./nimi build "examples/$example" || exit
done
for dmg in examples/*/dist/darwin-*/*.dmg; do
  hdiutil verify "$dmg" || exit
done
```

其他平台以及系统交互的验收入口见 [开发基线](28-remediation-status.md#自动化与实机验收)。
