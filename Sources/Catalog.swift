import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home = "工作台", history = "剪贴板历史", shots = "截图与标注", video = "屏幕录制"
    case shelf = "文件暂存架", files = "新建文件", images = "图片转换", reader = "Markdown 阅读", text = "文本整理"
    case channels = "AI 渠道", setup = "使用偏好", utilities = "桌面小工具"
    case meetings = "会议记录", routines = "自动化"
    var id: Self { self }

    var icon: String {
        switch self {
        case .meetings: return "waveform"
        case .routines: return "rectangle.3.group"
        case .channels: return "point.3.connected.trianglepath.dotted"
        case .utilities: return "eyedropper.halffull"
        case .setup: return "slider.horizontal.3"
        case .home: return "square.grid.2x2"
        case .history: return "list.clipboard"
        case .shots: return "viewfinder"
        case .video: return "video"
        case .shelf: return "tray.2"
        case .files: return "doc.badge.plus"
        case .images: return "photo.on.rectangle.angled"
        case .reader: return "book.pages"
        case .text: return "text.alignleft"
        }
    }
    var detail: String {
        switch self {
        case .meetings: return "录音、本地转写与待办事项"
        case .routines: return "工作空间、下载整理与快捷指令"
        case .channels: return "设置模型、测试连接与切换客户端渠道"
        case .setup: return "快捷键、剪贴板和开始指南"
        case .utilities: return "屏幕取色、二维码与计时"
        case .home: return "浏览全部工具"
        case .history: return "查找文字、图片和文件"
        case .shots: return "框选画面，添加标注或提取文字"
        case .video: return "录制屏幕，保存视频"
        case .shelf: return "收集文件，一次拖到目标窗口"
        case .files: return "从模板创建常用文件"
        case .images: return "批量转换本地图片格式"
        case .reader: return "排版阅读本地 .md 文档"
        case .text: return "整理文本行或格式化 JSON"
        }
    }
    var color: Color { GlideStyle.accent }

}

enum ToolCommand: String, CaseIterable, Identifiable {
    case history, snapshot, ocr, savePNG, record, createFile, convert, read, tidy, shelf, channels, setup, annotate, copyShot, compress, imageOCR, floatingShelf, utilities, shortcutCard, recoverShot
    case smartClip, pasteFile, upload, selectionBar, privacyCover, meetings, workspace, organize, recipes, knowledge, compareAI
    case aiWrite, aiClients, aiUsage, timeStamp, urlEncode, urlDecode, baseEncode, baseDecode, uuid, sha256, jsonPretty, jsonCompact, compareLines, jot, tasks
    var id: Self { self }
    var page: Page {
        switch self {
        case .smartClip: return .history
        case .pasteFile: return .files
        case .jot, .tasks: return .home
        case .upload: return .shelf
        case .selectionBar: return .text
        case .privacyCover: return .shots
        case .meetings: return .meetings
        case .workspace,.organize,.recipes: return .routines
        case .knowledge,.compareAI: return .channels
        case .history: return .history
        case .channels, .aiWrite, .aiClients, .aiUsage: return .channels
        case .setup, .shortcutCard: return .setup
        case .utilities: return .utilities
        case .snapshot, .annotate, .copyShot, .recoverShot, .ocr, .savePNG: return .shots
        case .record: return .video
        case .createFile: return .files
        case .convert, .compress, .imageOCR: return .images
        case .read: return .reader
        case .shelf, .floatingShelf: return .shelf
        case .tidy, .timeStamp, .urlEncode, .urlDecode, .baseEncode, .baseDecode, .uuid, .sha256, .jsonPretty, .jsonCompact, .compareLines: return .text
        }
    }
    var title: String {
        switch self {
        case .smartClip: return "处理剪贴板内容"
        case .pasteFile: return "剪贴板粘贴为文件"
        case .tasks: return "今日待办清单"
        case .jot: return "随手记"
        case .upload: return "上传助手"
        case .selectionBar: return "划词工具栏"
        case .privacyCover: return "智能遮挡当前画布"
        case .meetings: return "会议录音与转写"
        case .workspace: return "工作空间"
        case .organize: return "整理下载文件夹"
        case .recipes: return "个人快捷指令"
        case .knowledge: return "本地知识库"
        case .compareAI: return "多模型对比"
        case .aiWrite: return "AI 写作"
        case .aiClients: return "AI 客户端与项目"
        case .aiUsage: return "AI 用量统计"
        case .timeStamp: return "时间戳与日期互转"
        case .urlEncode: return "URL 编码"
        case .urlDecode: return "URL 解码"
        case .baseEncode: return "Base64 编码"
        case .baseDecode: return "Base64 解码"
        case .uuid: return "生成 UUID"
        case .sha256: return "计算 SHA-256"
        case .jsonPretty: return "格式化 JSON"
        case .jsonCompact: return "JSON 压成一行"
        case .compareLines: return "文本逐行对比"
        case .shortcutCard: return "快捷键速查卡"
        case .compress: return "按目标体积压缩图片"
        case .imageOCR: return "从图片文件提取文字"
        case .floatingShelf: return "打开浮动暂存架"
        case .snapshot: return "区域截图"
        case .annotate: return "截图并标注"
        case .copyShot: return "截图直接复制"
        case .recoverShot: return "重新复制上次截图"
        case .ocr: return "识别屏幕文字"
        case .savePNG: return "截图存为 PNG"
        default: return page.rawValue
        }
    }
    func keys(_ shortcuts: ShortcutSettings) -> String? {
        switch self {
        case .tasks: return shortcuts.hint(.tasks)
        case .aiWrite: return shortcuts.hint(.writing)
        case .jot: return shortcuts.hint(.jot)
        case .upload: return shortcuts.hint(.upload)
        case .selectionBar: return shortcuts.hint(.selectionBar)
        case .history: return shortcuts.hint(.history)
        case .snapshot: return shortcuts.hint(.screenshot)
        case .ocr: return shortcuts.hint(.ocr)
        default: return nil
        }
    }
    private var aliases: String {
        switch self {
        case .smartClip: return "智能剪贴板 内容快选 链接清理 脱敏 剪贴板处理"
        case .pasteFile: return "粘贴成文件 粘贴为文件 剪贴板存为图片"
        case .tasks: return "今天 清单 列表 todo list tasks"
        case .jot: return "添加待办 速记 笔记 todo note"
        case .upload: return "上传 附件 下载目录 最近文件 upload"
        case .selectionBar: return "划词 选词 朗读"
        case .privacyCover: return "智能打码 自动遮挡 隐私保护 截图脱敏"
        case .meetings: return "录音 转文字 会议 转写 纪要 待办 speech"
        case .workspace: return "窗口布局 保存桌面 恢复工作空间 workspace"
        case .organize: return "下载整理 文件整理 自动归类"
        case .recipes: return "自动化 workflow 自定义流程"
        case .knowledge: return "知识库 本地问答 文档检索"
        case .compareAI: return "AI对比 模型比较 model comparison"
        case .history: return "clipboard paste copy 复制 粘贴 历史"
        case .channels: return "ai ccswitch provider 模型 切换 渠道 配置 api key ollama deepseek gemini openrouter 百炼 硅基流动"
        case .aiWrite: return "AI 翻译 润色 解释 摘要 写作"
        case .aiClients: return "ccswitch claude code codex mcp 技能 提示词 绑定 cli 代理 proxy"
        case .aiUsage: return "费用 token 余额 用量 成本 统计"
        case .timeStamp: return "timestamp 时间戳 unix 秒 毫秒 utc 日期"
        case .urlEncode: return "url encode urlencode 网址编码"
        case .urlDecode: return "url decode urldecode 网址解码"
        case .baseEncode: return "base64 b64 encode 编码"
        case .baseDecode: return "base64 b64 decode 解码"
        case .uuid: return "uuid guid 随机 批量"
        case .sha256: return "hash sha256 摘要 哈希"
        case .jsonPretty: return "json 格式化 美化 pretty"
        case .jsonCompact: return "json压缩 压缩 单行 minify"
        case .compareLines: return "diff 文本比较 对比"
        case .utilities: return "取色 二维码 扫码 QR HEX RGB 防休眠 专注 计时"
        case .setup: return "setup onboarding 引导 权限 快捷键 设置 偏好"
        case .annotate: return "annotation 截屏 标注 遮挡 打码 画箭头 文字"
        case .recoverShot: return "找回 最近截图 上一张 上次截图 重新复制 recopy last"
        case .snapshot, .copyShot, .savePNG: return "screen screenshot capture 截图 截屏"
        case .ocr: return "OCR 截屏取词 取词 文字识别 提取文字 识字"
        case .record: return "record video 录屏 视频"
        case .createFile: return "new txt csv html yaml json 创建 右键"
        case .shortcutCard: return "速查 快捷键速查 快捷键列表"
        case .compress: return "压图 图片压缩 目标体积 compress"
        case .imageOCR: return "图片转文字 图片识字 图片OCR"
        case .floatingShelf: return "浮动暂存架 悬浮暂存"
        case .convert: return "image convert png jpg jpeg heic 格式转换"
        case .read: return "md markdown pdf 导出pdf 预览 查看md 阅读器"
        case .shelf: return "shelf drop 收集 拖拽 文件暂存"
        case .tidy: return "去重 trim 空行 排序 文本整理"
        }
    }
    static func targetKB(_ query: String) -> Int? {
        let pattern = #"^(?:压到|压缩到|压至|压缩至)\s*([0-9]+(?:\.[0-9]+)?)\s*(kb|mb)$"#
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let amount = Range(match.range(at: 1), in: text).flatMap({ Double(text[$0]) }),
              let unit = Range(match.range(at: 2), in: text) else { return nil }
        let kb = amount * (text[unit] == "mb" ? 1000 : 1)
        return kb >= 1 && kb <= 1000000 ? Int(kb) : nil
    }
    static func matching(_ input: String) -> [ToolCommand] {
        if targetKB(input) != nil { return [.compress] }
        let words = input.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return allCases }
        // Specific actions must outrank wording shared by the whole tool page.
        let ranked = allCases.enumerated().compactMap { index, command -> (ToolCommand, Int, Int)? in
            let aliases = command.aliases.components(separatedBy: " ")
            var score = 0
            for word in words {
                if command.title.localizedCaseInsensitiveCompare(word) == .orderedSame { score += 8 }
                else if aliases.contains(where: { $0.localizedCaseInsensitiveCompare(word) == .orderedSame }) { score += 5 }
                else if command.title.localizedCaseInsensitiveContains(word) { score += 4 }
                else if command.aliases.localizedCaseInsensitiveContains(word) { score += 2 }
                else if command.page.detail.localizedCaseInsensitiveContains(word) { score += 1 }
                else { return nil }
            }
            return (command, score, index)
        }
        return ranked.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.2 < rhs.2 : lhs.1 > rhs.1
        }.map { $0.0 }
    }
    func run(in model: Workbench) {
        model.recordCommand(self)
        if self == .recoverShot { model.recoverLastCapture(); return }
        model.commandOpen = false
        switch self {
        case .smartClip: model.openQuickContent()
        case .pasteFile: model.pasteToFile(directory:nil)
        case .tasks: model.showTasks()
        case .jot: model.showJot(nil,Date())
        case .upload: model.uploads.present(model)
        case .selectionBar: model.presentSelection()
        case .privacyCover:
            model.show(.shots); model.annotation.suggestPrivacyBlocks()
        case .workspace: model.routines.section = .workspace; model.show(.routines)
        case .organize: model.routines.section = .organize; model.show(.routines)
        case .recipes: model.routines.section = .recipes; model.show(.routines)
        case .knowledge: model.channels.section = .knowledge; model.show(.channels)
        case .compareAI: model.channels.section = .compare; model.show(.channels)
        case .channels: model.channels.section = .providers; model.show(.channels)
        case .aiWrite: model.channels.section = .writing; model.show(.channels)
        case .aiClients: model.channels.section = .clients; model.show(.channels)
        case .aiUsage: model.channels.section = .usage; model.show(.channels)
        case .timeStamp: model.textTools.open(.timestamp); model.show(.text)
        case .urlEncode: model.textTools.open(.encodeURL); model.show(.text)
        case .urlDecode: model.textTools.open(.decodeURL); model.show(.text)
        case .baseEncode: model.textTools.open(.encode64); model.show(.text)
        case .baseDecode: model.textTools.open(.decode64); model.show(.text)
        case .uuid: model.textTools.open(.uuid); model.show(.text)
        case .sha256: model.textTools.open(.sha); model.show(.text)
        case .jsonPretty: model.textTools.open(.json); model.show(.text)
        case .jsonCompact: model.textTools.open(.compactJSON); model.show(.text)
        case .compareLines: model.textTools.open(.diff); model.show(.text)
        case .tidy: model.textTools.open(.unique); model.show(.text)
        case .shortcutCard: model.show(.setup); model.shortcutCard = true
        case .compress:
            let context = model.contextImages
            model.show(.images)
            guard !model.images.working else { model.status = "请等当前批次处理完成。"; return }
            model.images.pdfSelected = false
            model.images.format = .jpeg
            model.images.limitBytes = true
            if let target = Self.targetKB(model.commandQuery) { model.images.targetKilobytes = String(target) }
            if !context.isEmpty { model.images.add(context) }
            if model.images.items.isEmpty { model.images.selectImages() }
        case .imageOCR: model.recognizeFile()
        case .floatingShelf: model.shelf.showFloating()
        case .history: model.pickFromSearch()
        case .snapshot: model.primaryCapture()
        case .annotate: model.capture(.annotate)
        case .copyShot: model.capture(.copy)
        case .ocr: model.capture(.recognize)
        case .savePNG: model.capture(.save)
        default: model.show(page)
        }
    }
}
