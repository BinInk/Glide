import AppKit
import Vision

/// The same local rules drive the writing preview, clipboard and screenshot editor.
/// No original tokens are cached. These are suggestions, not a guarantee.
enum GlidePrivacy {
    private static let rules: [(NSRegularExpression, String)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#, "私钥"),
        (#"(?i)(?:\b(?:proxy-)?authorization|cookie|set-cookie)[ \t]*[:=][ \t]*[^\r\n]+"#, "认证信息"),
        (#"(?i)(?:["']?\b(?:x[-_])?(?:api[-_]?key|access[-_]?token|refresh[-_]?token|token|password|passwd|secret|signature|x-amz-signature)|密钥|密码)["']?[ \t]*[:=：][ \t]*(?:"[^"\n]*"|'[^'\n]*'|[^\s,;&}\]]+)"#, "凭据"),
        (#"(?i)(?:\b(?:sk-|gh[pousr]_|github_pat_|AKIA|xox[baprs]-|AIza)[A-Z0-9_\-]{10,}|\bbearer[ \t]+[A-Z0-9._~+/\-=]{6,})"#, "密钥"),
        (#"(?<![a-zA-Z0-9_.+%\-])[a-zA-Z0-9_.+%\-]{1,128}@[\w.\-]{1,253}\.[A-Za-z]{2,32}"#, "邮箱"),
        (#"(?<!\d)(?:\+?86[ -]?)?1[3-9]\d[ -]?\d{4}[ -]?\d{4}(?!\d)"#, "手机号"),
        (#"(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)"#, "证件号")
    ].map { (try! NSRegularExpression(pattern:$0.0),$0.1) }
    static func scrub(_ text: String) -> (text:String,count:Int) {
        let source = text as NSString
        if source.length > 1_000_000 { return ("【内容过长，请分段检查】",1) }
        let all = NSRange(location:0,length:source.length)
        var hits = [(NSRange,String)]()
        let hasDigits = text.utf8.contains(where:{ (48...57).contains($0) })
        let hasAssignments = text.contains(":") || text.contains("=") || text.contains("：")
        for (regex,label) in rules {
            if !hasDigits && (label == "手机号" || label == "证件号") { continue }
            if !hasAssignments && (label == "凭据" || label == "认证信息") { continue }
            if label == "私钥" && !text.contains("PRIVATE KEY") { continue }
            if label == "邮箱" && !text.contains("@") { continue }
            regex.enumerateMatches(in:text,range:all) { match,_,stop in
                if hits.count > 5000 { stop.pointee = true; return }
                if let range = match?.range { hits.append((range,label)) }
            }
        }
        guard hits.count <= 5000 else { return ("【匹配过多，请分段检查】",1) }
        guard !hits.isEmpty else { return (text,0) }
        var result = "", last = 0, count = 0
        for (range,label) in hits.sorted(by:{ a,b in
            a.0.location == b.0.location ? a.0.length > b.0.length : a.0.location < b.0.location
        }) {
            if range.location >= last {
                result += source.substring(with:NSRange(location:last,length:range.location-last))
                result += "【已隐藏" + label + "】"
                count += 1
            }
            last = max(last,NSMaxRange(range))
        }
        result += source.substring(from:last)
        return (result,count)
    }
    // Vision takes a top-left pixel crop. Its observations are relative to the
    // bottom left of that crop. Keep overlap for lines straddling a tile edge.
    static func scanTiles(width:Int,height:Int) -> [CGRect] {
        func starts(_ n:Int, _ limit:Int, _ overlap:Int) -> [Int] {
            guard n > limit else { return [0] }
            let stride = limit - overlap
            let steps = (n - limit + stride - 1) / stride
            return (0...steps).map { ($0 * (n - limit)) / steps }
        }
        let xs = starts(width,3328,896), ys = starts(height,2432,160)
        return ys.flatMap { y in xs.map { x in
            CGRect(x:x,y:y,width:min(width,3328),height:min(height,2432))
        } }
    }

    static func blocks(_ image:CGImage, task:PrivacyScan, stage:(Int,Int,Int)->Void) throws -> [CGRect] {
        let tiles = scanTiles(width:image.width,height:image.height)
        var matches = [CGRect]()
        for (index,tile) in tiles.enumerated() {
            try task.check()
            try autoreleasepool {
                guard let part = tiles.count == 1 ? image : image.cropping(to:tile) else {
                    throw DocumentToolError.message("无法读取分区，请裁剪后重试。")
                }
                // The multilingual recognizer sometimes reads @ as C. Check Latin separately.
                for pass in 1...2 {
                    try task.check()
                    stage(index+1,tiles.count,pass)
                    let rows = try LocalOCR.read(part,latinPass:pass == 2,scan:task)
                    for row in rows {
                        try task.check()
                        let lines = row.topCandidates(2).map(\.string)
                        guard lines.contains(where:{ scrub($0).count > 0 || scrub($0.replacingOccurrences(of:" ",with:"")).count > 0 }) else { continue }
                        let box = VNImageRectForNormalizedRect(row.boundingBox,part.width,part.height)
                            .offsetBy(dx:tile.minX,dy:CGFloat(image.height)-tile.maxY)
                        let rect = box.insetBy(dx:-max(6,box.height*0.36),dy:-max(4,box.height*0.24)).integral
                        if let i = matches.firstIndex(where:{ previous in
                            let overlap = previous.intersection(rect)
                            return !overlap.isNull && overlap.width * overlap.height > 0.6 * min(previous.width*previous.height,rect.width*rect.height)
                        }) { matches[i] = matches[i].union(rect) }
                        else { matches.append(rect) }
                        if matches.count > 500 { return }
                    }
                    if matches.count > 500 { return }
                }
            }
            if matches.count > 500 { break }
        }
        return matches
    }
}

final class PrivacyScan {
    private let lock = NSLock()
    private var active:VNRecognizeTextRequest?
    private var cancelled = false
    func activate(_ request:VNRecognizeTextRequest) throws {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { throw CancellationError() }
        active = request
    }
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }
    func cancel() {
        lock.lock()
        let request = active
        active = nil
        cancelled = true
        lock.unlock()
        request?.cancel()
    }
}

extension AnnotationModel {
    func stopPrivacyScan() {
        guard let scan = privacyScan else { return }
        privacyScan = nil
        scan.cancel()
        message = "已停止识别，未添加自动遮挡。"
    }

    func applyPrivacyBlocks(_ boxes:[CGRect], revision: UUID) {
        guard canvasRevision == revision, image != nil else { return }
        var next = scene
        for box in boxes.prefix(500) {
            let area = box.applying(imageToOutput.inverted()).integral.intersection(viewport)
            guard !area.isNull, area.width > 0, area.height > 0 else { continue }
            next.marks.append(ImageMark(tool:.cover,color:.ink,start:area.origin,end:CGPoint(x:area.maxX,y:area.maxY),width:3))
        }
        let count = next.marks.count - marks.count
        guard count > 0 else { message = "未识别到匹配项。请检查画面并手动遮挡遗漏。"; return }
        apply(next)
        selected = nil
        message = boxes.count > 500 ? "仅遮挡前 500 处，还有未处理的内容。请分段检查。" : "已遮挡 \(count) 行，可撤销。请复查遗漏，分享时导出 PNG。"
    }
    func suggestPrivacyBlocks() {
        guard !isExporting, !scanningPrivacy else { return }
        commitInput()
        guard let image else { message = "请先打开图片。"; return }
        let frame = AnnotationFrame(revision:canvasRevision,image:image,original:nil,scene:scene,outputSize:renderedSize,transform:imageToOutput)
        let task = PrivacyScan()
        privacyScan = task
        message = "准备检查画面…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { () throws -> [CGRect] in
                try task.check()
                let input = frame.scene.marks.isEmpty && frame.transform.isIdentity && frame.scene.crop == nil
                    ? frame.image : try frame.renderedImage()
                return try GlidePrivacy.blocks(input,task:task) { tile,total,pass in
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.privacyScan === task else { return }
                        let prefix = total == 1 ? "\(pass)/2" : "分区 \(tile)/\(total)"
                        self.message = prefix + (pass == 1 ? "  本机识别文字…" : "  复查邮箱和凭据…")
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.privacyScan === task else { return }
                self.privacyScan = nil
                guard self.canvasRevision == frame.revision else { self.message = "画面已更改，请重新识别。"; return }
                switch result {
                case .success(let areas): self.applyPrivacyBlocks(areas,revision:frame.revision)
                case .failure: self.message = "识别未完成，未添加遮挡。可裁剪后重试或手动遮挡。"
                }
            }
        }
    }
}
