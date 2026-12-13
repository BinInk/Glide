import Vision

/// On some systems Vision's newest recognition engine fails during model
/// initialization. Revision 2 supports both Chinese and English. Only use
/// revisions this OS advertises, and never retry a cancelled recognition.
enum LocalOCR {
    // Reproduced on macOS 27 with mixed Chinese/English input. Other OS
    // releases keep their system default unless it reports an error.
    private static let preferCompatible = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27

    static func read(_ image:CGImage, latinPass:Bool = false,
                     scan:PrivacyScan? = nil) throws -> [VNRecognizedTextObservation] {
        return try run(preferCompatible:preferCompatible && !latinPass,latinPass:latinPass,scan:scan) {
            VNImageRequestHandler(cgImage:image,options:[:])
        }
    }

    static func text(_ data:Data) throws -> String {
        try joined(run(preferCompatible:preferCompatible,latinPass:false,scan:nil) {
            VNImageRequestHandler(data:data)
        })
    }

    static func joined(_ rows:[VNRecognizedTextObservation]) -> String {
        rows.compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
    }

    private static func run(preferCompatible:Bool,latinPass:Bool,scan:PrivacyScan?,
                            handler:()->VNImageRequestHandler) throws -> [VNRecognizedTextObservation] {
        let current = VNRecognizeTextRequest.defaultRevision
        let compatible = 2
        let canSwitch = VNRecognizeTextRequest.supportedRevisions.contains(compatible) && current != compatible
        return try retry(preferCompatible:preferCompatible && canSwitch,canSwitch:canSwitch,scan:scan) { fallback in
            try autoreleasepool {
                let request = VNRecognizeTextRequest()
                request.revision = fallback ? compatible : current
                request.recognitionLevel = latinPass ? .fast : .accurate
                request.recognitionLanguages = latinPass ? ["en-US"] : ["zh-Hans","en-US"]
                try scan?.activate(request)
                try handler().perform([request])
                try scan?.check()
                return request.results ?? []
            }
        }
    }

    static func retry<T>(preferCompatible:Bool,canSwitch:Bool = true,scan:PrivacyScan?,attempt:(Bool)throws -> T) throws -> T {
        try scan?.check()
        do { return try attempt(preferCompatible) }
        catch is CancellationError { throw CancellationError() }
        catch {
            try scan?.check()
            guard canSwitch else { throw error }
            return try attempt(!preferCompatible)
        }
    }
}
