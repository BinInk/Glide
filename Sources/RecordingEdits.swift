import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum RecordingResolution: String, CaseIterable {
    case original = "原分辨率", hd = "最长 1280 × 720", sd = "最长 640 × 480"

    var preset: String {
        switch self {
        case .original: return AVAssetExportPresetHighestQuality
        case .hd: return AVAssetExportPreset1280x720
        case .sd: return AVAssetExportPreset640x480
        }
    }
}

struct RecordingEdits: Equatable {
    var start: Double = 0
    var end: Double?
    var muted = false
    var resolution: RecordingResolution = .original
    var byteLimit: Int64?

    func range(duration: CMTime) throws -> CMTimeRange {
        let last = end ?? duration.seconds
        guard start.isFinite, last.isFinite, start >= 0, last > start, last <= duration.seconds + 0.001 else {
            throw RecordingError("请检查裁剪秒数：起点须早于终点，并位于原片时长内。")
        }
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60_000),
                           end: min(duration, CMTime(seconds: last, preferredTimescale: 60_000)))
    }
}

extension RecordingExport {
    static func exportSession(_ source: URL, edits: RecordingEdits) async throws -> AVAssetExportSession {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        let range = try edits.range(duration: duration)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let mixed = !edits.muted && audio.count > 1
        var exportAsset: AVAsset = asset
        var mix: AVAudioMix?
        if edits.muted || mixed {
            let composition = AVMutableComposition()
            let video = try await asset.loadTracks(withMediaType: .video)
            let inputs = video + (edits.muted ? [] : audio)
            var levels: [AVAudioMixInputParameters] = []
            for track in inputs {
                guard let new = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw RecordingError("不能创建导出轨道。")
                }
                let span = try await track.load(.timeRange)
                try new.insertTimeRange(span, of: track, at: span.start)
                if track.mediaType == .video { new.preferredTransform = try await track.load(.preferredTransform) }
                else {
                    let level = AVMutableAudioMixInputParameters(track: new)
                    level.setVolume(1 / Float(audio.count), at: .zero)
                    levels.append(level)
                }
            }
            if mixed {
                let audioMix = AVMutableAudioMix()
                audioMix.inputParameters = levels
                mix = audioMix
            }
            exportAsset = composition
        }
        let preset = !mixed && edits.resolution == .original && edits.byteLimit == nil && edits.start == 0 && edits.end == nil
            ? AVAssetExportPresetPassthrough : edits.resolution.preset
        guard let session = AVAssetExportSession(asset: exportAsset, presetName: preset), session.supportedFileTypes.contains(.mp4) else {
            throw RecordingError("当前录制无法导出为所选清晰度的 MP4。")
        }
        session.audioMix = mix
        session.timeRange = range
        if let limit = edits.byteLimit {
            guard limit > 0 else { throw RecordingError("请提高目标体积。") }
            session.fileLengthLimit = limit
        }
        return session
    }

    static func encodeMP4(_ source: URL, temporary: URL, edits: RecordingEdits) async throws {
        let session = try await exportSession(source, edits: edits)
        if #available(macOS 15, *) { try await session.export(to: temporary, as: .mp4) }
        else {
            session.outputURL = temporary
            session.outputFileType = .mp4
            await session.export()
            guard session.status == .completed else { throw session.error ?? RecordingError("导出 MP4 失败。") }
        }
        if let limit = edits.byteLimit {
            let bytes = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let bytes, Int64(bytes) <= limit else { throw RecordingError("成片超过体积上限，请降低分辨率、缩短选段或提高上限。") }
        }
    }

    static func saveGIF(_ source: URL, to destination: URL, edits: RecordingEdits) async throws {
        let asset = AVURLAsset(url: source)
        let range = try edits.range(duration: try await asset.load(.duration))
        let duration = range.duration.seconds
        guard duration <= 60 else { throw RecordingError("GIF 支持最多 60 秒，请缩短选段。") }
        let count = max(1, Int(ceil(duration * 8)))
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".mackit-" + UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.gif.identifier as CFString, count, nil)
        else { throw RecordingError("无法写入 GIF 目录。") }
        CGImageDestinationSetProperties(writer, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.06, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.06, preferredTimescale: 600)
        for index in 0..<count {
            try Task.checkCancellation()
            let offset = Double(index) / 8
            let (image, _) = try await generator.image(at: range.start + CMTime(seconds: offset, preferredTimescale: 600))
            let delay = max(0.02, min(0.125, duration - offset))
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]]
            CGImageDestinationAddImage(writer, image, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(writer) else { throw RecordingError("GIF 编码失败，草稿已保留。") }
        if let limit = edits.byteLimit,
           Int64(try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) > limit {
            throw RecordingError("GIF 超过体积上限，请缩短选段或提高上限。")
        }
        try publish(temporary, to: destination)
    }
}
