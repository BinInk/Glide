import AppKit
import NaturalLanguage
import SwiftUI
import Translation

enum GlideLanguage: String, CaseIterable, Identifiable {
    case zh = "zh-Hans", en, ja, ko, traditional = "zh-Hant", fr, de, es, pt, it, ru, ar, tr, vi, th, id, hi, nl, pl, uk
    var id: String { rawValue }
    var locale: Locale.Language { .init(identifier:rawValue) }
    var name: String {
        switch self {
        case .zh: return "简体中文"
        case .traditional: return "繁體中文"
        default: return Locale(identifier:"zh-Hans").localizedString(forLanguageCode:rawValue) ?? rawValue
        }
    }
    var chinese: Bool { self == .zh || self == .traditional }
    static func detect(_ input:String) -> Self? {
        let sample = String(input.prefix(1500))
        let letters = sample.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return nil }
        let code = NLLanguageRecognizer.dominantLanguage(for:sample)?.rawValue
        if letters.contains(where:{ (0x3040...0x30ff).contains($0.value) }) { return .ja }
        if letters.contains(where:{ (0xac00...0xd7af).contains($0.value) }) { return .ko }
        if letters.contains(where:{ (0x4e00...0x9fff).contains($0.value) }), code != "ja" {
            return code == "zh-Hant" ? .traditional : .zh
        }
        if letters.count < 12 && letters.allSatisfy({ $0.isASCII }) { return .en }
        return code.flatMap(Self.init(rawValue:))
    }
}

struct LocalTranslation: Identifiable {
    enum Step: Equatable {
        case choose, checking, needsPack, running(download:Bool), result(String), note(String)
    }
    let id = UUID()
    let text: String
    var from: GlideLanguage?
    var to: GlideLanguage
    var step: Step
    init(_ text:String, from:GlideLanguage? = nil, to:GlideLanguage? = nil) {
        self.text = text
        self.from = from ?? GlideLanguage.detect(text)
        self.to = to ?? (self.from?.chinese == true ? .en : .zh)
        if self.from == nil { step = .choose }
        else if self.from == self.to { step = .note("原文和译文语言相同，请切换语言。") }
        else { step = .checking }
    }
    var preparing: Bool { step == .running(download:true) }
    var cardHeight: CGFloat {
        guard case .result(let text) = step else { return 125 }
        let lines = text.prefix(420).split(separator:"\n",omittingEmptySubsequences:false)
            .reduce(0) { $0 + max(1,($1.count+27)/28) }
        return min(210, 88 + CGFloat(lines)*24)
    }
}

extension SelectionBar {
    func translateLocally(from: GlideLanguage? = nil, to: GlideLanguage? = nil) {
        guard let snapshot else { return }
        var request = LocalTranslation(snapshot.text,from:from,to:to)
        if #unavailable(macOS 15) {
            request.step = .note("内嵌翻译需要 macOS 15 或更新版本。")
        }
        showTranslation(request)
    }
    func transition(_ id:UUID, to next: LocalTranslation.Step) {
        guard var current = translation, id == current.id else { return }
        current.step = next
        showTranslation(current)
    }
    func copyTranslation() {
        guard case .result(let text) = translation?.step else { return }
        if bench.restoreClip(.init(kind:.text,plain:text,title:""),plainOnly:true) {
            dismiss()
            bench.notify("已复制译文")
        } else { bench.notify(bench.status) }
    }
}

struct TranslationCard: View {
    @ObservedObject var bar:SelectionBar
    let request:LocalTranslation


    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:5) {
                Button { bar.showTranslation(nil) } label:{Image(systemName:"chevron.left").frame(width:21,height:21)}
                    .buttonStyle(GlideRowStyle()).help("返回划词工具").accessibilityLabel("返回划词工具")
                languageMenu(true)
                Button {
                    if let from = request.from { bar.translateLocally(from:request.to,to:from) }
                } label:{Image(systemName:"arrow.left.arrow.right").frame(width:22,height:20)}
                    .buttonStyle(GlideRowStyle()).disabled(request.from == nil).help("交换语言").accessibilityLabel("交换语言")
                languageMenu(false)
                Spacer()
                Label("本机翻译",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
            }
            Group {
                switch request.step {
                case .result(let text):
                    ScrollView {
                        Text(verbatim:text).font(.system(size:15)).lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                case .choose: Text("未能判断语言，请手动选择原文语言。")
                case .checking: progress("正在检查本机语言包…")
                case .needsPack: Text("本机尚未安装这组语言。确认下载后即可离线翻译，选文留在本机。").fixedSize(horizontal:false,vertical:true)
                case .running(let downloading):
                    if #available(macOS 15, *), let from = request.from {
                        progress(downloading ? "请确认系统下载，完成后自动翻译…" : "正在本机翻译…")
                            .translationTask(source:from.locale,target:request.to.locale) { session in
                                do {
                                    if downloading { try await session.prepareTranslation() }
                                    try Task.checkCancellation()
                                    let response = try await session.translate(request.text)
                                    try Task.checkCancellation()
                                    await MainActor.run { bar.transition(request.id,to:.result(response.targetText)) }
                                } catch {
                                    if !Task.isCancelled {
                                        await MainActor.run { bar.transition(request.id,to:.note("翻译未完成。请检查语言包，或缩短选文后重试。")) }
                                    }
                                }
                            }
                    }
                case .note(let note): Text(verbatim:note)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            HStack(spacing:12) {
                Button("AI 写作…") { bar.previewTranslationInAI() }.buttonStyle(.plain)
                    .help("将原文带到 AI 写作，确认后才发送")
                Spacer()
                if #available(macOS 15, *) {
                    switch request.step {
                    case .needsPack:
                        Button("下载并翻译") { bar.transition(request.id,to:.running(download:true)) }
                            .buttonStyle(GlidePrimaryStyle())
                    case .note:
                        Button("重新检查") { bar.translateLocally(from:request.from,to:request.to) }
                    case .result:
                        Button("复制译文") { bar.copyTranslation() }.buttonStyle(GlidePrimaryStyle())
                            .keyboardShortcut("c",modifiers:[.command])
                    case .checking,.running: Button("取消") { bar.dismiss() }
                    case .choose: EmptyView()
                    }
                } else if #available(macOS 14.4, *) {
                    Button("打开系统翻译") { bar.showSystemTranslation = true }
                        .translationPresentation(isPresented:$bar.showSystemTranslation,text:request.text)
                }
            }.font(.callout)
        }
        .frame(height:request.cardHeight)
        .task(id:request.id) {
            guard #available(macOS 15,*), request.step == .checking, let from=request.from else { return }
            let status = await LanguageAvailability().status(from:from.locale,to:request.to.locale)
            guard !Task.isCancelled else { return }
            switch status {
            case .installed: bar.transition(request.id,to:.running(download:false))
            case .supported: bar.transition(request.id,to:.needsPack)
            default: bar.transition(request.id,to:.note("系统不支持这组语言。请选择其他语言。"))
            }
        }
    }
    private func progress(_ label:String) -> some View {
        HStack { ProgressView().controlSize(.small);Text(verbatim:label).foregroundStyle(.secondary) }
    }
    private func languageMenu(_ source:Bool) -> some View {
        let current = source ? request.from : request.to
        return Menu {
            ForEach(GlideLanguage.allCases) { language in
                Button {
                    bar.translateLocally(from:source ? language : request.from,to:source ? request.to : language)
                } label: {
                    if current == language { Label(language.name,systemImage:"checkmark") }
                    else { Text(verbatim:language.name) }
                }
            }
        } label:{ Text(verbatim:current?.name ?? "原文语言") }
        .frame(width:110).accessibilityLabel(source ? "原文语言" : "译文语言")
    }
}

struct TranslationSettings: View {
    @ObservedObject var model:Workbench
    @ObservedObject var shortcuts:ShortcutSettings
    private final class Export: ObservableObject { @Published var notice = "" }
    @StateObject private var export = Export()
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("本机翻译").font(.headline)
            Toggle("打开划词工具时直接翻译",isOn:$model.directTranslation)
            Text((shortcuts.hint(.selectionBar).map { "选中文字按 \($0)。" } ?? "可在「更多快捷键」启用划词，或从右键「服务」打开。") + (model.directTranslation ? "点左箭头返回其他操作。" : "在工具栏按 1 翻译。") + "首次按需下载语言包。")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("导出 Chrome 扩展…") { exportExtension() }
                Text("整页双语对照、仅译文与按站点自动翻译").font(.callout).foregroundStyle(.secondary)
            }
            Text("在 Chrome 打开 chrome://extensions，开启开发者模式，点「加载已解压的扩展程序」，选择导出的文件夹。")
                .font(.callout).textSelection(.enabled).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !export.notice.isEmpty { Text(verbatim:export.notice).font(.callout) }
        }
    }
    func exportExtension() {
        guard let source = Bundle.main.url(forResource:"GlideTranslate",withExtension:nil) else {
            export.notice = "当前构建未包含扩展，请从项目中选择 Browser/GlideTranslate。"
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导出到这里"
        panel.message = "请选一个长期保留的位置，Chrome 需要这个文件夹运行扩展。"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let target = folder.appendingPathComponent("GlideTranslate",isDirectory:true)
        do {
            try FileManager.default.copyItem(at:source,to:target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
            export.notice = "已导出 GlideTranslate。请在 Chrome 中选中这个文件夹。"
        } catch { export.notice = "导出失败。请选择可写且没有同名文件夹的位置。" }
    }
}
