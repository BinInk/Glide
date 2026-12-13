import AppKit
import AVFoundation

/// Check live grants for each operation. Persist only whether the user has
/// already asked macOS to show its initial prompt, never the grant itself.
enum CaptureAccess {
    static func openPane(_ pane: String) {
        guard let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+pane) else { return }
        NSWorkspace.shared.open(url)
    }
    static func configure(check: () -> Bool, request: () -> Bool, showSettings: () -> Void,
                          preferences: UserDefaults, key: String) {
        if check() { return }
        guard !preferences.bool(forKey:key) else { showSettings(); return }
        preferences.set(true,forKey:key)
        _ = request()
    }

    static func microphone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for:.audio)
        default: return false
        }
    }
}
