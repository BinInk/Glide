import Foundation
import AVFoundation
import Speech

private func syntheticMeetingTone(at url:URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate:32_000,channels:2)!
    let output = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:32_000,channels:2,interleaved:true)!
    let writer = try AVAudioFile(forWriting:url,settings:output.settings)
    // Stereo fixture with different levels in each 42 second interval. This tests
    // downmix, resampling and seeking into later chunks, without a microphone.
    for second in 0..<87 {
        let frame = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:32_000)!
        frame.frameLength = 32_000
        let samples = frame.floatChannelData!
        let volume = Float(0.08 * Double(1+second/42))
        for i in 0..<32_000 {
            let value = volume * Float(sin(2 * .pi * Double(i)/64))
            samples[0][i] = value
            samples[1][i] = value
        }
        try writer.write(from:frame)
    }
}

private func checkMeetingChunks(_ source:MeetingSource) async throws {
    let audio = try await MeetingAudio.load(source)
    precondition(audio.intervals.count == 3)
    var previous:Float = 0
    for slice in audio.intervals {
        guard let buffer = try await audio.decode(slice) else { preconditionFailure("Missing decoded audio") }
        precondition(buffer.format.sampleRate == 16_000 && buffer.format.channelCount == 1)
        let length = Int(buffer.frameLength)
        precondition(abs(length-Int((slice.readEnd-slice.readStart)*16_000)) <= 100 && length <= 16_000*44)
        let samples = buffer.floatChannelData![0]
        let peak = (32_000..<40_000).reduce(Float(0)) { max($0,abs(samples[$1])) }
        precondition(peak > previous+0.02,"Chunk was empty or repeated a previous time range")
        previous = peak
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        _ = try await audio.decode(audio.intervals[0])
    }
    do { try await cancelled.value; preconditionFailure("Cancelled decode continued") } catch is CancellationError {}
}

func checkMeetingTools(in scratch: URL) throws {
    let root = scratch.appendingPathComponent("MeetingChecks-" + UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:root) }
    let fixture = root.appendingPathComponent("立体声片段.caf")
    try syntheticMeetingTone(at:fixture)
    let source = try MeetingSource(fixture)
    let complete = DispatchSemaphore(value:0)
    var failure: Error?
    Task.detached {
        defer { complete.signal() }
        do { try await checkMeetingChunks(source) }
        catch { failure = error }
    }
    precondition(complete.wait(timeout:.now()+18) == .success,"Audio decode timed out")
    if let failure { throw failure }

    let slices = try MeetingInterval.slices(duration:110)
    precondition(slices.count == 3 && slices.last?.to == 110 && slices[1].readStart == 41)
    precondition(slices[0].owns(timestamp:41.8,duration:0.2) && !slices[1].owns(timestamp:0.8,duration:0.2))
    precondition(!slices[0].owns(timestamp:41.9,duration:0.4) && slices[1].owns(timestamp:0.9,duration:0.4))
    precondition((try? MeetingInterval.slices(duration:.nan)) == nil && (try? MeetingInterval.slices(duration:0)) == nil)
    precondition(MeetingNotes.clock(3661.9) == "01:01:01")
    let request = MeetingSpeech.localRequest()
    precondition(request.requiresOnDeviceRecognition && !request.shouldReportPartialResults)
    let meeting = MeetingCenter(folder:root)
    meeting.load(fixture)
    precondition(meeting.source == source && !meeting.busy && meeting.prepareToTerminate())
    let transcript = "[00:00:03] 决定周五上线。小李负责更新清单。\n[00:00:46] 小李负责更新清单。\n[00:01:28] Please confirm the deadline."
    meeting.text = transcript
    let notes = MeetingNotes(meeting.text)
    precondition(meeting.edited && notes.summary.first == "决定周五上线。")
    precondition(notes.todos == ["小李负责更新清单。","Please confirm the deadline."])
    meeting.toggleTask(notes.todos[0])
    precondition(notes.markdown(completed:meeting.completed).contains("- [x] 小李负责更新清单。"))
    meeting.toggleTask(notes.todos[0])
    precondition(meeting.completed.isEmpty)
    let file = root.appendingPathComponent("纪要.md")
    let md = notes.document(transcript:transcript)
    try MeetingNotes.save(md,at:file)
    precondition(md.contains("- [ ] 小李负责更新清单。") && md.contains(transcript))
    do { try MeetingNotes.save("replacement",at:file); preconditionFailure("Overwritten minutes") } catch {}
    let readback = try String(contentsOf:file,encoding:.utf8)
    precondition(readback == md)
    let moved = root.appendingPathComponent("已移动.caf")
    try FileManager.default.moveItem(at:fixture,to:moved)
    try Data([1,2,3]).write(to:fixture,options:.withoutOverwriting)
    do { try source.validate(); preconditionFailure("Accepted a replacement") } catch {}
    precondition((try? MeetingSource(URL(string:"https://example.invalid/sample.mov")!)) == nil)

    let text = "研发 C++ 与 5% #1 &target=not-a-query"
    let value = try SelectionSnapshot(text)
    let query = URLComponents(url:value.searchURL!,resolvingAgainstBaseURL:false)!.queryItems!
    precondition(query.count == 1 && query[0].name == "q" && query[0].value == text)
    let long = try SelectionSnapshot(String(repeating:"x",count:513))
    precondition(long.searchURL == nil)
    precondition((try? SelectionSnapshot("  \n")) == nil && (try? SelectionSnapshot(String(repeating:"文",count:30_000))) == nil)
    precondition(!SelectionSnapshot.readable(role:"AXTextField",subrole:"AXSecureTextField",protected:false))
    precondition(!SelectionSnapshot.readable(role:"AXTextArea",subrole:nil,protected:true))
    precondition(SelectionAction.explain.writing == .explain && SelectionAction.copy.writing == nil)
    let screen = CGRect(x:-1920,y:220,width:1340,height:750)
    for point in [screen.origin,CGPoint(x:screen.maxX,y:screen.maxY)] {
        let frame = SelectionSnapshot.frame(anchor:CGRect(origin:point,size:CGSize(width:2,height:2)),within:screen,size:CGSize(width:475,height:96))
        precondition(screen.contains(frame))
    }
    print("PASS: meeting 87s stereo audio → three 16kHz slices, local-only Speech request, cancellation, identity and timestamped notes, secure selection guard and query encoding")
}
