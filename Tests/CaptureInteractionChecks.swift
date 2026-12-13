import AppKit
import SwiftUI
import Carbon

private func descendants(of view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { descendants(of: $0) }
}

private func key(_ code: Int, in window: NSWindow, text: String = "", modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                     windowNumber: window.windowNumber, context: nil, characters: text,
                     charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))!
}

func checkCaptureInteractions(_ workbench: Workbench) throws {
    precondition(workbench.board.name != NSPasteboard.general.name, "This test requires a private pasteboard")
    let width = 360, height = 200
    let pixels = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    pixels.setFillColor(CGColor(gray: 1, alpha: 1))
    pixels.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSBitmapImageRep(cgImage: pixels.makeImage()!).representation(using: .png, properties: [:])!
    let annotation = AnnotationModel()
    precondition(annotation.load(data))
    // Use a known contrasting colour for the pixel bounds assertion below.
    annotation.color = .red
    annotation.tool = .text
    let window = NSWindow(contentRect: NSRect(x: -1800, y: -1600, width: 600, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
    var copiedBack = false
    let host = NSHostingView(rootView:AnnotationPanel(model:annotation,capture:{},
        onCopy:{ copiedBack = true },board:workbench.board))
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    guard let canvas = descendants(of: host).first(where: { $0.identifier?.rawValue == "annotation-canvas" }) else {
        preconditionFailure("Annotation canvas missing")
    }
    let box = canvas.bounds.insetBy(dx: 12, dy: 12)
    let scale = min(box.width / CGFloat(width), box.height / CGFloat(height))
    let location = NSPoint(x: canvas.bounds.midX + scale * CGFloat(width / 2 - 1),
                           y: canvas.bounds.midY - scale * CGFloat(height / 2 - 1))
    let click = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(location, to: nil),
                                   modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    canvas.mouseDown(with: click)
    let field = canvas.subviews.compactMap { $0 as? NSTextField }.first!
    precondition(canvas.bounds.contains(field.frame))
    guard let editor = field.currentEditor() as? NSTextView else { preconditionFailure("No field editor") }
    let insertion = NSRange(location:NSNotFound,length:0)
    editor.insertText("未按回车的",replacementRange:insertion)
    editor.setMarkedText("zhongwen",selectedRange:NSRange(location:0,length:8),replacementRange:insertion)
    precondition(editor.hasMarkedText())
    let newline = #selector(NSResponder.insertNewline(_:))
    precondition(field.delegate?.control?(field,textView:editor,doCommandBy:newline) == false && annotation.marks.isEmpty,
                 "候选词确认的回车应交给输入法")
    editor.setMarkedText("中文",selectedRange:NSRange(location:2,length:0),replacementRange:insertion)
    precondition(editor.hasMarkedText())
    precondition(NSApp.sendAction(#selector(NSText.copy(_:)),to:canvas,from:nil) && annotation.isExporting)
    let exportDeadline = Date().addingTimeInterval(10)
    while annotation.isExporting && Date() < exportDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(copiedBack,"从真实标注画布导出组合文本并返回")
    precondition(annotation.marks.last?.text == "未按回车的中文")
    let bitmap = NSBitmapImageRep(data: workbench.board.data(forType: .png)!)!
    precondition(bitmap.pixelsWide == width && bitmap.pixelsHigh == height)
    // Its anchor is one pixel from the corner. The exported label must fit on the page.
    var colored = 0
    var minX = width, maxX = 0, minY = height, maxY = 0
    for y in 0..<height {
        for x in 0..<width {
            let pixel = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            if pixel.redComponent - pixel.greenComponent > 0.2 {
                colored += 1
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
    }
    precondition(colored > 300, "Edge label clipped on export")
    var whiteInk = 0
    for y in (minY + 3)..<(maxY - 3) {
        for x in (minX + 3)..<(maxX - 3) {
            let pixel = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            if pixel.greenComponent > 0.85 { whiteInk += 1 }
        }
    }
    precondition(whiteInk > 10, "Text missing from the label")
    annotation.undo()
    precondition(annotation.marks.isEmpty && annotation.hasUnexportedChanges)
    annotation.redo()
    precondition(annotation.marks.count == 1 && !annotation.hasUnexportedChanges)
    // Commit a real field editor's composed candidate with Enter; Undo removes precisely this mark.
    canvas.mouseDown(with:click)
    let secondField = canvas.subviews.compactMap { $0 as? NSTextField }.first!
    let secondEditor = secondField.currentEditor() as! NSTextView
    secondEditor.setMarkedText("jiancha",selectedRange:NSRange(location:6,length:0),replacementRange:insertion)
    secondEditor.insertText("检查",replacementRange:insertion)
    precondition(!secondEditor.hasMarkedText())
    precondition(secondField.delegate?.control?(secondField,textView:secondEditor,doCommandBy:newline) == true)
    precondition(annotation.marks.count == 2 && annotation.marks.last?.text == "检查")
    annotation.undo()
    precondition(annotation.marks.count == 1 && !annotation.hasUnexportedChanges)
    canvas.keyDown(with:key(kVK_ANSI_A,in:window,text:"a"))
    precondition(annotation.tool == .arrow)
    window.orderOut(nil)

    try checkLargeAnnotationOutput(board:workbench.board)
    try checkScreenshotWorkflow(workbench, source: data)

    let wasRecording = workbench.recording, wasPasting = workbench.autoPaste
    let prior = workbench.history
    defer { workbench.recording = wasRecording; workbench.autoPaste = wasPasting; workbench.history = prior }
    workbench.autoPaste = false
    workbench.recording = true
    workbench.history = History()
    workbench.history.add("sample previous")
    workbench.board.clearContents()
    workbench.board.setString("sample newest", forType: .string)
    let picker = ClipboardPicker(model: workbench)
    picker.present(returnTo: NSRunningApplication.current)
    guard let panel = NSApp.windows.first(where: { $0.title == "剪贴板历史" && $0.isVisible }),
          let content = panel.contentView,
          let table = descendants(of: content).compactMap({ $0 as? NSTableView }).first,
          let search = descendants(of: content).compactMap({ $0 as? NSSearchField }).first else {
        preconditionFailure("Picker did not open")
    }
    precondition(table.numberOfRows == 2 && workbench.history.entries.first == "sample newest")
    panel.makeFirstResponder(table)
    panel.sendEvent(key(kVK_ANSI_P, in: panel, text: "p"))
    precondition(search.stringValue == "p", "Typing after selecting a table row must reach search")
    panel.sendEvent(key(kVK_DownArrow, in: panel))
    panel.sendEvent(key(kVK_Return, in: panel, modifiers: [.shift]))
    precondition(workbench.board.string(forType: .string) == "sample previous" && !panel.isVisible)
    picker.present(returnTo: NSRunningApplication.current)
    panel.sendEvent(key(kVK_Escape, in: panel))
    precondition(!panel.isVisible)
}
