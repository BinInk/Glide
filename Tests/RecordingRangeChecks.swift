import AVFoundation
import ImageIO

private func pictureSample(at time: CMTime) -> CMSampleBuffer {
    var pixel: CVPixelBuffer?
    precondition(CVPixelBufferCreate(kCFAllocatorDefault, 120, 80, kCVPixelFormatType_32BGRA, nil, &pixel) == noErr)
    CVPixelBufferLockBaseAddress(pixel!, [])
    let stride = CVPixelBufferGetBytesPerRow(pixel!)
    let address = CVPixelBufferGetBaseAddress(pixel!)!.assumingMemoryBound(to: UInt8.self)
    memset(address, 120, stride * 80)
    for y in 0..<80 { for x in 0..<120 { address[y * stride + x * 4 + 3] = 255 } }
    CVPixelBufferUnlockBaseAddress(pixel!, [])
    var description: CMVideoFormatDescription?
    precondition(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel!, formatDescriptionOut: &description) == noErr)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 20), presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    precondition(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel!, formatDescription: description!, sampleTiming: &timing, sampleBufferOut: &sample) == noErr)
    return sample!
}

private func tone(at time: CMTime, hz: Double, stereo: Bool) -> CMSampleBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: stereo ? 2 : 1)!
    let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2400)!
    pcm.frameLength = 2400
    for channel in 0..<Int(format.channelCount) {
        let samples = pcm.floatChannelData![channel]
        for i in 0..<2400 { samples[i] = 0.6 * Float(sin(2 * Double.pi * hz * (time.seconds + Double(i) / 48_000))) }
    }
    var description: CMAudioFormatDescription?
    precondition(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: format.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr)
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
    precondition(CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: description, sampleCount: 2400, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr)
    precondition(CMSampleBufferSetDataBufferFromAudioBufferList(sample!, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList) == noErr)
    precondition(CMSampleBufferSetDataReady(sample!) == noErr)
    return sample!
}

private func checkMixedFrequencies(_ url: URL) async throws {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    precondition(tracks.count == 1, "Expected one mixed track")
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000])
    reader.add(output)
    precondition(reader.startReading())
    var values: [Float] = []
    while let sample = output.copyNextSampleBuffer(), let block = sample.dataBuffer {
        let count = CMBlockBufferGetDataLength(block) / 4
        var floats = [Float](repeating: 0, count: count)
        let status = floats.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: $0.baseAddress!) }
        precondition(status == noErr)
        values += floats
    }
    precondition(values.count > 24_000)
    func amplitude(_ hz: Double) -> Double {
        var sine = 0.0; var cosine = 0.0
        for i in 6000..<24000 {
            let phase = 2 * Double.pi * hz * Double(i) / 48000
            sine += Double(values[i]) * sin(phase)
            cosine += Double(values[i]) * cos(phase)
        }
        return hypot(sine, cosine) / 18_000
    }
    precondition(amplitude(400) > 0.03 && amplitude(800) > 0.03, "Export lost microphone or system sound")
}

func checkRecordingRangeAndSound(in directory: URL) throws {
    try checkRecordingShortcutBadge(in: directory)
    precondition(RecordingSelection.pixelSize(points: CGSize(width: 800, height: 450), scale: 2) == CGSize(width: 1600, height: 900))
    precondition(RecordingSelection.pixelSize(points: CGSize(width: 2560, height: 1440), scale: 2) == CGSize(width: 1920, height: 1080))
    precondition(ScreenRecorder.diskIsLow(63 * 1024 * 1024) && !ScreenRecorder.diskIsLow(128 * 1024 * 1024))
    precondition(MicrophoneMeter.levelOfFloat32(tone(at: .zero, hz: 400, stereo: true)) > 0.8)
    let draft = directory.appendingPathComponent("fixture-av.mov")
    let writer = try MovieWriter(url: draft, width: 120, height: 80, capturesAudio: true, capturesMicrophone: true)
    for i in 0..<40 {
        if i == 20 {
            try writer.queue.sync {
                writer.setPaused(true, uptime: 100)
                try writer.append(pictureSample(at: CMTime(seconds: 5, preferredTimescale: 600)), isVideo: true)
                writer.setPaused(false, uptime: 110)
            }
        }
        let time = CMTime(value: Int64(i + (i >= 20 ? 200 : 0)), timescale: 20)
        try writer.queue.sync {
            try writer.append(pictureSample(at: time), isVideo: true)
            try writer.append(tone(at: time, hz: 400, stereo: true), isVideo: false)
            try writer.append(tone(at: time, hz: 800, stereo: false), isVideo: false, isMicrophone: true)
        }
        Thread.sleep(forTimeInterval: 0.004)
    }
    let movie = directory.appendingPathComponent("fixture-mixed.mp4")
    let done = DispatchSemaphore(value: 0)
    var problem: Error?
    writer.finish(discard: false) { error in
        Task {
            defer { done.signal() }
            do {
                if let error { throw error }
                let rawDuration = try await AVURLAsset(url: draft).load(.duration).seconds
                precondition(rawDuration >= 1.9 && rawDuration < 2.1, "Paused ten seconds must disappear")
                try await RecordingExport.saveMP4(draft, to: movie, edits: RecordingEdits(start: 0.2, end: 1.5))
                let duration = try await AVURLAsset(url: movie).load(.duration).seconds
                precondition(abs(duration - 1.3) < 0.07)
                try await checkMixedFrequencies(movie)
                let silent = directory.appendingPathComponent("fixture-muted.mp4")
                try await RecordingExport.saveMP4(draft, to: silent, edits: RecordingEdits(start: 0.2, end: 0.85, muted: true))
                let silentTracks = try await AVURLAsset(url: silent).loadTracks(withMediaType: .audio)
                precondition(silentTracks.isEmpty)
                let tooSmall = directory.appendingPathComponent("must-not-publish.mp4")
                do {
                    try await RecordingExport.saveMP4(draft, to: tooSmall, edits: RecordingEdits(byteLimit: 5))
                    preconditionFailure("Accepted an oversized movie")
                } catch { precondition(!FileManager.default.fileExists(atPath: tooSmall.path) && FileManager.default.fileExists(atPath: draft.path)) }
                let gif = directory.appendingPathComponent("fixture-av.gif")
                try await RecordingExport.saveGIF(draft, to: gif, edits: RecordingEdits(start: 0.15, end: 0.65))
                let images = CGImageSourceCreateWithURL(gif as CFURL, nil)!
                precondition(CGImageSourceGetCount(images) == 4)
            } catch { problem = error }
        }
    }
    precondition(done.wait(timeout: .now() + 25) == .success)
    if let problem { throw problem }
}

private func checkRecordingShortcutBadge(in directory: URL) throws {
    precondition(RecordingShortcutCue.label(key: 8, flags: .command, secure: false) == "⌘C")
    precondition(RecordingShortcutCue.label(key: 8, flags: .command, secure: true) == nil)
    precondition(RecordingShortcutCue.label(key: 123, flags: [], secure: false) == "←")
    for key in [UInt16(0), 8, 49, 36, 51] {
        precondition(RecordingShortcutCue.label(key: key, flags: [], secure: false) == nil)
        precondition(RecordingShortcutCue.label(key: key, flags: .option, secure: false) == nil)
        precondition(RecordingShortcutCue.label(key: key, flags: .shift, secure: false) == nil)
    }
    let url = directory.appendingPathComponent("shortcut-cue-fixture.mov")
    let writer = try MovieWriter(url: url, width: 120, height: 80, capturesAudio: false, secureInput: { false })
    try writer.queue.sync { try writer.append(pictureSample(at: .zero), isVideo: true) }
    Thread.sleep(forTimeInterval: 0.12)
    writer.showShortcut("⌘C") { error in preconditionFailure(error.localizedDescription) }
    Thread.sleep(forTimeInterval: 1.52)
    let done = DispatchSemaphore(value: 0)
    var problem: Error?
    writer.finish(discard: false) { error in
        Task {
            defer { done.signal() }
            do {
                if let error { throw error }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                func darkPixels(at second: Double) async throws -> Int {
                    let (image, _) = try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600))
                    let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    let values = bitmap.data!.assumingMemoryBound(to: UInt8.self)
                    var dark = 0
                    for y in 0..<image.height { for x in 0..<image.width where values[y * bitmap.bytesPerRow + x] < 60 { dark += 1 } }
                    return dark
                }
                let visible = try await darkPixels(at: 0.7)
                let cleared = try await darkPixels(at: 1.54)
                precondition(visible > 90 && cleared < 20, "Encoded static desktop did not show and clear its shortcut cue")
            } catch { problem = error }
        }
    }
    precondition(done.wait(timeout: .now() + 12) == .success)
    if let problem { throw problem }
}
