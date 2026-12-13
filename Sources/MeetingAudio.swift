import AVFoundation
import Speech
import Foundation

struct MeetingFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// An imported recording is borrowed in place. An export or deletion in the
/// recorder must never cause a new file at the same path to be transcribed.
struct MeetingSource: Equatable {
    let url: URL
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let seconds: Int
    private let nanos: Int
    init(_ file: URL) throws {
        var info = stat()
        guard file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost",
              lstat(file.path,&info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0 else {
            throw MeetingFailure("请选择本机可读取的音频或视频文件。")
        }
        url = file
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
    func validate() throws {
        guard (try? Self(url)) == self else { throw MeetingFailure("源文件已移动或改变。请重新导入，已转录的文字仍保留。") }
    }
    func asset() throws -> AVURLAsset {
        try validate()
        return AVURLAsset(url:url,options:[AVURLAssetReferenceRestrictionsKey:AVAssetReferenceRestrictions.forbidAll.rawValue,
                                           AVURLAssetPreferPreciseDurationAndTimingKey:true])
    }
}

struct MeetingInterval: Equatable {
    // Extra context either side of the boundaries avoids cutting a syllable in two.
    static let span = 42.0
    let from: Double
    let to: Double
    let readStart: Double
    let readEnd: Double
    static func slices(duration: Double) throws -> [MeetingInterval] {
        guard duration.isFinite && duration > 0 && duration <= 7*24*3600 else {
            throw MeetingFailure("无法读取有效时长，或文件超过 7 天。请检查录音。")
        }
        return (0..<Int(ceil(duration/span))).map { i in
            let start = span * Double(i), end = min(duration,start + span)
            return Self(from:start,to:end,readStart:max(0,start - 1),readEnd:min(duration,end + 1))
        }
    }
    func owns(timestamp:Double, duration:Double) -> Bool {
        let midpoint = readStart + timestamp + max(0,duration)/2
        return midpoint >= from && midpoint < to
    }
    func line(_ transcription:SFTranscription) -> String {
        let segments = transcription.segments
        let text = transcription.formattedString as NSString
        let kept = segments.filter { owns(timestamp:$0.timestamp, duration:$0.duration) }
        guard let first = kept.first, let last = kept.last else { return "" }
        let lo = first.substringRange.location
        let hi = NSMaxRange(last.substringRange)
        let start = lo == segments.first?.substringRange.location ? 0 : lo
        let end = hi == segments.last.map({ NSMaxRange($0.substringRange) }) ? text.length : hi
        guard start >= 0, end > start, end <= text.length else { return "" }
        let part = text.substring(with:NSRange(location:start,length:end-start)).trimmingCharacters(in:.whitespacesAndNewlines)
        return part.isEmpty ? "" : "[\(MeetingNotes.clock(max(from,readStart+first.timestamp)))] " + part
    }
}

/// Decode one bounded window on the cooperative worker pool. Mix the audio tracks
/// so both sides of a call survive videos with separate microphone/system tracks.
struct MeetingAudio {
    let source: MeetingSource
    let asset: AVURLAsset
    let tracks: [AVAssetTrack]
    let intervals: [MeetingInterval]
    static func load(_ source: MeetingSource) async throws -> MeetingAudio {
        let asset = try source.asset()
        let tracks = try await asset.loadTracks(withMediaType:.audio)
        guard !tracks.isEmpty else { throw MeetingFailure("这个文件没有音轨。录屏时请打开麦克风或系统声音。") }
        let duration = try await asset.load(.duration).seconds
        try Task.checkCancellation()
        return try MeetingAudio(source:source,asset:asset,tracks:tracks,intervals:MeetingInterval.slices(duration:duration))
    }

    func decode(_ slice:MeetingInterval) async throws -> AVAudioPCMBuffer? {
        try Task.checkCancellation()
        try source.validate()
        let rate = 16_000.0
        let reader = try AVAssetReader(asset:asset)
        let time = CMTimeRange(start:CMTime(seconds:slice.readStart,preferredTimescale:16000),
                               end:CMTime(seconds:slice.readEnd,preferredTimescale:16000))
        reader.timeRange = time
        let settings: [String:Any] = [AVFormatIDKey:kAudioFormatLinearPCM, AVLinearPCMIsFloatKey:true, AVLinearPCMBitDepthKey:32,
                                      AVNumberOfChannelsKey:1,AVSampleRateKey:rate,AVLinearPCMIsNonInterleaved:false]
        let output = AVAssetReaderAudioMixOutput(audioTracks:tracks,audioSettings:settings)
        output.alwaysCopiesSampleData = false
        let capacity = Int(ceil((slice.readEnd-slice.readStart)*rate))
        guard capacity > 0, capacity <= 45*16000, reader.canAdd(output),
              let format = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(capacity)),
              let samples = buffer.floatChannelData?[0] else { throw MeetingFailure("无法准备这段音频。") }
        samples.initialize(repeating:0,count:capacity)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MeetingFailure("无法解码音频。") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var used = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let pts = sample.presentationTimeStamp.seconds
            guard pts.isFinite, abs(pts) < 1e9, let block = sample.dataBuffer else { throw MeetingFailure("音频时间戳或数据不完整。") }
            let dest = Int(((pts-slice.readStart)*rate).rounded())
            let offset = max(0,-dest)
            let index = max(0,dest)
            let length = min(capacity-index,CMBlockBufferGetDataLength(block)/4-offset)
            guard length > 0 else { continue }
            let status = CMBlockBufferCopyDataBytes(block,atOffset:offset*4,dataLength:length*4,destination:samples.advanced(by:index))
            guard status == noErr else { throw MeetingFailure("无法读取完整的音频数据。") }
            used = max(used,index+length)
        }
        guard reader.status == .completed else { throw reader.error ?? MeetingFailure("音频读取中断。") }
        try source.validate()
        guard used > 0 else { return nil }
        buffer.frameLength = AVAudioFrameCount(used)
        return buffer
    }
}

@MainActor final class MeetingSpeech {
    private var continuation: CheckedContinuation<String,Error>?
    private var task: SFSpeechRecognitionTask?
    private var timeout: Task<Void,Never>?
    private var id: UUID?
    private let recognizer: SFSpeechRecognizer

    static func authorized() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status == .authorized }
        return await withCheckedContinuation { reply in
            SFSpeechRecognizer.requestAuthorization { reply.resume(returning:$0 == .authorized) }
        }
    }

    init(language: String) throws {
        guard let service = SFSpeechRecognizer(locale:Locale(identifier:language)),service.supportsOnDeviceRecognition else {
            throw MeetingFailure("当前语言的本地识别不可用。请检查系统语言与听写资源，或选择其他语言。音频不会上传。")
        }
        self.recognizer = service
    }

    nonisolated static func localRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true
        return request
    }

    func recognize(_ buffer:AVAudioPCMBuffer,slice:MeetingInterval) async throws -> String {
        try Task.checkCancellation()
        guard recognizer.supportsOnDeviceRecognition && recognizer.isAvailable else {
            throw MeetingFailure("本机语音识别暂不可用，已停止。不会改用在线识别。")
        }
        let token = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                id = token
                continuation = reply
                let request = Self.localRequest()
                task = recognizer.recognitionTask(with:request) { [weak self] result,error in
                    DispatchQueue.main.async {
                        if let result, result.isFinal {
                            self?.finish(token,.success(slice.line(result.bestTranscription)))
                        } else if let error = error as NSError? {
                            if error.domain == "kAFAssistantErrorDomain" && error.code == 1110 {
                                self?.finish(token,.success(""))
                            } else {
                                self?.finish(token,.failure(MeetingFailure("本地识别中断（\(error.code)），请确认语言资源和系统权限。")))
                            }
                        }
                    }
                }
                request.append(buffer)
                request.endAudio()
                timeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for:.seconds(100)) } catch { return }
                    self?.finish(token,.failure(MeetingFailure("本段识别超时，请重试。")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(token,.failure(CancellationError())) }
        }
    }

    private func finish(_ token:UUID,_ result:Result<String,Error>) {
        guard id == token, let reply = continuation else { return }
        id = nil
        continuation = nil
        timeout?.cancel()
        timeout = nil
        if case .failure = result { task?.cancel() }
        task = nil
        reply.resume(with:result)
    }
}
