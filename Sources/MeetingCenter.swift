import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

final class MeetingCenter: NSObject, ObservableObject, AVAudioRecorderDelegate {
    enum Display: String, CaseIterable { case transcript = "逐字稿", highlights = "重点与待办" }
    enum Permission: String { case microphone = "Microphone", speech = "SpeechRecognition" }

    @Published var text = "" {
        didSet {
            guard text != oldValue else { return }
            if text.isEmpty { completed.removeAll() }
            edited = !text.isEmpty
            if !transcribing { checkpoint = nil }
        }
    }
    @Published private(set) var completed: Set<String> = []
    func toggleTask(_ task:String) {
        if !completed.insert(task).inserted { completed.remove(task) }
        edited = true
    }
    @Published var display = Display.transcript
    @Published var locale = "zh-CN" { didSet { if locale != oldValue { checkpoint = nil } } }
    @Published private(set) var source: MeetingSource?
    @Published private(set) var permission: Permission?
    @Published private(set) var status = ""
    @Published private(set) var recording = false
    @Published private(set) var preparing = false
    @Published private(set) var paused = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var level = 0.0
    @Published private(set) var transcribing = false
    @Published private(set) var progress = 0.0
    @Published private(set) var checkpoint: Int?
    private(set) var edited = false
    let folder: URL
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var job: Task<Void,Never>?
    private var generation = UUID()
    var busy: Bool { recording || preparing || transcribing }
    var hasText: Bool { !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("MacKit/会议录音",isDirectory:true)
        super.init()
    }
    deinit { timer?.invalidate(); recorder?.stop(); job?.cancel() }

    func requestRecording() {
        guard !busy, confirmReplace() else { return }
        permission = nil
        preparing = true
        status = "等待麦克风授权…"
        let token = UUID()
        generation = token
        Task { @MainActor [weak self] in
            let allowed = await CaptureAccess.microphone()
            guard let self, generation == token, preparing else { return }
            preparing = false
            guard allowed else {
                permission = .microphone
                status = "录音需要麦克风权限。允许后可重新开始。"
                return
            }
            do { try beginRecording() }
            catch { status = "录音未启动。" + error.localizedDescription }
        }
    }

    private func ensureFolder() throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let values = try folder.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
        guard values.isDirectory == true,values.isSymbolicLink != true else { throw MeetingFailure("录音目录已变化，请检查。") }
    }

    private func checkSpace() throws {
        let available = try folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let available, available < 64 * 1024 * 1024 { throw MeetingFailure("磁盘剩余空间不足。") }
    }

    private func beginRecording() throws {
        try ensureFolder()
        try checkSpace()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier:"en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "会议 " + stamp.string(from:Date()) + " " + UUID().uuidString.prefix(6) + ".m4a"
        let output = folder.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath:output.path) else { throw MeetingFailure("文件重名，请再试一次。") }
        let mic = try AVAudioRecorder(url:output,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC, AVSampleRateKey:44_100,
                                                          AVNumberOfChannelsKey:1,AVEncoderBitRateKey:96_000])
        mic.delegate = self
        mic.isMeteringEnabled = true
        guard mic.prepareToRecord(), mic.record() else { throw MeetingFailure("无法启动麦克风，请检查输入设备。") }
        recorder = mic
        source = nil
        text = ""
        edited = false
        display = .transcript
        checkpoint = nil
        seconds = 0
        recording = true
        paused = false
        status = "仅录制麦克风，停止后保存在本机。"
        var ticks = 0
        let monitor = Timer(timeInterval:0.2,repeats:true) { [weak self] _ in
            guard let self, let mic = self.recorder, !self.paused else { return }
            self.seconds = mic.currentTime
            mic.updateMeters()
            self.level = min(1,max(0,Double(mic.averagePower(forChannel:0) + 50) / 50))
            ticks += 1
            if ticks % 50 == 0 {
                do { try self.checkSpace() }
                catch { self.stopRecording(); self.status += " " + error.localizedDescription }
            }
        }
        timer = monitor
        RunLoop.main.add(monitor,forMode:.common)
    }

    func togglePause() {
        guard let recorder else { return }
        if paused {
            guard recorder.record() else { status = "麦克风无法继续录制，请先停止保存。"; return }
        } else { recorder.pause(); level = 0 }
        paused.toggle()
        status = paused ? "已暂停录音。" : "正在录制麦克风。"
    }

    func stopRecording() { finishRecording(interrupted:false) }

    private func finishRecording(interrupted:Bool) {
        guard let recorder else { return }
        self.recorder = nil
        timer?.invalidate(); timer = nil
        recorder.delegate = nil
        recorder.stop()
        recording = false
        paused = false
        level = 0
        let file = recorder.url
        source = try? MeetingSource(file)
        if source != nil {
            status = interrupted ? "录音意外中断。文件已保留，请先检查。" : "已保存录音，可试听或在本机转录。"
        } else { status = "未找到完整的录音，请检查录音文件夹。" }
    }
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            if self?.recorder === recorder { self?.finishRecording(interrupted:!flag) }
        }
    }
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder,error:Error?) {
        DispatchQueue.main.async { [weak self] in
            if self?.recorder === recorder { self?.finishRecording(interrupted:true) }
        }
    }

    func openFolder() {
        do { try ensureFolder(); NSWorkspace.shared.open(folder) }
        catch { status = error.localizedDescription }
    }
    func chooseMedia() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio,.movie]
        panel.prompt = "导入"
        panel.message = "选择本机的音频或视频。仅在点击转录后才读取音轨。"
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }
    func load(_ url:URL) {
        guard !busy else { return }
        do {
            let file = try MeetingSource(url)
            guard file != source,confirmReplace() else { return }
            source = file
            text = ""
            edited = false
            checkpoint = nil
            display = .transcript
            status = "已选取文件。请选择录音中的主要语言。"
            permission = nil
        } catch { status = error.localizedDescription }
    }
    func reveal(_ play:Bool) {
        guard let source else { return }
        do {
            try source.validate()
            if play { NSWorkspace.shared.open(source.url) }
            else { NSWorkspace.shared.activateFileViewerSelecting([source.url]) }
        } catch { status = error.localizedDescription }
    }
    func openPermission() {
        guard let permission,let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_" + permission.rawValue) else { return }
        NSWorkspace.shared.open(url)
    }

    func transcribe() {
        guard let source,!busy,checkpoint != nil || confirmReplace() else { return }
        let token = UUID()
        let initial = checkpoint ?? 0
        generation = token
        permission = nil
        display = .transcript
        transcribing = true
        status = "正在检查本机音轨…"
        progress = 0
        let language = locale
        job = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if token == generation { transcribing = false; job = nil } }
            do {
                let audio = try await MeetingAudio.load(source)
                try Task.checkCancellation()
                status = "等待系统语音识别权限…"
                let allowed = await MeetingSpeech.authorized()
                try Task.checkCancellation()
                guard allowed else {
                    permission = .speech
                    throw MeetingFailure("转录需要系统语音识别权限。允许后再试。")
                }
                let recognizer = try MeetingSpeech(language:language)
                let total = audio.intervals.count
                var accepted = initial > 0
                for (index,slice) in audio.intervals.enumerated() where index >= initial {
                    try Task.checkCancellation()
                    progress = Double(index)/Double(total)
                    status = "本机转录 · 第 \(index+1) / \(total) 段 · " + MeetingNotes.clock(slice.from)
                    if let buffer = try await audio.decode(slice) {
                        let line = try await recognizer.recognize(buffer,slice:slice)
                        try Task.checkCancellation()
                        try source.validate()
                        if !line.isEmpty {
                            if !accepted { text = ""; accepted = true }
                            text += (text.isEmpty ? "" : "\n") + line
                        }
                    }
                    try Task.checkCancellation()
                    if accepted { checkpoint = index+1 }
                }
                checkpoint = nil
                progress = 1
                status = accepted ? "已完成本机转录，可校对文字或整理待办。" : "未识别到语音，请核对音轨与语言。"
            } catch {
                guard token == generation else { return }
                status = error.localizedDescription + (checkpoint == nil ? "" : " 前面各段已保留，可继续。")
            }
        }
    }

    func cancel() {
        generation = UUID()
        job?.cancel(); job = nil
        preparing = false
        transcribing = false
        status = checkpoint == nil ? "已取消。" : "已取消，已完成的段落可继续转录。"
    }

    @discardableResult
    func save(markdown:Bool) -> Bool {
        guard hasText,!busy else { return false }
        let panel = NSSavePanel()
        panel.title = "导出会议记录"
        panel.nameFieldStringValue = (source?.url.deletingPathExtension().lastPathComponent ?? "会议记录") + (markdown ? ".md" : ".txt")
        panel.allowedContentTypes = [markdown ? (UTType(filenameExtension:"md") ?? .plainText) : .plainText]
        guard panel.runModal() == .OK,let file = panel.url else { return false }
        do {
            try MeetingNotes.save(markdown ? MeetingNotes(text).document(transcript:text,completed:completed) : text,at:file)
            edited = !markdown && !completed.isEmpty
            status = "已导出到 " + file.path + (edited ? " · 如需保留勾选状态，请导出 Markdown。" : "")
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return true
        } catch {
            status = "导出失败。请选用新的文件名。"
            return false
        }
    }

    private func confirmReplace() -> Bool {
        guard edited && hasText else { return true }
        let alert = NSAlert()
        alert.messageText = "要保存这份会议记录吗？"
        alert.informativeText = "逐字稿和修改还未导出。录音文件会保留在本机。"
        alert.addButton(withTitle:completed.isEmpty ? "导出逐字稿…" : "导出含待办的 Markdown…")
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"不保存文字")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(markdown:!completed.isEmpty)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func prepareToTerminate() -> Bool {
        if recording { stopRecording(); return false }
        if preparing || transcribing { cancel(); return false }
        return confirmReplace()
    }
}
