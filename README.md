# Lumen

原生 macOS 多屏隐私遮罩工具。每块扩展屏可设置图片或纯色，框选多个可见区域；锁定后，系统身份验证成功才能恢复操作或正常退出。

当前为开发预览版。应用层遮罩不替代系统锁屏；外部终止或崩溃后可能露出桌面。保留 macOS 强制退出作为开发期故障恢复手段。

## 下载安装

前往 [GitHub Releases](https://github.com/wscymdb/Lumen/releases)，下载 `.dmg`，打开后将 Lumen 拖到 Applications。也可以下载 `.zip`，解压后将 App 放入“应用程序”。下载使用无需安装 Xcode 或 Swift。

通用版本支持 macOS 14+，包含 Apple Silicon 和 Intel 架构；Intel 硬件仍需实机验证。

当前安装包使用临时签名，尚未做 Developer ID 签名或 Apple 公证。如果系统拦截，先尝试打开一次，再到“系统设置 → 隐私与安全性”中点击 Lumen 的“仍要打开”，按系统提示确认。仅在确认来源可信时操作。[Apple 官方说明](https://support.apple.com/102445)

## 本地环境

- macOS 14 或更高版本；当前构建环境为 Apple Silicon、macOS 26.4、Swift 6.3。
- Xcode Command Line Tools 即可构建，不需要第三方包、Homebrew、Node.js 或服务器。
- 如未安装命令行工具，运行 `xcode-select --install`。
- 完整 Xcode 可选：安装后用 Xcode 打开 `Package.swift`，便于调试与查看代码。日常运行优先使用下方生成的 App 包。

## 构建与运行

在项目目录执行：

```sh
bash scripts/build-app.sh
open build/Lumen.app
```

生成的 `build/Lumen.app` 采用本机临时签名，无需付费开发者账号。它不是经过公证的外部分发版本。不要直接运行 `.build` 里的裸可执行文件测试系统验证；使用具有稳定 bundle 身份的 App 包。

发布配置构建：`bash scripts/build-app.sh release`。

## 打包发布

```sh
bash scripts/package-release.sh
```

默认构建 arm64 + x86_64 通用版本，在 `build/releases/v0.1.0/` 生成 DMG、ZIP 和 SHA-256 校验文件。也可传入 `arm64` 或 `x86_64` 单独打包。DMG 内含应用、Applications 快捷方式和安装说明。

版本号来自 `Resources/Info.plist`。Release 文案见 [v0.1.0 发布说明](docs/releases/v0.1.0.md)。发布前运行 `bash scripts/check.sh`，并确认目标机器上的系统验证与多屏交互。

## 使用

1. 选中左侧显示器，选择图片、背景色和布局。
2. 点击“编辑所有屏幕的选区”，在屏幕上拖动创建矩形；点击选中后移动，拖动任意一个角缩放，Delete 删除。
3. 点击“保存全部”；Esc 或“取消”放弃本次编辑。

4. 选择保持运行和显示器策略。定时选项是“到时允许系统息屏”，不保证立即关屏。
5. 先“测试解锁方式”，再点击“锁定所有屏幕”；锁定前会再次验证身份。
6. 锁定后单击屏幕或按键显示解锁入口，再使用系统密码或 Touch ID 解锁。

设置页和选区编辑工具栏都有“选择整个屏幕”：将当前屏幕的已有选区替换为一个全屏可见区域，不影响其他屏幕。锁定后全屏区域仍只可查看，不能操作。

透明区域有 1% 黑色输入承接层，用于减少完全透明窗口区域的鼠标穿透风险。多屏实际输入拦截、系统验证窗口前后层级、Spaces/全屏与显示器热插拔仍需在目标硬件上验收。

屏幕插拔、分辨率变化或唤醒时，锁定中的屏幕会转为全遮挡，解锁后重新确认选区。镜像显示不能作为不同内容的独立屏幕使用。

配置保存于 `~/Library/Application Support/Lumen/`。图片导入后保存为降采样的本地副本，不依赖原文件后续位置。不采集屏幕内容，也不读取 Codex 数据。

## 验证

```sh
bash scripts/check.sh
```

独立校验程序不依赖 XCTest 或完整 Xcode，涵盖选区坐标裁剪与缩放、无效配置拒绝、解锁回调过期和重入保护、重叠选区渲染和视图命中。渲染检查需要可用的 macOS 图形登录会话。系统密码/Touch ID 与多外接屏需人工实机验收，不将编译通过等同于安全验证。

详细方案见 [docs/design.md](docs/design.md)。

首次体验建议按 [本机验证清单](docs/validation.md) 检查解锁、透明区输入拦截和多屏覆盖。
