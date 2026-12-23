# 发布 RuntimeKit

从 2.6.0 起，正式版通过 Sparkle 2.10.1 获取 GitHub Releases 中的签名清单。发布前请确认当前分支的测试通过，并递增 Resources/Info.plist 中的 CFBundleShortVersionString 和 CFBundleVersion。后者是 Sparkle 比较的构建号。

在持有 Developer ID Application 证书与 RuntimeKit 更新密钥的 Mac 上运行以下命令。更新密钥由 Sparkle 管理，保存在登录钥匙串，账号为 local.cooper.RuntimeInstaller。仓库只包含公钥。请安全备份原密钥，避免旧版无法验证后续更新。

```sh
./Tests/run.sh
SIGN_IDENTITY="Developer ID Application: 证书名称 (TEAMID)" ./编译.command
./Tools/prepare-update.sh
```

如需公证，在生成更新包之前完成 Apple 公证并装订票据。使用本地 Sparkle 发行包时，可设置环境变量 SPARKLE_ROOT 指向包含 Sparkle.xcframework 和 bin 的目录。

脚本检查签名，在 .build/updates/版本号-构建号 中生成并验证 ZIP 和 appcast.xml。使用同一次构建的两个文件，按 v版本号 创建 GitHub 正式 Release，并将其设为 latest。请勿手工修改已签名的文件。

发布后验证 [线上清单](https://github.com/Cooper-Han/RuntimeKit/releases/latest/download/appcast.xml)，用支持 Sparkle 的旧版本检查更新。第一次从 2.5.x 升级需手动安装。
