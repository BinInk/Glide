import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers
import Vision

final class DeskUtilities: ObservableObject {
    let layout = WindowLayoutModel()
    @Published var payload = "" { didSet { qr = nil } }
    @Published var qr: Data?
    @Published var colorValue = ""
    @Published var rgbValue = ""
    @Published var scanned = ""
    @Published var minutes = 25
    @Published var until: Date?
    @Published var status = ""
    private var awake: Process?
    private var timer: Timer?
    private var sampler: NSColorSampler?
    static func png(for text: String) throws -> Data {
        guard !text.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { throw DocumentToolError.message("请输入二维码内容。") }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let modules = filter.outputImage else { throw DocumentToolError.message("内容超出二维码容量，请缩短文字。") }
        let canvas = modules.composited(over: CIImage(color: .white).cropped(to: modules.extent.insetBy(dx: -4, dy: -4)))
        let scaled = canvas.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let data = CIContext().pngRepresentation(of: scaled, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw DocumentToolError.message("二维码生成失败。")
        }
        return data
    }
    static func decode(_ data: Data) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(data: data).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }
    func generate() {
        do { qr = try Self.png(for: payload); status = "" }
        catch { qr = nil; status = error.localizedDescription }
    }
    func scan() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanned = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Self.decode(Data(contentsOf: url)).joined(separator: "\n") }
            DispatchQueue.main.async {
                switch result {
                case .success(let value): self.scanned = value; self.status = value.isEmpty ? "图片中没有识别到二维码。" : ""
                case .failure(let error): self.status = error.localizedDescription
                }
            }
        }
    }
    func sample() {
        guard sampler == nil else { return }
        sampler = NSColorSampler()
        sampler?.show { [weak self] sampled in
            self?.sampler = nil
            guard let color = sampled?.usingColorSpace(.sRGB) else { return }
            let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map { Int((min(1, max(0, $0)) * 255).rounded()) }
            self?.colorValue = String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])
            self?.rgbValue = "rgb(\(rgb[0]), \(rgb[1]), \(rgb[2]))"
            self?.status = "sRGB · " + (self?.rgbValue ?? "")
        }
    }
    func startTimer(keepAwake: Bool) {
        stopTimer()
        if keepAwake {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            process.arguments = ["-i", "-t", String(minutes * 60), "-w", String(ProcessInfo.processInfo.processIdentifier)]
            do { try process.run(); awake = process }
            catch { status = error.localizedDescription; return }
        }
        until = Date().addingTimeInterval(Double(minutes) * 60)
        status = keepAwake ? "Glide 正在阻止空闲休眠。" : "专注计时中。"
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let until else { return }
            if Date() >= until { stopTimer(); status = "本次计时已结束。" } else { objectWillChange.send() }
        }
    }
    func stopTimer() {
        timer?.invalidate(); timer = nil
        if awake?.isRunning == true { awake?.terminate() }
        awake = nil; until = nil; status = ""
    }
    deinit { stopTimer() }
}
struct DeskPanel: View {
    @ObservedObject var model: DeskUtilities
    let board: NSPasteboard
    let copy: (String) -> Void
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 13) {
            WindowLayoutControls(model:model.layout)
            Divider()
            Text("屏幕取色").font(.headline)
            HStack { Button("选择屏幕上的颜色…") { model.sample() }
                if !model.colorValue.isEmpty { Text(model.colorValue).monospaced(); Button("复制 HEX") { copy(model.colorValue) }; Button("复制 RGB") { copy(model.rgbValue) } }
            }
            Divider()
            Text("二维码").font(.headline)
            TextField("文字或链接", text: $model.payload).textFieldStyle(.roundedBorder)
            HStack {
                Button("生成二维码") { model.generate() }.disabled(model.payload.isEmpty)
                Button("从图片扫码…") { model.scan() }
                if let qr = model.qr {
                    Button("复制二维码") { board.clearContents(); model.status = board.setData(qr, forType: .png) ? "已复制二维码图片。" : "复制失败。" }
                }
            }
            if let qr = model.qr, let image = NSImage(data: qr) { Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(height: 150) }
            if !model.scanned.isEmpty { Text(model.scanned).textSelection(.enabled); Button("复制扫码结果") { copy(model.scanned) } }
            Divider()
            Text("计时").font(.headline)
            if let end = model.until {
                let seconds = max(0, Int(ceil(end.timeIntervalSinceNow)))
                HStack { Text(String(format: "剩余 %02d:%02d", seconds / 60, seconds % 60)).monospacedDigit(); Button("结束") { model.stopTimer() } }
            } else {
                HStack { Stepper("\(model.minutes) 分钟", value: $model.minutes, in: 1...360).fixedSize()
                    Button("开始专注") { model.startTimer(keepAwake: false) }
                    Button("限时防休眠") { model.startTimer(keepAwake: true) }
                }
            }
            if !model.status.isEmpty { Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(2) }
    }
}
