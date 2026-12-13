import AppKit

func checkCaptureToolbar(_ scratch:URL) throws {
    let name = "Glide.Toolbar.Checks."+UUID().uuidString
    let preferences = UserDefaults(suiteName:name)!
    let board = NSPasteboard.withUniqueName()
    defer { preferences.removePersistentDomain(forName:name); board.releaseGlobally() }
    let recorder = ScreenRecorder(draftFolder:scratch.appendingPathComponent("quiet-drafts"))
    let bench = Workbench(board:board,preferences:preferences,recorder:recorder)
    bench.show = { [weak bench] in bench?.page = $0 }
    var prompts = 0
    bench.screenAccessCheck = { false }
    bench.screenAccessRequest = { prompts += 1; return false }
    for _ in 0..<3 {
        bench.capture(.annotate)
        bench.continuePendingCapture()
        precondition(bench.captureNeedsPermission && bench.pendingCapture != nil)
        bench.shots.scroller.begin(bench)
        precondition(bench.captureNeedsPermission && bench.pendingCapture == nil && !bench.busy)
        recorder.start()
        precondition(recorder.needsPermission && recorder.phase == .idle)
    }
    precondition(prompts == 0)
    recorder.openPermissions()
    precondition(prompts == 1 && bench.captureNeedsPermission)
    var panes = 0
    CaptureAccess.configure(check:{false},request:bench.screenAccessRequest,showSettings:{panes += 1},
                            preferences:preferences,key:"didRequestGlideScreenAccess")
    CaptureAccess.configure(check:{true},request:bench.screenAccessRequest,showSettings:{panes += 1},
                            preferences:preferences,key:"didRequestGlideScreenAccess")
    precondition(prompts == 1 && panes == 1)
    bench.capture(.copy)
    let image = AnnotationPractice.image()!
    board.clearContents()
    board.setData(image,forType:.png)
    bench.annotateClipboardImage()
    precondition(bench.annotation.image != nil && !bench.captureNeedsPermission && bench.pendingCapture == nil)
    precondition(prompts == 1 && !bench.recording && board.data(forType:.png) == image)
    bench.screenAccessCheck = { true }
    recorder.refreshPermissionNotice()
    precondition(!recorder.needsPermission)
    print("PASS: no system prompts on repeat capture, scroll or record, one explicit grant action, clipboard annotation without recording")
    let model = bench.annotation
    model.chooseColor(.blue)
    model.chooseTool(.pen)
    model.chooseWeight(.heavy)
    model.chooseTool(.text)
    precondition(model.styleWeight == .regular)
    model.chooseWeight(.fine)
    model.chooseTool(.mosaic)
    model.chooseWeight(.bold)
    model.chooseColor(.red)
    precondition(model.color == .blue)
    let restored = AnnotationModel(preferences:preferences)
    precondition(restored.styleWeight == .bold)
    restored.chooseTool(.arrow)
    precondition(restored.styleWeight == .heavy)
    restored.stepWeight(-1)
    precondition(restored.styleWeight == .bold)
    restored.chooseTool(.number)
    precondition(restored.styleWeight == .fine)
    let arrow = ImageMark(tool:.arrow,color:.red,start:CGPoint(x:70,y:40),end:CGPoint(x:210,y:140),width:7)
    model.add(arrow)
    model.chooseTool(.select)
    model.selectionUnit = 2
    model.selected = arrow.id
    precondition(model.styleWeight == .regular && model.styleColor == .red)
    let before = try model.png()
    model.chooseWeight(.heavy)
    let wide = try model.png()
    precondition(before != wide && model.marks[0].width == 20)
    model.chooseColor(.white)
    precondition(model.marks[0].color == .white && model.marks[0].end == arrow.end && model.marks[0].start == arrow.start)
    model.undo(); model.undo()
    precondition(model.marks[0] == arrow)
    model.redo(); model.redo()
    precondition(model.marks[0].width == 20 && model.marks[0].color == .white)
    let url = scratch.appendingPathComponent("new-styles.glide")
    try model.writeProject(to:url)
    let imported = AnnotationModel()
    try imported.readProject(at:url)
    precondition(imported.marks == model.marks)
    precondition(MarkColor.allCases.count == 6 && MarkWeight.allCases.count == 4)
    print("PASS: four line weights, label and mosaic sizes remembered, selected-only styling, undo, redo, rendered pixels, project round trip")
    var background = ScrollFocus(target:20,front:10,trusted:true)
    precondition(background.manual && background.permits(10) && !background.permits(30))
    precondition(background.permits(20) && !background.permits(10))
    var automatic = ScrollFocus(target:20,front:20,trusted:true)
    precondition(!automatic.manual && !automatic.permits(10))
    precondition(ScrollFocus(target:20,front:20,trusted:false).manual)
    print("PASS: manual focus transfer limited to selected window, no automatic scrolling of background apps")
    var manual = ScrollSampling(lastChange:0)
    precondition(!manual.expired(now:8) && !manual.expired(now:89))
    manual.lastChange = 85
    precondition(!manual.expired(now:91) && manual.expired(now:175))
    precondition(QuickCaptureMode.keyMode("1") == .screenshot && QuickCaptureMode.keyMode("2") == .scrolling)
    precondition(QuickCaptureMode.keyMode("3") == .recording && QuickCaptureMode.keyMode("4") == nil)
    let disk = URL(fileURLWithPath:"/Volumes/Glide/Glide.app")
    precondition(GlideLaunch.isInstaller(disk,readOnly:true))
    precondition(!GlideLaunch.isInstaller(disk,readOnly:false))
    precondition(!GlideLaunch.isInstaller(GlideLaunch.installed,readOnly:true))
    print("PASS: manual scrolling tolerates pauses, inactivity timeout, mode shortcuts and installer launch guard")
}
