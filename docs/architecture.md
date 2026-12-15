# 代码地图

Glide 用 AppKit 管理应用生命周期、菜单、浮窗和事件，使用 SwiftUI 组织主要工具界面。构建入口为根目录脚本。下表中的 Swift 文件默认位于 `Sources/`。

| 入口 | 核心文件 | 重点检查 |
| --- | --- | --- |
| 启动、窗口、快捷键 | `main.swift`、`AppDelegate.swift`、`Shortcuts.swift`、`Panel.swift`、`Workbench.swift` | 关闭与退出、重开、按键冲突、权限变化 |
| 工作台与随手记 | `GlideHome.swift`、`TodayBoard.swift`、`TodayBook.swift`、`JotPanel.swift`、`TaskPanel.swift` | 日期、未完成项、文件身份和焦点 |
| 截屏与标注 | `CaptureScope.swift`、`CaptureTarget.swift`、`FrozenCapture.swift`、`QuickCapture.swift`、`Annotation.swift`、`AnnotationExport.swift` | 屏幕坐标、像素比例、中文输入、遮挡与导出 |
| 长截图与录屏 | `LiveScroll.swift`、`ScrollingCapture.swift`、`ScrollPreview.swift`、`RecordingScope.swift`、`MediaTools.swift` | 拼接重叠、滚动恢复、取消、音视频权限 |
| 剪贴板和划词 | `ClipboardHistory.swift`、`ClipboardPicker.swift`、`ClipPreview.swift`、`SelectionBar.swift` | 保密排除、持久化、原应用焦点、格式 |
| 搜索及本地工具 | `CommandSearch.swift`、`LibrarySearch.swift`、`QuickCalculation.swift`、`LocalOCR.swift` | 输入法组合、数值精度、无网络时的交互 |
| 文档、文件与会议 | `MarkdownReader.swift`、`PDFTools.swift`、`FileShelf.swift`、`MeetingCenter.swift` | 离线渲染、文件替换、音频数据及取消 |
| AI 渠道与写作 | `AIChannels.swift`、`AIWorkspace.swift`、`AIWritingDesk.swift`、`AIUsageHistory.swift` | 模型协议、密钥边界、费用提示、请求取消 |

RegionPicker 从准备截图到结束选区临时监听 Esc，窗口与画布也可响应取消。取消使本次准备标识失效，异步图像回调不能重新打开选区。AnnotationStyle 只在当前工具与最近绘制的对象匹配时应用样式，切换工具或单击空白处即可解除关联。

划词翻译由 SelectionBar 和 LocalTranslation 管理。每次切换语言都创建新的请求标识，旧请求结束时无法覆盖当前内容。仅用户确认后才准备语言包。翻译与 AI 写作相互独立。Browser/GlideTranslate 下的 MV3 扩展在 Chrome 隔离环境中调用内置 Translator，worker 只负责站点授权、选项和命令。打包从明确清单复制扩展，不自动安装。

## 构建与兼容

- `build.sh` 分别编译主应用、`Finder/FinderMenu.swift` 和 `CLI/main.swift`，在临时目录组装并签名，成功后发布到本地构建目录。
- `Bundle/` 保存 Info.plist、权限声明、图标和渲染资源。主应用与 Finder 扩展沿用 `local.mackit.workbench` 及 `local.mackit.workbench.finder`。更新时保持 CLI 和应用的既有签名要求。
- `Tests/` 与 `Previews/` 各自提供入口，复用除 `Sources/main.swift` 外的应用源码。前者执行回归，后者用示例数据生成真实界面图片。
- `Signing/` 存放脚本及操作说明。具体签名身份保存在各开发者的 Mac 上。详见[本机签名](../Signing/README.md)。
