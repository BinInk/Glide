import SwiftUI

struct ClipboardRetentionControls: View {
    @ObservedObject var model: Workbench

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("同时记录图片、文件和富文本", isOn: $model.richHistory).toggleStyle(.switch)
            Toggle("退出后在本机保留历史", isOn: Binding(get: { model.persistentHistory }, set: {
                if $0 { model.setPersistence(true) } else { model.confirmDisablePersistence = true }
            })).toggleStyle(.switch)
            Text("启用后保存当前及后续记录。星标文本独立保留。达到任一上限时，从最早的记录开始移除。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                limitMenu("天", values: [1, 7, 30, 90], key: \.days)
                limitMenu("条", values: [100, 500, 1000, 10000], key: \.count)
                limitMenu("MB 内容", values: [16, 32, 64, 128], key: \.megabytes)
            }
            HStack {
                Button(model.skipNextCopy ? "取消忽略下一次复制" : "忽略下一次复制") { model.ignoreNextCopy() }.disabled(!model.recording)
                Button("排除应用…") { model.excludeApp() }
            }
            ForEach(model.excludedSources, id: \.self) { id in
                HStack {
                    Image(systemName: "eye.slash")
                    Text(id).font(.callout).textSelection(.enabled)
                    Button("移除") { model.setExcluded(id, excluded: false) }.controlSize(.small)
                }
            }
            Text("跳过带保密标记的内容。来源优先采用应用声明，其余参考复制时的前台应用。复制未标记的秘密前，可暂停记录或忽略下一次复制。")
                .font(.caption).foregroundStyle(.secondary)
        }.alert("删除已保存在磁盘上的历史？", isPresented: $model.confirmDisablePersistence) {
            Button("取消", role: .cancel) {}
            Button("删除并关闭保留", role: .destructive) { model.setPersistence(false) }
        } message: { Text("本次运行仍可取回列表中的内容。下次启动仅保留星标文本。") }
    }
    private func limitMenu(_ unit: String, values: [Int], key: WritableKeyPath<ClipLimits, Int>) -> some View {
        Menu("\(model.clipLimits[keyPath: key]) \(unit)") {
            ForEach(values, id: \.self) { value in
                Button("\(value) \(unit)") {
                    var limits = model.clipLimits
                    limits[keyPath: key] = value
                    model.setClipLimits(limits)
                }
            }
        }.fixedSize()
    }
}
