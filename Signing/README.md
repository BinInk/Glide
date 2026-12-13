# Glide 的本机更新签名

这条构建路径用于同一台 Mac 上的持续开发和本机试用。构建、打包和更新都复用同一张本机签名证书。不要向其他用户分发本机自签包。对外发行要单独配置 Apple 的 Developer ID Application 证书和公证流程，并为转换签名身份安排一次迁移。

## 首次配置

在项目目录执行 `./setup-signing.sh`。脚本使用 macOS 的 OpenSSL 与 security，在登录钥匙串中加入一张仅限代码签名、非 CA 的证书和不可导出的私钥。导入前在当前用户独占的临时目录生成密钥，导入后清理。脚本没有安装受信任根证书，不会改写隐私数据库，也不会更改其他钥匙串项目的访问控制。

首次签名时 macOS 可能要求确认系统 codesign 对新私钥的访问。请只在本机确认。证书的 SHA-256 指纹保存在用户目录的 `Library/Application Support/Glide Signing/local.mackit.workbench.sha256`。该文件只有公开指纹，不能用来还原私钥。应用本身不需要读取这个文件或私钥。

## 后续更新

- 在原开发账户执行 `./package.sh`。主程序、Finder 扩展和 mackit 先分别签名，之后对三个组件检查独立的标识和同一张证书，再检查打包副本。没有证书、出现重复证书、指纹不匹配或找不到相应私钥时会停止构建。
- 用 `./verify-signing.sh build/Glide.app /Applications/Glide.app` 交叉核对新旧签名。首次从 ad hoc 版过渡时旧版没有证书，交叉核对预期失败。此时仅用 `./verify-signing.sh build/Glide.app` 检查新包。已经固定身份的应用不能以生成新证书的方式修复构建失败。
- 保持安装位置为 `/Applications/Glide.app`，保留用户的历史与密钥。更换私钥、证书到期、重装 macOS、迁移电脑或用户更改隐私设置时，可能需要再次授权。若指纹记录遗失但原钥匙串仍在，重新执行配置脚本可以核对现有证书与安装版并恢复记录。切勿用 `codesign -s -` 对运行版补签。
- 「使用偏好 → 安装与权限状态」显示当前进程签名证书 SHA-256 的前 12 位。转到系统设置再返回可刷新权限状态，也可点「重新检查」。检查本身不会请求授权。截图需要「录屏与系统录音」上方列表的许可，划词和自动粘贴另需辅助功能权限。只给自己需要的功能授权。

## 在开发机上安装下一版

在这台 Mac 退出 Glide 前，先保存需要保留的临时内容。在项目目录执行 `./install-update.sh`，默认使用本次构建的 `build/Glide.app`。也可以将已经挂载的安装盘内的应用路径传给脚本，例如 `./install-update.sh /Volumes/Glide/Glide.app`。脚本只处理当前用户已安装且已完成固定签名迁移的应用。首次安装可从安装盘拖入应用程序目录。

脚本校验两份应用及其扩展和命令行工具，要求新构建号更大。应用还在运行时会退出并提示先保存工作。校验通过后会原子交换应用包中的 Contents，保留应用目录本身并再次验签。复核失败会尝试还原，若系统阻止还原，则保留原版路径并提示。脚本不会操作系统隐私设置。手动拖入 Finder 的安装不经过这道脚本检查。

## 核对依据

macOS 通过代码指定要求识别不同构建。Glide 检查实际指定要求是否同时约束组件标识和证书。编译产生的新 CDHash 可以与旧版不同。开发用自签证书未加入系统信任根，`security find-identity -v` 可能不列出它。构建会用已固定的证书指纹和指定要求做核对，不接受仅同名的替代证书。

参见 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)、[代码签名指南](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html)及[发布公证要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。
