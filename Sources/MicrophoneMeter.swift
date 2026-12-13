import AVFoundation

final class MicrophoneMeter: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "local.mackit.recorder.mic-check")
    private let session = AVCaptureSession()
    private let update: (Float) -> Void
    private var lastUpdate = 0.0

    init(device: AVCaptureDevice, update: @escaping (Float) -> Void) throws {
        self.update = update
        super.init()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw RecordingError("无法开启所选麦克风。") }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsBigEndianKey: false]
        guard session.canAddOutput(output) else { throw RecordingError("麦克风电平不可用。") }
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
    }
    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }

    static func levelOfFloat32(_ sample: CMSampleBuffer) -> Float {
        let level = try? sample.withAudioBufferList { buffers, _ -> Float in
            var squareSum = 0.0
            var count = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let values = data.assumingMemoryBound(to: Float.self)
                let size = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
                for i in 0..<size { let value = Double(values[i]); squareSum += value * value }
                count += size
            }
            guard count > 0, squareSum > 0 else { return 0 }
            let db = 10 * log10(squareSum / Double(count))
            return Float(max(0, min(1, (db + 60) / 60)))
        }
        return level ?? 0
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastUpdate >= 0.09 else { return }
        lastUpdate = now
        let value = Self.levelOfFloat32(sampleBuffer)
        DispatchQueue.main.async { self.update(value) }
    }
}
