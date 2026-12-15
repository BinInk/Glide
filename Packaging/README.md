# Glide 安装窗口

`./package.sh` 默认先调用原有构建脚本，保持本机签名验证。也可以仅将已经签好的同版本应用制作成磁盘映像，不会向应用包写入文件。先在项目根目录执行下列命令。

~~~sh
GLIDE_PACKAGE_APP=/Applications/Glide.app ./package.sh
(cd build && shasum -a 256 -c Glide-0.13.0.dmg.sha256)
~~~

包、校验文件和 2× 背景预览都输出到 `build/`，可通过 `GLIDE_BUILD_DIR` 改变输出路径。打包时会检查版本号、构建号和标识符，再验证签名。本机开发证书只用于这台 Mac，不可将本机版作为已公证的公开版本发布。

## 公开测试版

在 Apple Silicon Mac 运行 `./package.sh --public-preview`。它在 `build/public-preview/` 独立编译，使用 ad hoc 签名并验证三个组件，不访问本机开发证书，不安装应用，不覆盖默认构建。该模式忽略本机包路径及输出目录覆盖选项。默认脚本遇到身份检查错误时不会切换为临时签名。

上传 GitHub Release 的文件包括 `Glide-0.13.0-arm64.dmg`、`GlideTranslate-0.13.0.zip` 和各自的 `.sha256` 文件。ZIP 仅含 Browser/GlideTranslate 目录里的扩展文件，应与 DMG 中的 Resources/GlideTranslate 逐项一致。Mac 安装包为测试包，未经 Developer ID 签名和 Apple 公证。新版本要重新核对版本号、架构、哈希和下载地址。校验值仅用于比对文件完整性。

## 界面和资产

- [Lake.swift](Lake.swift) 通过固定种子的多层山脊、松树、雾和水面倒影绘制原创湖景。重绘时运行 `./Packaging/draw.sh`，同步更新官网、离线画布导出资源。之后可重新执行打包和 [短片渲染](../promo/render.sh)。
- [Installer.swift](Installer.swift) 在暂存卷内绘制 680 × 448 点的 1× / 2× TIFF。它写入六条 Finder 图标视图记录，控制窗口尺寸、工具栏、背景和图标位置。仅处理打包脚本自己创建的暂存卷。不要对本机目录直接运行这个工具。
- [Alias.h](Alias.h) 为 Finder 的背景引用生成传统别名记录。使用系统 CoreServices 接口。打包过程只依赖 macOS 与命令行开发工具，无需获取联网依赖或请求 Finder 自动化权限。

## 发行前检查

打开 DMG，确认图标间的箭头与拖入说明位置一致。检查 Applications 指向系统的 /Applications，退出已安装版本后再替换。通过签名与内容比对后，仍需在干净系统上核验安装和公证状态。

本机核验使用 macOS 上已安装的 0.11.9。2026-12-15 用 Finder 打开只读磁盘映像，确认图标位置、中文说明和湖景。已验证主应用、扩展、命令行工具的双向签名要求，映像中的应用目录与已安装副本逐文件相同。没有覆盖当前安装或变更权限。
