# RuntimeKit

RuntimeKit 是一款用 Swift 和 AppKit 编写的 macOS 工具。它通过 Apple 的 `xcodebuild` 批量下载、导出和导入模拟器运行时，方便在多台 Mac 之间复用安装包。

## 安装与更新

从 [GitHub Releases](https://github.com/Cooper-Han/RuntimeKit/releases/latest) 下载 RuntimeKit 的 ZIP，解压后将应用放入「应用程序」。2.5.x 及更早版本需要手动替换一次。2.6.0 版已使用 Developer ID 签名，未进行 Apple 公证，macOS 可能拦截首次启动。

从 2.6.0 起，应用约每天检查一次新版。从 2.6.1 起，可在主页底部点击「检查更新…」。Sparkle 校验更新清单与安装包签名，安装和重启由用户确认。发布流程见 [RELEASING.md](RELEASING.md)。

## 构建与运行

需要 Apple 芯片 Mac、macOS 13 或更高版本，以及与当前系统兼容的完整 Xcode。应用使用 `/Applications/Xcode.app`，可选平台和版本取决于 Xcode 与 Apple 的下载目录。

```sh
git clone https://github.com/Cooper-Han/RuntimeKit.git
cd RuntimeKit
./编译.command
open RuntimeKit.app
```

脚本首次构建会下载并校验 Sparkle 2.10.1，调用 Swift 编译器并进行本地临时签名。可将生成的 `RuntimeKit.app` 拖入「应用程序」。

## 使用

- **下载和导出**　勾选 iOS、watchOS、tvOS 或 visionOS，分别选择系统版本。选定架构与保存位置后点击「开始下载」。每批文件保存在独立目录中。
- **离线导入**　将完整的 `.exportedBundle` 或模拟器 `.dmg` 复制到目标 Mac，点击「导入本地包」。支持多选。导入时通过 macOS 授权框请求管理员权限。
- **停止下载**　勾选「仅可中断的 DMG」只使用 Apple 目录提供的 DMG 直链。若无直链、需要登录或文件验证失败，不会自动改用系统下载。系统托管模式下，停止队列会中止本次命令并跳过后续任务，macOS 可能继续传输。请在 Xcode → Settings → Components 中检查并取消对应的下载。检测到计费网络时需先确认。
- **后台运行**　关闭窗口后任务会继续。点击 Dock 图标或按 ⌘0 恢复窗口，任务结束后按 ⌘Q 退出。
- **网络设置**　版本目录使用系统网络。下载进程可选择跟随系统、请求直连、HTTP/HTTPS 或 SOCKS5。Apple 后台服务可能使用自己的网络设置。

## 开发与测试

`Sources/` 存放应用和版本目录代码，`Resources/` 包含图标与应用配置，`Tools/icon.swift` 用于生成图标。

在已登录桌面的 macOS 环境中运行 `./Tests/run.sh`。测试使用本地模拟目录、安装包和命令行程序，覆盖版本选择、代理参数、队列、取消与窗口恢复。测试产物位于 `.build/`。

参考 [Apple 的 Xcode 组件下载与安装说明](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)。
