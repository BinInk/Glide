import SwiftUI

struct BatchActivity: View {
    @ObservedObject var images: ImageToolsModel
    @ObservedObject var pdf: PDFToolsModel
    @ObservedObject var shelf: FileShelfModel
    @ObservedObject var scheduler = BatchScheduler.shared
    let show: (Page) -> Void
    var body: some View {
        if !scheduler.jobs.isEmpty || images.working || pdf.working || shelf.working || images.items.contains(where: { $0.failure != nil }) || !shelf.failedOCR.isEmpty {
            VStack(alignment:.leading,spacing:7) {
                Text("处理任务").font(.headline)
                ForEach(Array(scheduler.jobs.enumerated()),id:\.element.id) { index, job in
                    Text((index == 0 ? "正在处理 · " : "等候 · ") + job.title).font(.caption).foregroundStyle(.secondary)
                }
                if images.working || images.items.contains(where: { $0.failure != nil }) {
                    HStack { Text("图片 · \(images.completed)/\(images.items.count)")
                        Spacer(); Button("查看") { images.pdfSelected = false; show(.images) }
                        if images.working { Button("取消") { images.cancelExport() } }
                        else { Button("重试失败项") { images.retryFailures() } }
                    }
                }
                if pdf.working {
                    HStack { Text("PDF · " + pdf.mode.rawValue); Spacer()
                        Button("查看") { images.pdfSelected = true; show(.images) }
                        Button("取消") { pdf.cancel() }
                    }
                }
                if shelf.working || !shelf.failedOCR.isEmpty {
                    HStack { Text("暂存架 · " + shelf.message); Spacer(); Button("查看") { show(.shelf) }
                        if shelf.working { Button("取消") { shelf.cancel() } }
                        else { Button("重试失败项") { shelf.retryFailedOCR() } }
                    }
                }
            }.padding(10).background(.background, in:RoundedRectangle(cornerRadius:9))
        }
    }
}
