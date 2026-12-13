import SwiftUI

struct CLIProfilePanel: View {
    @ObservedObject var channels: AIChannelsModel
    @ObservedObject var editor: CLIProfileManager

    var body: some View {
        DisclosureGroup("写入 CLI 配置与恢复备份") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("选择已有配置…") { editor.choose(profile: channels.active, project: false) }
                    Button("选择项目…") { editor.choose(profile: channels.active, project: true) }
                }
                if let target = editor.selected {
                    Text(target.url.path).font(.caption).textSelection(.enabled)
                    HStack {
                        Button("预览当前渠道的改动") { editor.review(channels.active) }.disabled(channels.active?.wire.client == nil)
                        Button("从加密备份恢复…") { editor.chooseRestore() }
                    }
                }
                if let plan = editor.plan {
                    if !plan.removed.isEmpty { Text("原设置\n" + plan.removed).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                    Text("将写入\n" + plan.added).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Text(plan.permission).font(.callout)
                    Text("完整配置备份使用本机钥匙串密钥加密。写入后，新会话按客户端的设置优先级加载。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("取消") { editor.cancel() }
                        Button("备份并写入…") { editor.chooseBackup() }.buttonStyle(GlidePrimaryStyle())
                    }
                }
                if !editor.message.isEmpty { Text(editor.message).font(.caption).textSelection(.enabled) }
                if editor.restore != nil {
                    HStack { Button("取消") { editor.cancel() }; Button("确认恢复目标配置") { editor.applyRestore() } }
                }
            }.padding(.top, 7)
        }
        .onChange(of: channels.active) { _, _ in if editor.plan != nil { editor.cancel() } }
    }
}
