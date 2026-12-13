import AppKit
import AVFoundation
import Darwin
import Carbon
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

struct RecordingError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// ScreenCaptureKit delivers audio and video on this serial queue. The writer's
/// clock starts with the first complete video frame so both tracks share a timeline.
final class MovieWriter {
    let queue = DispatchQueue(label: "local.mackit.recorder.samples", qos: .userInitiated)
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let microphone: AVAssetWriterInput?
    private var sessionStart: CMTime?
    private var firstSampleUptime = 0.0
    private var lastFrame: CMSampleBuffer?
    private var rawVideo: CMSampleBuffer?
    private var receivedVideoAt = 0.0
    private var cue: String?
    private var generation = 0
    private lazy var cueRenderer = RecordingCueRenderer()
    private let secureInput: () -> Bool

    func showShortcut(_ label: String, failed: @escaping (Error) -> Void) {
        queue.async {
            guard !self.closed, self.pausedSince == nil, !self.secureInput() else { return }
            self.cue = label
            self.generation += 1
            let version = self.generation
            do { try self.redrawCue() } catch { failed(error) }
            self.queue.asyncAfter(deadline: .now() + 1.2) {
                guard self.generation == version, !self.closed else { return }
                self.cue = nil
                do { try self.redrawCue() } catch { failed(error) }
            }
        }
    }
    // A static desktop emits no new frames. Reuse its latest unmarked pixels on cue transitions.
    private func redrawCue() throws {
        guard let source = rawVideo, pausedSince == nil else { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - receivedVideoAt)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: source.presentationTimeStamp + CMTime(seconds: elapsed, preferredTimescale: 60000), decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        if CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: source, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr, let copy { try append(copy, isVideo: true, repaint: true) }
    }
    private var closed = false
    private var pausedSince: Double?
    private var pausedSeconds: Double = 0
    // Called on the same serial queue as append.
    func setPaused(_ paused: Bool, uptime: Double = ProcessInfo.processInfo.systemUptime) {
        if paused {
            if pausedSince == nil { pausedSince = uptime; cue = nil; generation += 1 }
        } else if let since = pausedSince {
            if sessionStart != nil { pausedSeconds += max(0, uptime - since) }
            pausedSince = nil
        }
    }
    private func adjusted(_ sample: CMSampleBuffer) throws -> CMSampleBuffer {
        guard pausedSeconds > 0 else { return sample }
        var count = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr, count > 0 else {
            throw RecordingError("无法读取暂停后的采样时间。")
        }
        let offset = CMTime(seconds: pausedSeconds, preferredTimescale: 1_000_000)
        var times = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &times, entriesNeededOut: nil) == noErr else {
            throw RecordingError("无法调整录制时间线。")
        }
        for i in times.indices {
            times[i].presentationTimeStamp = times[i].presentationTimeStamp - offset
            if times[i].decodeTimeStamp.isValid { times[i].decodeTimeStamp = times[i].decodeTimeStamp - offset }
        }
        var value: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample, sampleTimingEntryCount: count,
                                                     sampleTimingArray: &times, sampleBufferOut: &value) == noErr, let value else {
            throw RecordingError("无法生成继续录制的媒体采样。")
        }
        return value
    }


    init(url: URL, width: Int, height: Int, capturesAudio: Bool, capturesMicrophone: Bool = false, secureInput: @escaping () -> Bool = IsSecureEventInputEnabled) throws {
        self.secureInput = secureInput
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)
        writer.initialMovieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(900_000, width * height * 4)]
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw RecordingError("当前设备无法编码 H.264 视频。") }
        writer.add(video)
        let assetWriter = writer
        func makeAudio(_ channels: Int) throws -> AVAssetWriterInput {

            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels * 64000
            ])
            input.expectsMediaDataInRealTime = true
            guard assetWriter.canAdd(input) else { throw RecordingError("当前设备无法编码系统声音。") }
            assetWriter.add(input)
            return input
        }
        audio = capturesAudio ? try makeAudio(2) : nil
        microphone = capturesMicrophone ? try makeAudio(1) : nil
    }

    func append(_ incoming: CMSampleBuffer, isVideo: Bool, isMicrophone: Bool = false, repaint: Bool = false) throws {
        guard !closed, pausedSince == nil, incoming.isValid, incoming.dataReadiness == .ready else { return }
        var sample = try adjusted(incoming)
        if isVideo {
            if let lastFrame, sample.presentationTimeStamp <= lastFrame.presentationTimeStamp { return }
            if !repaint { rawVideo = incoming; receivedVideoAt = ProcessInfo.processInfo.systemUptime }
            if let cue {
                if secureInput() { self.cue = nil }
                else { sample = try cueRenderer.frame(sample, label: cue) }
            }
        }
        let time = sample.presentationTimeStamp
        if sessionStart == nil {
            guard isVideo else { return }
            guard writer.startWriting() else { throw writer.error ?? RecordingError("视频编码器启动失败。") }
            writer.startSession(atSourceTime: time)
            sessionStart = time
            firstSampleUptime = ProcessInfo.processInfo.systemUptime
        }
        guard writer.status != .failed else { throw writer.error ?? RecordingError("视频写入失败。") }
        guard let sessionStart, time >= sessionStart, let input = isVideo ? video : isMicrophone ? microphone : audio,
              input.isReadyForMoreMediaData else { return }
        guard input.append(sample) else { throw writer.error ?? RecordingError("写入视频数据失败。") }
        if isVideo { lastFrame = sample }
    }

    func finish(discard: Bool, completion: @escaping (Error?) -> Void) {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            guard !discard, let start = self.sessionStart, let last = self.lastFrame, self.writer.status == .writing else {
                let error = self.writer.error
                if self.writer.status == .writing { self.writer.cancelWriting() }
                completion(discard ? nil : error ?? RecordingError("没有取得可用画面。请检查屏幕录制权限并重试。"))
                return
            }
            // A static desktop may produce no new frames for several seconds.
            // Repeat its final frame near the stop time to preserve that interval.
            let elapsed = CMTime(seconds: (self.pausedSince ?? ProcessInfo.processInfo.systemUptime) - self.firstSampleUptime - self.pausedSeconds, preferredTimescale: 600)
            let end = max(start + elapsed, last.presentationTimeStamp + CMTime(value: 1, timescale: 30))
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: end, decodeTimeStamp: .invalid)
            var tail: CMSampleBuffer?
            if self.video.isReadyForMoreMediaData,
               CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: last,
                                                      sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                      sampleBufferOut: &tail) == noErr, let tail {
                _ = self.video.append(tail)
            }
            self.writer.endSession(atSourceTime: end)
            self.video.markAsFinished()
            self.audio?.markAsFinished()
            self.microphone?.markAsFinished()
            self.lastFrame = nil
            self.rawVideo = nil
            self.writer.finishWriting {
                completion(self.writer.status == .completed ? nil : self.writer.error ?? RecordingError("视频未能完成编码。"))
            }
        }
    }
}

private final class RecordingStreamHandler: NSObject, SCStreamOutput, SCStreamDelegate {
    let writer: MovieWriter
    let failed: (Error) -> Void
    private var failedToEncode = false

    init(writer: MovieWriter, failed: @escaping (Error) -> Void) { self.writer = writer; self.failed = failed }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !failedToEncode else { return }
        if type == .screen {
            guard let frame = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                                as? [[SCStreamFrameInfo: Any]])?.first,
                  let status = frame[.status] as? Int, status == SCFrameStatus.complete.rawValue,
                  sample.imageBuffer != nil else { return }
        }
        var mic = false
        if #available(macOS 15, *) { mic = type == .microphone }
        guard type == .screen || type == .audio || mic else { return }
        do { try writer.append(sample, isVideo: type == .screen, isMicrophone: mic) }
        catch { failedToEncode = true; failed(error) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { failed(error) }
}

enum RecordingPhase: Equatable {
    case idle, starting, recording, stopping, ready, saving
}

/// Stage an MP4 on its destination volume, then publish it without replacing an existing file.
enum RecordingExport {
    static func saveMP4(_ source: URL, to destination: URL, edits: RecordingEdits = RecordingEdits()) async throws {
        let fm = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".mackit-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: temporary) }
        try await encodeMP4(source, temporary: temporary, edits: edits)
        try publish(temporary, to: destination)
    }
    static func publish(_ temporary: URL, to destination: URL) throws {
        guard renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if [ENOTSUP, EOPNOTSUPP, ENOSYS, EINVAL].contains(code) {
                try copyExclusively(temporary, to: destination)
                return
            }
            throw exportError(code)
        }
    }

    private static func exportError(_ code: Int32) -> Error {
        if code == EEXIST { return RecordingError("相同名称的文件已经存在。请换一个文件名保存。") }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    // Some removable and network volumes only support exclusive creation.
    // Copy into the descriptor we own so a concurrent export cannot be replaced.
    static func copyExclusively(_ source: URL, to destination: URL) throws {
        let input = open(source.path, O_RDONLY | O_NOFOLLOW)
        guard input >= 0 else { throw exportError(errno) }
        defer { close(input) }
        let output = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard output >= 0 else { throw exportError(errno) }
        defer { close(output) }
        guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0, fsync(output) == 0 else {
            let error = exportError(errno)
            var owned = stat()
            var current = stat()
            if fstat(output, &owned) == 0, lstat(destination.path, &current) == 0,
               owned.st_dev == current.st_dev, owned.st_ino == current.st_ino {
                unlink(destination.path)
            }
            throw error
        }
    }
}

final class ScreenRecorder: ObservableObject {
    @Published private(set) var phase: RecordingPhase = .idle
    @Published private(set) var message = ""
    @Published private(set) var startedAt: Date?
    @Published private(set) var savedURL: URL?
    @Published private(set) var needsPermission = false
    @Published private(set) var restoringDraft = false
    @Published private(set) var hasUnplayableDrafts = false
    @Published var scope = RecordingScope.display
    @Published var windowID: CGWindowID?
    @Published private(set) var windows: [(id: CGWindowID, label: String)] = []
    @Published private(set) var region: CGRect?
    private var regionDisplayID: CGDirectDisplayID?
    @Published var trimStart = ""
    @Published var trimEnd = ""
    @Published var muteExport = false
    @Published var resolution = RecordingResolution.original
    @Published var maxExportKB = ""
    @Published var exportGIF = false
    @Published var draftDuration: Double?
    private func resetEdits() {
        trimStart = ""; trimEnd = ""; muteExport = false; maxExportKB = ""; exportGIF = false
        resolution = .original; draftDuration = nil
    }
    private func loadDuration(_ movie: URL) {
        Task { @MainActor in
            let length = try? await AVURLAsset(url: movie).load(.duration)
            if draft == movie, phase == .ready { draftDuration = length?.seconds }
        }
    }
    @Published var previewImage: NSImage?
    @Published var showKeys = false
    @Published private(set) var needsKeyPermission = false
    private let keyMonitor = RecordingKeyMonitor()
    @Published var showClicks = false
    @Published var hideDesktop = false
    @Published var countdown = 0
    @Published var remaining = 0
    @Published private(set) var pausedAt: Date?
    func togglePause() {
        guard phase == .recording, let writer = handler?.writer else { return }
        let pause = pausedAt == nil
        if pause { pausedAt = Date() }
        else if let pausedAt, let startedAt { self.startedAt = startedAt.addingTimeInterval(-pausedAt.timeIntervalSinceNow); self.pausedAt = nil }
        writer.queue.async { writer.setPaused(pause) }
    }
    @Published var meterActive = false
    @Published var micLevel: Float = 0
    private var meter: MicrophoneMeter?
    private var meterID = UUID()
    func stopMeter() {
        meterID = UUID()
        meter?.stop()
        meter = nil
        micLevel = 0
        meterActive = false
    }
    func testMicrophone() {
        guard phase == .idle, captureMicrophone else { return }
        if meterActive { stopMeter(); return }
        let id = UUID()
        meterID = id
        meterActive = true
        Task { @MainActor [self] in
            do {
                let allowed = await CaptureAccess.microphone()
                guard meterID == id else { return }
                guard allowed else { needsMicrophonePermission = true; throw RecordingError("请先允许麦克风访问。") }
                let device = microphoneID.isEmpty ? AVCaptureDevice.default(for: .audio) : microphones.first { $0.uniqueID == microphoneID }
                guard let device else { throw RecordingError("没有可用的麦克风。") }
                let test = try MicrophoneMeter(device: device) { [weak self] level in
                    if self?.meterID == id { self?.micLevel = level }
                }
                meter = test
                test.start()
                try await Task.sleep(for: .seconds(10))
                if meterID == id { stopMeter() }
            } catch { if meterID == id { stopMeter(); message = error.localizedDescription } }
        }
    }
    @Published var captureMicrophone = false
    @Published var microphoneID = ""
    @Published var needsMicrophonePermission = false
    @Published var captureAudio = false
    var supportsMicrophone: Bool { if #available(macOS 15, *) { return true }; return false }
    var microphones: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }
    private var guardTimer: Timer?
    private var micObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    var selection: RecordingSelection {
        RecordingSelection(scope: scope, displayID: displayID, windowID: windowID, region: region, regionDisplayID: regionDisplayID, hideDesktop: hideDesktop)
    }

    func refreshWindows() {
        guard phase == .idle && permitScreen() else { return }
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard phase == .idle else { return }
                windows = content.windows.compactMap { window in
                    guard window.windowLayer == 0, let app = window.owningApplication,
                          app.processID != ProcessInfo.processInfo.processIdentifier, !app.applicationName.isEmpty else { return nil }
                    let name = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return (window.windowID, app.applicationName + (name.isEmpty ? " · 窗口 " + String(window.windowID) : " · " + name))
                }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
                if !windows.contains(where: { $0.id == windowID }) { windowID = windows.first?.id }
                message = windows.isEmpty ? "未找到可录制的窗口。" : ""
            } catch { message = error.localizedDescription }
        }
    }
    @discardableResult func useRegion(_ selected: ScreenRegion) -> Bool {
        guard phase == .idle, selected.captureRect() != nil,
              let screen = NSScreen.screens.first(where:{ ScreenRegion.displayID($0) == selected.displayID }),
              selected.localRect.width >= 2, selected.localRect.height >= 2 else { return false }
        scope = .region
        displayID = selected.displayID
        regionDisplayID = selected.displayID
        region = CGRect(x:selected.localRect.minX,y:screen.frame.height-selected.localRect.maxY,
                        width:selected.localRect.width,height:selected.localRect.height)
        return true
    }
    func chooseRegion() {
        guard phase == .idle,
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID }) else { return }
        if let selected = chooseRecordingRegion(on: screen) {
            region = selected
            regionDisplayID = displayID
        }
    }
    func previewSelection() {
        guard phase == .idle && permitScreen() else { return }
        let target = selection
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let (filter, config) = try target.resolve(in: content)
                let scale = min(1, 720.0 / Double(max(config.width, config.height)))
                config.width = max(2, Int(Double(config.width) * scale))
                config.height = max(2, Int(Double(config.height) * scale))
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard target == selection, phase == .idle else { return }
                previewImage = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            } catch { if target == selection { message = error.localizedDescription } }
        }
    }
    var screenAccessCheck: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var configureScreenAccess: () -> Void = { CaptureAccess.openPane("ScreenCapture") }
    private func permitScreen() -> Bool {
        guard screenAccessCheck() else {
            needsPermission = true
            message = "请在系统设置允许屏幕录制，然后返回重试。"
            return false
        }
        needsPermission = false
        return true
    }
    static func diskIsLow(_ bytes: Int64?) -> Bool { bytes.map { $0 < 64 * 1024 * 1024 } ?? false }
    private func checkDisk() throws {
        let free = try draftFolder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if Self.diskIsLow(free) { throw RecordingError("草稿磁盘剩余不足 64 MiB，已停止录制以封存画面。") }
    }
    private func stopGuarding() {
        keyMonitor.stop()
        guardTimer?.invalidate()
        guardTimer = nil
        if let micObserver { NotificationCenter.default.removeObserver(micObserver); self.micObserver = nil }
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver); self.sleepObserver = nil }
    }
    private func guardRecording(id: UUID, microphoneID: String?) {
        let timer = Timer(timeInterval: 8, repeats: true) { [weak self] _ in
            do { try self?.checkDisk() } catch { self?.streamFailed(id: id, error: error) }
        }
        RunLoop.main.add(timer, forMode: .common)
        guardTimer = timer
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.streamFailed(id: id, error: RecordingError("系统即将睡眠。"))
        }
        if let microphoneID {
            micObserver = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
                if (note.object as? AVCaptureDevice)?.uniqueID == microphoneID {
                    self?.streamFailed(id: id, error: RecordingError("麦克风已断开。"))
                }
            }
        }
    }

    @Published var showCursor = true
    @Published var displayID = CGMainDisplayID()
    var isRecording: Bool { phase == .recording }
    private var stream: SCStream?
    private var handler: RecordingStreamHandler?
    var meetingDraft: URL? { phase == .ready ? draft : nil }
    private var draft: URL?
    private var sessionID = UUID()
    private var discardRequested = false
    private var interrupted: String?
    private let draftFolder: URL
    private var recoverableFiles: [URL] = []
    private var recoveryTask: Task<Void, Never>?
    var hasPendingRecovery: Bool { !recoverableFiles.isEmpty }
    private var reviewFolder: URL { draftFolder.appendingPathComponent("待检查", isDirectory: true) }

    init(draftFolder: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.draftFolder = draftFolder ?? support.appendingPathComponent("顺手工具箱/录制草稿", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: self.draftFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        recoverableFiles = entries.filter { url in
            guard url.pathExtension == "mov" else { return false }
            if url.lastPathComponent.hasPrefix("ready-") { return true }
            let parts = url.lastPathComponent.split(separator: "-", maxSplits: 2)
            guard parts.count == 3, parts[0] == "active", let owner = pid_t(parts[1]), owner > 0 else { return false }
            return kill(owner, 0) == -1 && errno == ESRCH
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        hasUnplayableDrafts = (try? FileManager.default.contentsOfDirectory(atPath: reviewFolder.path).isEmpty) == false
        recoverNextDraft()
    }

    func recoverNextDraft() {
        guard phase == .idle, !recoverableFiles.isEmpty else { return }
        phase = .starting
        restoringDraft = true
        message = "正在检查上次留下的视频…"
        discardRequested = false
        recoveryTask = Task { @MainActor in
            var reviewError: String?
            while let candidate = recoverableFiles.first {
                guard !Task.isCancelled else { return }
                let asset = AVURLAsset(url: candidate)
                let duration = try? await asset.load(.duration)
                guard !Task.isCancelled else { return }
                let tracks = try? await asset.loadTracks(withMediaType: .video)
                guard !Task.isCancelled else { return }
                recoverableFiles.removeFirst()
                if let duration, duration.seconds > 0, let tracks, !tracks.isEmpty {
                    restoringDraft = false
                    draft = candidate
                    phase = .ready
                    resetEdits()
                    draftDuration = duration.seconds
                    message = "已找回上次尚未导出的视频，可以预览或保存。"
                    return
                }
                do {
                    let fm = FileManager.default
                    try fm.createDirectory(at: reviewFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let archived = reviewFolder.appendingPathComponent("\(UUID().uuidString)-\(candidate.lastPathComponent)")
                    try fm.moveItem(at: candidate, to: archived)
                    hasUnplayableDrafts = true
                } catch {
                    reviewError = "无法移动待检查的草稿，原文件保留在录制草稿目录。\(error.localizedDescription)"
                }
            }
            restoringDraft = false
            phase = .idle
            message = reviewError ?? "无法播放的草稿已保留在「待检查」文件夹。"
        }
    }

    func revealUnplayableDrafts() { NSWorkspace.shared.open(reviewFolder) }

    func start() {
        guard phase == .idle else { return }
        stopMeter()
        message = ""
        needsPermission = false
        needsMicrophonePermission = false
        guard permitScreen() else { return }
        phase = .starting
        savedURL = nil
        discardRequested = false
        interrupted = nil
        let id = UUID()
        sessionID = id
        let audio = captureAudio
        let cursor = showCursor
        let clicks = showClicks
        let keys = showKeys
        needsKeyPermission = false
        let target = selection
        let wantsMic = captureMicrophone
        let micID = microphoneID
        let delay = countdown
        Task { @MainActor [self] in
            do {
                if delay > 0 {
                    for second in (1...delay).reversed() {
                        remaining = second
                        try await Task.sleep(for: .seconds(1))
                        guard !discardRequested else { reset(); return }
                    }
                }
                remaining = 0
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard !discardRequested else { reset(); return }
                let (filter, config) = try target.resolve(in: content)
                var deviceID: String?
                if wantsMic {
                    guard #available(macOS 15, *) else { throw RecordingError("麦克风录制需要 macOS 15 或更高版本。") }
                    guard await CaptureAccess.microphone() else {
                        needsMicrophonePermission = true
                        throw RecordingError("请允许麦克风权限，或关闭麦克风录制。")
                    }
                    guard !discardRequested else { reset(); return }
                    let device = micID.isEmpty ? AVCaptureDevice.default(for: .audio) : microphones.first { $0.uniqueID == micID }
                    guard let device, device.isConnected else { throw RecordingError("麦克风不可用，请重新选择。") }
                    deviceID = device.uniqueID
                    config.captureMicrophone = true
                    config.microphoneCaptureDeviceID = device.uniqueID
                }
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.queueDepth = 4
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.showsCursor = cursor
                if #available(macOS 15, *) { config.showMouseClicks = clicks }
                config.capturesAudio = audio
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48000
                config.channelCount = 2

                try FileManager.default.createDirectory(at: draftFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try checkDisk()
                let url = draftFolder.appendingPathComponent("active-\(ProcessInfo.processInfo.processIdentifier)-\(id.uuidString).mov")
                draft = url
                if keys && !CGPreflightListenEventAccess() {
                    needsKeyPermission = true
                    throw RecordingError("请在输入监控中允许快捷键提示，或关闭此选项后继续录制。")
                }
                let writer = try MovieWriter(url: url, width: config.width, height: config.height, capturesAudio: audio, capturesMicrophone: wantsMic)
                let output = RecordingStreamHandler(writer: writer) { [weak self] error in
                    DispatchQueue.main.async { self?.streamFailed(id: id, error: error) }
                }
                handler = output
                let source = SCStream(filter: filter, configuration: config, delegate: output)
                stream = source
                try source.addStreamOutput(output, type: .screen, sampleHandlerQueue: writer.queue)
                if audio { try source.addStreamOutput(output, type: .audio, sampleHandlerQueue: writer.queue) }
                if #available(macOS 15, *), wantsMic { try source.addStreamOutput(output, type: .microphone, sampleHandlerQueue: writer.queue) }
                try await source.startCapture()
                guardRecording(id: id, microphoneID: deviceID)
                if keys {
                    let monitoring = keyMonitor.start { [weak self, weak writer] label in
                        writer?.showShortcut(label) { error in DispatchQueue.main.async { self?.streamFailed(id: id, error: error) } }
                    }
                    if !monitoring { interrupted = "无法启动快捷键提示，请检查输入监控权限。" }
                }
                startedAt = Date()
                phase = .recording
                if discardRequested || interrupted != nil { stop() }
            } catch {
                if let handler { handler.writer.finish(discard: true) { _ in } }
                reset()
                message = "无法开始录制。\(error.localizedDescription)"
            }
        }
    }

    private func streamFailed(id: UUID, error: Error) {
        guard id == sessionID, phase == .starting || phase == .recording else { return }
        interrupted = error.localizedDescription
        if phase == .recording { stop() }
    }

    func stop() {
        guard phase == .recording, let source = stream, let output = handler else { return }
        stopGuarding()
        phase = .stopping
        Task { @MainActor in
            do { try await source.stopCapture() }
            catch { if interrupted == nil { interrupted = error.localizedDescription } }
            let error: Error? = await withCheckedContinuation { result in
                output.writer.finish(discard: discardRequested) { result.resume(returning: $0) }
            }
            stream = nil
            handler = nil
            if discardRequested {
                reset()
                message = "录制已取消。"
            } else if let movie = draft {
                if let error {
                    let asset = AVURLAsset(url: movie)
                    let duration = try? await asset.load(.duration)
                    let tracks = try? await asset.loadTracks(withMediaType: .video)
                    guard let duration, duration.seconds.isFinite, duration.seconds > 0, tracks?.isEmpty == false else {
                        keepFailedRecording(error)
                        return
                    }
                    interrupted = "编码中断，已封存可播放的片段（约 " + String(format: "%.1f", duration.seconds) + " 秒）。"
                }
                let finished = draftFolder.appendingPathComponent("ready-\(sessionID.uuidString).mov")
                do { try FileManager.default.moveItem(at: movie, to: finished); draft = finished }
                catch { /* The active file remains available for export and recovery. */ }
                phase = .ready
                pausedAt = nil
                resetEdits()
                loadDuration(draft ?? movie)
                message = interrupted.map { "录制中断，已保留可保存的画面。\($0)" } ?? "录制完成，可以预览或导出视频。"
            }
        }
    }

    /// A writer can fail after already flushing several movie fragments.
    /// Leave those bytes available for inspection instead of treating failure as discard.
    private func keepFailedRecording(_ error: Error) {
        var location: String?
        if let file = draft, FileManager.default.fileExists(atPath: file.path) {
            draft = nil // reset() only removes drafts that are meant to be discarded.
            do {
                try FileManager.default.createDirectory(at: reviewFolder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let archived = reviewFolder.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: archived)
                hasUnplayableDrafts = true
                location = "录制草稿已保留在「待检查」文件夹。"
            } catch {
                location = "草稿保留在 " + file.path
            }
        }
        reset()
        message = [error.localizedDescription, location].compactMap { $0 }.joined(separator: " ")
    }

    func cancel() {
        switch phase {
        case .starting where restoringDraft:
            recoveryTask?.cancel()
            recoveryTask = nil
            restoringDraft = false
            phase = .idle
            message = "已停止恢复，草稿保留在本机。"
        case .starting:
            discardRequested = true
            message = "正在取消录制…"
        case .recording: discardRequested = true; stop()
        case .ready: reset(); message = "已丢弃这段录制。"; recoverNextDraft()
        default: break
        }
    }

    private func reset() {
        stopGuarding()
        if let draft { try? FileManager.default.removeItem(at: draft) }
        draft = nil
        handler = nil
        stream = nil
        startedAt = nil
        remaining = 0
        pausedAt = nil
        phase = .idle
    }

    private func exportEdits() throws -> RecordingEdits {
        let start = trimStart.isEmpty ? 0 : Double(trimStart)
        let end = Double(trimEnd)
        let kb = Int64(maxExportKB)
        guard let start, trimEnd.isEmpty || end != nil, maxExportKB.isEmpty || (kb.map { (1...1_000_000_000).contains($0) } ?? false) else {
            throw RecordingError("秒数请输入数字，体积上限请输入正整数 kB。")
        }
        return RecordingEdits(start: start, end: end, muted: muteExport, resolution: resolution, byteLimit: kb.map { $0 * 1000 })
    }
    func estimateExport() {
        guard phase == .ready, let movie = draft, !exportGIF else { return }
        do {
            let edits = try exportEdits()
            message = "正在估算 MP4 体积…"
            Task { @MainActor in
                do {
                    let session = try await RecordingExport.exportSession(movie, edits: edits)
                    let estimate = try await session.estimatedOutputFileLengthInBytes
                    guard phase == .ready, draft == movie, (try? exportEdits()) == edits, !exportGIF else { return }
                    message = estimate > 0 ? "预计约 " + ByteCountFormatter.string(fromByteCount: estimate, countStyle: .file) + "，成品以导出后的实际大小为准。" : "当前编码器未返回体积估计，导出后可查看实际大小。"
                } catch { if phase == .ready, draft == movie { message = error.localizedDescription } }
            }
        } catch { message = error.localizedDescription }
    }
    func save() {
        guard phase == .ready, let movie = draft else { return }
        let edits: RecordingEdits
        do { edits = try exportEdits() } catch { message = error.localizedDescription; return }
        let gif = exportGIF
        let picker = NSSavePanel()
        picker.allowedContentTypes = gif ? [.gif] : [.mpeg4Movie]
        picker.nameFieldStringValue = "屏幕录制-\(Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash)))-\(UUID().uuidString.prefix(4))." + (gif ? "gif" : "mp4")
        picker.title = "导出屏幕录制"
        picker.prompt = "保存"
        guard picker.runModal() == .OK, let target = picker.url else { return }
        phase = .saving
        Task { @MainActor in
            do {
                if gif { try await RecordingExport.saveGIF(movie, to: target, edits: edits) }
                else { try await RecordingExport.saveMP4(movie, to: target, edits: edits) }
                let edited = gif || edits.start > 0 || edits.end != nil || edits.muted || edits.resolution != .original || edits.byteLimit != nil
                if edited { phase = .ready } else { reset() }
                savedURL = target
                let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                message = "已保存 \(target.lastPathComponent) · " + size + (edited ? " · 原片仍可继续导出" : "")
                recoverNextDraft()
            } catch {
                phase = .ready
                message = error.localizedDescription
            }
        }
    }

    func preview() { if phase == .ready, let draft { NSWorkspace.shared.open(draft) } }
    func reveal() { if let savedURL { NSWorkspace.shared.activateFileViewerSelecting([savedURL]) } }
    func openPermissions() {
        configureScreenAccess()
        refreshPermissionNotice()
    }
    func refreshPermissionNotice() {
        if needsPermission && screenAccessCheck() {
            needsPermission = false
            message = "屏幕录制已允许，可以继续。"
        }
        if needsKeyPermission && CGPreflightListenEventAccess() { needsKeyPermission = false }
        if needsMicrophonePermission && AVCaptureDevice.authorizationStatus(for:.audio) == .authorized { needsMicrophonePermission = false }
    }
    func configureKeys() {
        CaptureAccess.configure(check:CGPreflightListenEventAccess,request:CGRequestListenEventAccess,
                showSettings:{ CaptureAccess.openPane("ListenEvent") },preferences:.standard,key:"didRequestGlideKeyDisplay")
        refreshPermissionNotice()
    }
}

struct RecordingPanel: View {
    @ObservedObject var recorder: ScreenRecorder
    var body: some View { ScrollView { controls.padding(.trailing, 3) } }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 11) {
                Image(systemName: recorder.isRecording ? "record.circle.fill" : "video")
                    .foregroundStyle(recorder.isRecording ? Color.red : Color.accentColor)
                    .font(.system(size: 20, weight: .medium))
                Text(recorder.isRecording ? "正在录制" : recorder.phase == .ready || recorder.phase == .saving ? "录制草稿" : "录制设置").font(.headline)
                Spacer()
                if recorder.isRecording, let date = recorder.startedAt {
                    if let pause = recorder.pausedAt { Text(String(format: "已暂停 · %.0f 秒", pause.timeIntervalSince(date))).monospacedDigit() }
                    else { Text(date, style: .timer).monospacedDigit() }
                } else {
                    Text("MP4 · H.264").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            if recorder.phase != .ready && recorder.phase != .saving {
            Picker("录制范围", selection: $recorder.scope) {
                ForEach(RecordingScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(recorder.phase != .idle)
            HStack(spacing: 12) {
                if recorder.scope == .window {
                    Picker("窗口", selection: $recorder.windowID) {
                        if recorder.windows.isEmpty { Text("先读取窗口列表").tag(Optional<CGWindowID>.none) }
                        ForEach(recorder.windows, id: \.id) { window in Text(window.label).tag(Optional(window.id)) }
                    }
                    Button("读取窗口") { recorder.refreshWindows() }
                } else {
                Picker("显示器", selection: $recorder.displayID) {
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                            Text(screen.localizedName).tag(CGDirectDisplayID(id.uint32Value))
                        }
                    }
                }
                    if recorder.scope == .region { Button("框选区域…") { recorder.chooseRegion() } }
                }
                Button("预览范围") { recorder.previewSelection() }
            }.disabled(recorder.phase != .idle)
            HStack(spacing: 12) {
                Toggle("光标", isOn: $recorder.showCursor)
                if #available(macOS 15, *) { Toggle("点击提示", isOn: $recorder.showClicks) }
                Toggle("快捷键提示", isOn: $recorder.showKeys).help("只显示常见 ⌘/⌃ 快捷键（ANSI 键位）和导航键。安全输入时暂停提示。")
                if recorder.scope != .window {
                    Toggle("隐藏桌面与 Dock", isOn: $recorder.hideDesktop).help("录制窗口与纯色背景。开始前可预览。")
                }
            }.controlSize(.small).disabled(recorder.phase != .idle)
            HStack(spacing: 12) {
                Toggle("系统声音", isOn: $recorder.captureAudio)
                Toggle("麦克风", isOn: $recorder.captureMicrophone).disabled(!recorder.supportsMicrophone)
                if recorder.captureMicrophone {
                    Picker("输入设备", selection: $recorder.microphoneID) {
                        Text("系统默认").tag("")
                        ForEach(recorder.microphones, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                    }.labelsHidden()
                    Button(recorder.meterActive ? "停止试音" : "试音") { recorder.testMicrophone() }
                    if recorder.meterActive { ProgressView(value: Double(recorder.micLevel)).frame(width: 42).accessibilityLabel("麦克风电平") }
                } else if !recorder.supportsMicrophone { Text("麦克风需要 macOS 15").foregroundStyle(.secondary) }
            }.controlSize(.small).disabled(recorder.phase != .idle)
            }
            if recorder.phase == .ready {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("选段（秒）")
                        TextField("0", text: $recorder.trimStart).frame(width: 62)
                        Text("至")
                        TextField(recorder.draftDuration.map { String(format: "%.2f", $0) } ?? "结尾", text: $recorder.trimEnd).frame(width: 72)
                        Picker("格式", selection: $recorder.exportGIF) {
                            Text("MP4").tag(false); Text("GIF").tag(true)
                        }.labelsHidden().frame(width: 76)
                        if !recorder.exportGIF { Toggle("静音", isOn: $recorder.muteExport) }
                    }
                    HStack {
                        if !recorder.exportGIF {
                            Picker("分辨率", selection: $recorder.resolution) {
                                ForEach(RecordingResolution.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                        } else { Text("GIF · 最长边 640 px / 8 fps / 最多 60 秒").font(.caption) }
                        TextField("体积上限", text: $recorder.maxExportKB).frame(width: 75)
                        Text("kB").foregroundStyle(.secondary)
                        if !recorder.exportGIF { Button("估算") { recorder.estimateExport() } }
                    }
                }.textFieldStyle(.roundedBorder).controlSize(.small)
            }
            HStack(spacing: 10) {
                switch recorder.phase {
                case .idle:
                    Button { recorder.start() } label: { Label("开始录制", systemImage: "record.circle") }
                        .buttonStyle(GlidePrimaryStyle())
                    Picker("倒计时", selection: $recorder.countdown) {
                        Text("立即").tag(0); Text("3 秒").tag(3); Text("5 秒").tag(5)
                    }.frame(width: 122)
                    if recorder.hasPendingRecovery { Button("恢复草稿") { recorder.recoverNextDraft() } }
                    if recorder.needsPermission { Button("设置录屏权限") { recorder.openPermissions() } }
                    if recorder.needsKeyPermission {
                        Button("输入监控权限") {
                            recorder.configureKeys()
                        }
                    }
                    if recorder.needsMicrophonePermission {
                        Button("麦克风权限") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
                        }
                    }
                    if recorder.savedURL != nil { Button("在访达中显示") { recorder.reveal() } }
                case .starting:
                    ProgressView().controlSize(.small)
                    Text(recorder.restoringDraft ? "正在恢复草稿…" : recorder.remaining > 0 ? "\(recorder.remaining) 秒后开始…" : "准备录制…")
                    Button(recorder.restoringDraft ? "停止恢复" : "取消") { recorder.cancel() }
                case .recording:
                    Button { recorder.stop() } label: { Label("停止录制", systemImage: "stop.fill") }
                        .buttonStyle(GlidePrimaryStyle())
                    Button(recorder.pausedAt == nil ? "暂停" : "继续") { recorder.togglePause() }
                    Button("取消录制") { confirmDiscard() }
                case .stopping, .saving:
                    ProgressView().controlSize(.small)
                    Text(recorder.phase == .stopping ? "正在完成视频…" : "正在保存视频…")
                case .ready:
                    Button(recorder.exportGIF ? "保存 GIF…" : "保存 MP4…") { recorder.save() }.buttonStyle(GlidePrimaryStyle())
                    Button("预览原片") { recorder.preview() }
                    if recorder.savedURL != nil { Button("显示成品") { recorder.reveal() } }
                    Button("丢弃") { confirmDiscard() }
                }
            }.controlSize(.regular)
            if recorder.hasUnplayableDrafts {
                Button("查看待检查的草稿") { recorder.revealUnplayableDrafts() }
            }
            if !recorder.message.isEmpty {
                Text(recorder.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .onChange(of: recorder.captureMicrophone) { _, _ in recorder.stopMeter() }
        .onChange(of: recorder.microphoneID) { _, _ in recorder.stopMeter() }
        .onDisappear { recorder.stopMeter() }
        .sheet(isPresented: Binding(get: { recorder.previewImage != nil }, set: { if !$0 { recorder.previewImage = nil } })) {
            if let image = recorder.previewImage {
                VStack(alignment: .leading, spacing: 10) {
                    Text("录制范围预览").font(.headline)
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 540, maxHeight: 300)
                    HStack { Spacer(); Button("完成") { recorder.previewImage = nil }.keyboardShortcut(.cancelAction) }
                }.padding(16)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.10)))
    }

    private func confirmDiscard() {
        let alert = NSAlert()
        alert.messageText = "丢弃这段录制？"
        alert.informativeText = "丢弃后无法恢复这段视频。"
        alert.addButton(withTitle: "保留")
        alert.addButton(withTitle: "丢弃")
        if alert.runModal() == .alertSecondButtonReturn { recorder.cancel() }
    }
}
