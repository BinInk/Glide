import AppKit

let app = NSApplication.shared
guard GlideLaunch.shouldLaunch() else { exit(0) }
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
