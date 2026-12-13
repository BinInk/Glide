import AppKit
import Carbon

func checkCaptureTargets() {
    let screen = CGRect(x:0,y:0,width:1000,height:700)
    func row(_ id:Int, _ rect:CGRect, pid:Int = 41, name:String = "Demo",
             layer:Int = 0, alpha:Double = 1, shown:Bool = true) -> [String:Any] {
        [kCGWindowNumber as String:id, kCGWindowOwnerPID as String:pid,
         kCGWindowBounds as String:rect.dictionaryRepresentation, kCGWindowOwnerName as String:name,
         kCGWindowLayer as String:layer, kCGWindowAlpha as String:alpha,kCGWindowIsOnscreen as String:shown]
    }
    let first = CGRect(x:300,y:170,width:400,height:300)
    let second = CGRect(x:80,y:100,width:600,height:460)
    let candidates = CaptureWindow.candidates([
        row(1,screen,pid:22),row(2,screen,name:"Dock"),row(3,screen,layer:18),
        row(4,screen,alpha:0.001),row(5,screen,shown:false),row(6,CGRect(x:2,y:1,width:5,height:3)),
        row(7,first),row(8,second)
    ],excluding:22)
    precondition(candidates.map(\.id) == [7,8])
    let targets = CaptureTarget.targets(candidates,display:screen,size:screen.size)
    precondition(targets[0].rect == CGRect(x:300,y:230,width:400,height:300))
    precondition(CaptureTarget.at(CGPoint(x:500,y:300),in:screen,targets:targets)?.window?.id == 7)
    precondition(CaptureTarget.at(CGPoint(x:180,y:300),in:screen,targets:targets)?.window?.id == 8)
    precondition(CaptureTarget.at(CGPoint(x:800,y:35),in:screen,targets:targets) == CaptureTarget(rect:screen,window:nil))
    precondition(CaptureTarget.at(CGPoint(x:-1,y:320),in:screen,targets:targets) == nil)
    let left = CGRect(x:-1800,y:-100,width:1800,height:900)
    let across = CaptureWindow(id:13,pid:41,bounds:CGRect(x:-320,y:80,width:600,height:310))
    let local = across.localRect(display:left,size:CGSize(width:900,height:450))!
    precondition(ScreenRegion.quartzRect(local,localSize:CGSize(width:900,height:450),display:left) == across.bounds.intersection(left))
    precondition(across.localRect(display:screen,size:screen.size) == CGRect(x:0,y:310,width:280,height:310))
    precondition(!across.matches(across.bounds.offsetBy(dx:0,dy:4)))
    print("PASS: frontmost visible window, filtered overlays, desktop fallback, clipped negative-origin displays and scale conversion")

    let avoid = CGRect(x:247,y:588,width:506,height:64)
    for target in [CGRect(x:150,y:64,width:700,height:500),screen,
                   CGRect(x:308,y:560,width:450,height:140)] {
        let label = RegionCanvas.badgeFrame(size:CGSize(width:120,height:14),selection:target,bounds:screen,bar:avoid)
        precondition(!label.intersects(avoid) && screen.contains(label))
        if target != screen { precondition(!target.intersects(label)) }
    }
    let panel = NSPanel(contentRect:screen.offsetBy(dx:-3500,dy:-1700),styleMask:.borderless,backing:.buffered,defer:false)
    let canvas = RegionCanvas(frame:screen)
    canvas.quick = true
    canvas.targets = targets
    canvas.installModes()
    panel.contentView = canvas
    var results = [(CGRect?,CGWindowID?)]()
    canvas.ended = { rect,window in results.append((rect,window?.id)) }
    func mouse(_ type:NSEvent.EventType, _ x:Int, _ y:Int) {
        let event = NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,
                                       context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .mouseMoved: canvas.mouseMoved(with:event)
        case .leftMouseDown: canvas.mouseDown(with:event)
        case .leftMouseDragged: canvas.mouseDragged(with:event)
        case .leftMouseUp: canvas.mouseUp(with:event)
        default: preconditionFailure()
        }
    }
    func key(_ code:Int) {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,
                                 context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:UInt16(code))!
        canvas.keyDown(with:e)
    }
    mouse(.mouseMoved,320,320)
    precondition(canvas.hover == targets[0] && results.isEmpty)
    mouse(.mouseMoved,120,300)
    precondition(canvas.hover == targets[1] && results.isEmpty)
    mouse(.leftMouseDown,320,320)
    mouse(.leftMouseUp,322,319)
    precondition(results.count == 1 && results[0].0 == targets[0].rect && results[0].1 == 7)
    mouse(.mouseMoved,886,345)
    precondition(canvas.hover?.rect == screen)
    mouse(.leftMouseDown,886,345)
    mouse(.leftMouseUp,886,345)
    precondition(results.count == 2 && results[1].0 == screen && results[1].1 == nil)
    mouse(.leftMouseDown,600,460)
    mouse(.leftMouseDragged,240,130)
    mouse(.leftMouseUp,240,130)
    precondition(results.count == 3 && results[2].0 == CGRect(x:240,y:130,width:360,height:330) && results[2].1 == nil)
    mouse(.leftMouseDown,880,120)
    mouse(.leftMouseDragged,600,330)
    mouse(.leftMouseUp,880,120)
    precondition(results.count == 3 && canvas.region == nil,"A cancelled drag must never expand to a screen")
    mouse(.mouseMoved,180,300)
    key(kVK_Return)
    precondition(results.count == 4 && results.last?.1 == 8)
    for mode in [QuickCaptureMode.scrolling,.recording] {
        canvas.updateMode(mode)
        mouse(.mouseMoved,320,320)
        mouse(.leftMouseDown,320,320)
        mouse(.leftMouseUp,320,320)
        precondition(canvas.hover == nil && results.count == 4)
    }
    canvas.updateMode(.screenshot)
    key(kVK_Escape)
    precondition(results.count == 5 && results.last?.0 == nil)
    canvas.quick = false
    mouse(.leftMouseDown,180,300)
    mouse(.leftMouseUp,450,420)
    precondition(results.count == 5)
    key(kVK_RightArrow); key(kVK_Return)
    precondition(results.count == 6 && results.last?.0 == CGRect(x:181,y:300,width:270,height:120))
    panel.orderOut(nil)
    print("PASS: native picker hover, click jitter, single-window click, blank-screen click, reverse drag, collapsed drag, Enter/Esc and mode isolation")
}
