# Glide

一个常驻菜单栏的 macOS 工具箱。按快捷键截一张图、找回刚才复制的内容，或者记下一件事。关掉工作台，快捷键仍然可用。

**0.13.0 开发预览** · [划词翻译](docs/usage.md) · [Chrome 双语扩展](Browser/README.md) · 首次按需下载语言包，无需 API Key。

**已发布的 Glide 0.12.1** · macOS 14+ · Swift / AppKit / SwiftUI · [Apache-2.0](LICENSE)

[下载 Mac 测试版 DMG](https://github.com/BinInk/Glide/releases/download/v0.12.1/Glide-0.12.1-arm64.dmg) · [官网与在线体验](https://binink.github.io/Glide/) · [40 秒演示视频](https://binink.github.io/Glide/#movie) · [发行说明](https://github.com/BinInk/Glide/releases/tag/v0.12.1) · [源码 ZIP](https://github.com/BinInk/Glide/archive/refs/tags/v0.12.1.zip)

安装包适用于 Apple Silicon 和 macOS 14 或更新版本。打开 DMG，把 Glide 拖到「应用程序」。公开测试包使用 ad hoc 临时签名，未经 Apple 公证，系统可能会拦截首次启动。更新时可能需要重新授权。若本机已使用固定开发签名，请继续按原签名方式构建更新。参阅 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

<details>
<summary>核对 0.12.1 安装包</summary>

[下载校验文件](https://github.com/BinInk/Glide/releases/download/v0.12.1/Glide-0.12.1-arm64.dmg.sha256)，保存在 DMG 同一目录，在该目录运行以下命令。

```sh
shasum -a 256 -c Glide-0.12.1-arm64.dmg.sha256
```

SHA-256 为 `01e47a16a18b2bdfc13ad001b2ae7ce1138a91c04f286ef3bbd037f6e64d9f6b`。

</details>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
  <img src="docs/images/home-light.png" width="940" alt="Glide 工作台，左侧为工具，右侧有待办、月历、常用文件和最近结果">
</picture>

## 从快捷键开始

截图还没选好范围时，按 Esc 就能退出。选完范围默认画矩形，松开鼠标直接调整刚画的框的颜色和粗细。先点画布空白处再调，只影响下一笔。

按住 Shift 和 Command，只要记住 X、V、L。新装时仅注册这三组全局快捷键。

| 按键 | 操作 |
| --- | --- |
| ⇧⌘X | 截图。按 1 / 2 / 3 切换截图、滚动和录屏 |
| ⇧⌘V | 剪贴板。先开启记录，输入关键词筛选，用上下键选择，回车取回 |
| ⇧⌘L | 今日待办。输入并回车添加，输入框为空时用上下键选择、空格完成或恢复，Esc 收起 |

老用户保留原设置。在「使用偏好」点击「启用 X / V / L」可切换到新方案，其他全局按键会关闭。随手记、搜索、划词等工具仍能从菜单栏使用。「更多快捷键」可逐项启用、改键。遇到纯文本粘贴等冲突，可按应用暂停。⌘W 关闭当前窗口，⌘Q 退出应用。

### 截一张长图

打开截图后按 **2**，在同一个窗口内框选正文。用鼠标或触控板向下滚动，旁边显示已经拼好的内容和尺寸。遇到缺少重叠的提示，往回滚到预览末尾附近继续。点「完成」去标注，点「调整」可手工裁切。当前只支持向下拼接。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/scroll-dark.png">
  <img src="docs/images/scroll-light.png" width="762" alt="在原窗口下滚，右侧同步显示完整长图的缩略图和像素尺寸">
</picture>

工作台还提供 Finder 新建文件、批量图片处理、Markdown 与 PDF 阅读、录屏、会议记录、AI 渠道和本地自动化。[查看使用指南](docs/usage.md)

## 从源码运行

需要 macOS 和带 Swift 编译器的 Xcode 或 Command Line Tools。当前在 Apple Silicon 上验证。麦克风录屏需要 macOS 15 或更高版本。仓库已包含离线 Markdown 渲染器，构建时无需另行下载依赖。

在仓库根目录打开终端。以下检查不要求签名证书。

```sh
./check.sh
./test.sh
```

本地运行请先读[签名说明](Signing/README.md)。首次签名会在当前用户的登录钥匙串创建本机开发身份。后续升级保留这个身份。

```sh
./setup-signing.sh
./build.sh
open build/Glide.app
```

已安装同名版本时，先保存临时工作，避免同时运行两份应用。默认开发脚本生成固定本机签名版本。独立的测试包构建方式见[打包说明](Packaging/README.md)。

## 数据与权限

- 剪贴板历史需要主动开启，默认保存在内存。开启持久化后在本机存储。待办和速记使用本地日历，不读取系统日历。
- 截图和录屏需要屏幕录制权限。手动滚动截图无需辅助功能授权。自动粘贴、读取其他应用选文等功能用到辅助功能权限。
- AI 服务由用户配置。运行远端模型、健康检查或写作任务可能向所选服务发送内容并产生费用。密钥存放在 macOS 钥匙串。发送前请确认目标渠道和文本。
- 分享前请检查遮挡效果。可编辑的标注工程含原图，公开分享请使用检查过的合成图片。

## 开发与许可

[贡献指南](CONTRIBUTING.md) · [代码地图](docs/architecture.md) · [当前进度](docs/status.md) · [安全反馈](SECURITY.md)

本项目原创代码采用 [Apache License 2.0](LICENSE)。第三方库、图标及商标的许可与署名见 [NOTICE](NOTICE)、[渲染器声明](Bundle/MarkdownRenderers/ThirdPartyNotices.txt) 和 [服务商标志声明](Bundle/ProviderMarks/Notices.txt)。上图由原生视图使用示例内容生成。
