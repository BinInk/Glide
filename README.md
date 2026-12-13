# Glide

一个常驻菜单栏的 macOS 工具箱。按快捷键截一张图、找回刚才复制的内容，或者记下一件事。关掉工作台，快捷键仍然可用。

**Glide 0.11.9** · macOS 14+ · Swift / AppKit / SwiftUI · [Apache-2.0](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
  <img src="docs/images/home-light.png" width="940" alt="Glide 工作台，左侧为工具，右侧有待办、月历、常用文件和最近结果">
</picture>

## 从快捷键开始

下面是新安装时的默认组合键。不同应用占用相同按键时，可在「使用偏好」调整或按应用暂停。

| 按键 | 操作 |
| --- | --- |
| ⌃⌥S | 截图。悬停预选窗口，单击空白桌面截当前屏幕，拖动框选局部 |
| ⌃⌥V | 找回剪贴板记录，回车按原格式取回，⌥↩ 取纯文本 |
| ⌃⌥N | 随手记。⌘1 待办，⌘2 速记，回车保存 |
| ⌃⌥空格 | 搜工具、找内容、计算或换算单位 |
| ⌃⌥D | 对选中文字执行翻译、摘要、朗读或搜索 |
| ⌃⌥O | 屏幕取词 |
| ⌃⌥J / ⌃⌥U | 打开暂存架或上传助手 |
| ⌘W / ⌘Q | 在 Glide 中关闭当前窗口或退出应用 |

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

已安装同名版本时，先保存临时工作，避免同时运行两份应用。开发脚本生成的是本机签名版本。当前没有经 Developer ID 签名和公证的公共发行包。

## 数据与权限

- 剪贴板历史需要主动开启，默认保存在内存。开启持久化后在本机存储。待办和速记使用本地日历，不读取系统日历。
- 截图和录屏需要屏幕录制权限。手动滚动截图无需辅助功能授权。自动粘贴、读取其他应用选文等功能用到辅助功能权限。
- AI 服务由用户配置。运行远端模型、健康检查或写作任务可能向所选服务发送内容并产生费用。密钥存放在 macOS 钥匙串。发送前请确认目标渠道和文本。
- 分享前请检查遮挡效果。可编辑的标注工程含原图，公开分享请使用检查过的合成图片。

## 开发与许可

[贡献指南](CONTRIBUTING.md) · [代码地图](docs/architecture.md) · [当前进度](docs/status.md) · [安全反馈](SECURITY.md)

本项目原创代码采用 [Apache License 2.0](LICENSE)。第三方库、图标及商标的许可与署名见 [NOTICE](NOTICE)、[渲染器声明](Bundle/MarkdownRenderers/ThirdPartyNotices.txt) 和 [服务商标志声明](Bundle/ProviderMarks/Notices.txt)。上图由原生视图使用示例内容生成。
