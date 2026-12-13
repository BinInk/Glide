import AppKit
import Security

/// A mounted copy must not open the history store or claim global hotkeys.
enum GlideLaunch {
    static let installed = URL(fileURLWithPath:"/Applications/Glide.app",isDirectory:true)

    static func isInstaller(_ url: URL, readOnly: Bool) -> Bool {
        readOnly && url.standardizedFileURL.path.hasPrefix("/Volumes/")
    }

    private static func matchesIdentity(_ url: URL) -> Bool {
        var me: SecCode?, ownCode: SecStaticCode?, expected: SecRequirement?, candidate: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &ownCode) == errSecSuccess, let ownCode,
              SecCodeCopyDesignatedRequirement(ownCode, [], &expected) == errSecSuccess, let expected,
              SecStaticCodeCreateWithPath(url as CFURL, [], &candidate) == errSecSuccess, let candidate else { return false }
        return SecStaticCodeCheckValidity(candidate,[],expected) == errSecSuccess
    }

    static func shouldLaunch() -> Bool {
        let url = Bundle.main.bundleURL
        let current = NSRunningApplication.current
        let readOnly = (try? url.resourceValues(forKeys:[.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        let disk = isInstaller(url,readOnly:readOnly)
        if !disk, let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{ app in
               guard app.processIdentifier != current.processIdentifier, !app.isTerminated,
                     app.isFinishedLaunching || app.processIdentifier < current.processIdentifier,
                     let path = app.bundleURL else { return false }
               // When opened from a mounted installer, its launcher can still be
               // waiting for this installed instance to finish launching.
               let readOnly = (try? path.resourceValues(forKeys:[.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
               return !isInstaller(path,readOnly:readOnly) && matchesIdentity(path)
           }) {
            other.unhide()
            other.activate(options:[])
            return false
        }
        guard disk else { return true }
        let installedVersion = Bundle(url:installed)?.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        let thisVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        if let installedVersion, let thisVersion,
           installedVersion.compare(thisVersion,options:.numeric) != .orderedAscending,
           matchesIdentity(installed) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            // Launch Services can otherwise resolve the request back to the
            // current (mounted) process because both copies have the same ID.
            let live = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            config.createsNewApplicationInstance = !live.contains { !$0.isTerminated && $0.bundleURL?.path == installed.path }
            var completed = false
            var opened = false
            NSWorkspace.shared.openApplication(at:installed,configuration:config) { application,_ in
                DispatchQueue.main.async { opened = application?.bundleURL?.path == installed.path; completed = true }
            }
            let end = Date().addingTimeInterval(5)
            while !completed && Date() < end { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
            if opened { return false }
        }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "请从「应用程序」打开 Glide"
        alert.informativeText = "把安装盘里的 Glide 拖到 Applications 文件夹，更新时选择替换。这样可以沿用同一个应用的权限和快捷键。"
        alert.addButton(withTitle:"知道了")
        alert.runModal()
        return false
    }
}
