# 开发与发布

## 本地编译

安装 Xcode 后，在本目录运行以下命令。构建脚本默认编译当前 Mac 的架构并进行本机临时签名，未公证。重新签名后可能需要重新授权辅助功能。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test
./scripts/smoke.sh
./scripts/build.sh
open -n -g -W --stdout "$PWD/.build/check.log" dist/GrokBotSidebar.app --args --check
cat .build/check.log
open dist/GrokBotSidebar.app
```

通过 LaunchServices 运行上述检查，避免终端自身的辅助功能权限影响结果。已退出侧边栏时可用 `open --stdout "$PWD/.build/presence.log" dist/GrokBotSidebar.app --args --trace-presence` 记录前十分钟的检测统计和动效位置，不包含名字或聊天内容。正常启动不记录这些信息。

## 发布 GitHub 更新

更新源为 [bbcares1/GrokBot-Sidebar](https://github.com/bbcares1/GrokBot-Sidebar)。仓库与更新公钥保存在 Updates.plist。发布时在项目目录运行以下命令，版本号使用递增的三段数字。

```sh
./scripts/release.sh bbcares1/GrokBot-Sidebar 0.1.2
```

1. 首次运行会在 macOS 钥匙串中生成专用的 Ed25519 签名密钥，项目根目录的 `Updates.plist` 仅保存仓库名和公钥。保留这个文件和原签名密钥，私钥不要上传到 GitHub。
2. 脚本只在本地打包。在 GitHub 创建标签为 `v0.1.2` 的正式 Release，把 `dist/releases/v0.1.2/` 中的 `GrokBotSidebar-macOS.zip` 和 `appcast.xml` 一起作为附件上传，保持文件名不变并设为 Latest。不要再修改已签名的文件。
3. 没有内置更新源的旧版本需要手动安装一次已配置的版本。后续运行相同命令，递增版本号和对应标签即可。已配置的侧边栏读取 `https://github.com/bbcares1/GrokBot-Sidebar/releases/latest/download/appcast.xml`，比较应用版本号，验证清单签名、应用标识和压缩包签名。仅发布 Git 标签或源码压缩包无法触发升级。

当前构建使用本机临时签名。Sparkle 的更新签名用于验证发布文件，公开分发仍需考虑 Apple 开发者签名、公证和目标 Mac 架构。更新后 macOS 可能要求重新授权辅助功能。

