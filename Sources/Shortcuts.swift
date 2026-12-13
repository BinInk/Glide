import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

enum ShortcutAction: UInt32, CaseIterable, Identifiable {
    case history = 1, screenshot, ocr, search, shelf, selectionBar, upload, jot
    var id: Self { self }
    var name: String {
        switch self {
        case .history: return "剪贴板快选"
        case .screenshot: return "区域截图"
        case .ocr: return "屏幕取词"
        case .search: return "搜索工具"
        case .shelf: return "浮动暂存架"
        case .selectionBar: return "划词工具栏"
        case .upload: return "上传助手"
        case .jot: return "随手记"
        }
    }
    var original: KeyChord {
        let code: Int
        switch self {
        case .history: code = kVK_ANSI_V
        case .screenshot: code = kVK_ANSI_S
        case .ocr: code = kVK_ANSI_O
        case .search: code = kVK_Space
        case .shelf: code = kVK_ANSI_J
        case .selectionBar: code = kVK_ANSI_D
        case .upload: code = kVK_ANSI_U
        case .jot: code = kVK_ANSI_N
        }
        return KeyChord(code: UInt32(code), mods: UInt32(controlKey | optionKey))
    }
}

struct KeyChord: Codable, Equatable {
    let code: UInt32
    let mods: UInt32
    static let labels: [UInt32: String] = [
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",
        13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",
        24:"=",25:"9",26:"7",27:"−",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",
        35:"P",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",
        47:".",49:"空格",50:"`",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",
        103:"F11",105:"F13",106:"F16",107:"F14",109:"F10",111:"F12",113:"F15",118:"F4",120:"F2",122:"F1"
    ]
    var title: String {
        let symbols = [(controlKey,"⌃"),(optionKey,"⌥"),(shiftKey,"⇧"),(cmdKey,"⌘")]
        return symbols.filter { mods & UInt32($0.0) != 0 }.map { $0.1 }.joined() + (Self.labels[code] ?? "?")
    }
    var valid: Bool {
        guard let label = Self.labels[code] else { return false }
        let allowed = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        return (mods & ~allowed) == 0 && (mods & UInt32(controlKey | optionKey | cmdKey) != 0 || (label.count > 1 && label.hasPrefix("F")))
    }
    init(code: UInt32, mods: UInt32) { self.code = code; self.mods = mods }
    init(_ event: NSEvent) {
        var value: UInt32 = 0
        for (flag, mask) in [(NSEvent.ModifierFlags.control,controlKey),(.option,optionKey),(.shift,shiftKey),(.command,cmdKey)] where event.modifierFlags.contains(flag) {
            value |= UInt32(mask)
        }
        self.init(code: UInt32(event.keyCode), mods: value)
    }
    var isSystemShortcut: Bool {
        var values: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&values) == noErr, let rows = values?.takeRetainedValue() as? [[String: Any]] else { return false }
        return rows.contains { row in
            (row["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue == true &&
            (row["kHISymbolicHotKeyCode"] as? NSNumber)?.uint32Value == code &&
            (row["kHISymbolicHotKeyModifiers"] as? NSNumber)?.uint32Value == mods
        }
    }
}

enum ShortcutScheme: String, CaseIterable, Identifiable {
    case standard = "Glide 默认", mnemonic = "截图数字键"
    var id: Self { self }
    func key(for action: ShortcutAction) -> KeyChord {
        if self == .mnemonic && action == .screenshot {
            return KeyChord(code: UInt32(kVK_ANSI_4), mods: UInt32(optionKey | shiftKey))
        }
        if self == .mnemonic && action == .ocr {
            return KeyChord(code: UInt32(kVK_ANSI_5), mods: UInt32(optionKey | shiftKey))
        }
        return action.original
    }
}

final class ShortcutSettings: ObservableObject {
    private let prefs: UserDefaults
    @Published private(set) var keys: [ShortcutAction: KeyChord] = [:]
    @Published private(set) var editing: ShortcutAction?
    @Published private(set) var issue = ""
    @Published private(set) var unavailable = [ShortcutAction]()
    @Published var previewScheme = ShortcutScheme.standard
    @Published private(set) var pausedApps: [String: Set<UInt32>]
    private var foregroundID: String?
    private var suspended: Set<UInt32> { foregroundID.flatMap { pausedApps[$0] } ?? [] }
    private var refs: [ShortcutAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var monitor: Any?
    private var invoke: ((ShortcutAction) -> Void)?
    var updated: () -> Void = {}
    init(preferences: UserDefaults) {
        prefs = preferences
        pausedApps = preferences.data(forKey: "shortcutPausedApps").flatMap { try? JSONDecoder().decode([String: Set<UInt32>].self, from: $0) } ?? [:]
        let saved = prefs.data(forKey: "globalKeys").flatMap { try? JSONDecoder().decode([String: KeyChord].self, from: $0) } ?? [:]
        for action in ShortcutAction.allCases {
            let chord = saved[String(action.rawValue)]
            keys[action] = chord?.valid == true ? chord : action.original
        }
    }
    func title(_ action: ShortcutAction) -> String { keys[action]?.title ?? action.original.title }
    func install(_ target: @escaping (ShortcutAction) -> Void) {
        invoke = target
        if handler != nil { retryUnavailable(); return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x4D4B4954, let action = ShortcutAction(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<ShortcutSettings>.fromOpaque(info).takeUnretainedValue().invoke?(action)
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        retryUnavailable()
    }
    private func register(_ action: ShortcutAction, _ chord: KeyChord) -> Bool {
        guard handler != nil, !chord.isSystemShortcut else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4D4B4954, id: action.rawValue)
        guard RegisterEventHotKey(chord.code, chord.mods, id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref) == noErr, let ref else { return false }
        refs[action] = ref
        return true
    }
    private func releaseKeys() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
    }
    func retryUnavailable() {
        guard invoke != nil, editing == nil, refs.count < ShortcutAction.allCases.count else { return }
        unavailable = ShortcutAction.allCases.filter { action in
            !suspended.contains(action.rawValue) && refs[action] == nil && !register(action, keys[action] ?? action.original)
        }
        updated()
    }
    func foregroundChanged(_ identifier: String?) {
        foregroundID = identifier
        for action in ShortcutAction.allCases where suspended.contains(action.rawValue) {
            if let ref = refs.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
        }
        retryUnavailable()
    }
    func setPause(app: String, action: ShortcutAction, enabled: Bool) {
        var actions = pausedApps[app] ?? []
        if enabled { actions.insert(action.rawValue) } else { actions.remove(action.rawValue) }
        pausedApps[app] = actions.isEmpty ? nil : actions
        prefs.set(try? JSONEncoder().encode(pausedApps), forKey: "shortcutPausedApps")
        foregroundChanged(foregroundID)
    }
    func chooseAppToPause() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "暂停此应用中的截图快捷键"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        setPause(app: id, action: .screenshot, enabled: true)
    }
    private func systemConflict(_ chord: KeyChord) -> String {
        let category: String
        switch (chord.code, chord.mods) {
        case (UInt32(kVK_Space), UInt32(controlKey)), (UInt32(kVK_Space), UInt32(controlKey | optionKey)): category = "输入法切换"
        case (UInt32(kVK_ANSI_3)...UInt32(kVK_ANSI_4), _) where chord.mods & UInt32(cmdKey | shiftKey) == UInt32(cmdKey | shiftKey): category = "截屏"
        case (UInt32(kVK_ANSI_5), _) where chord.mods & UInt32(cmdKey | shiftKey) == UInt32(cmdKey | shiftKey): category = "截屏"
        default: category = "键盘快捷键"
        }
        return "\(chord.title) 与已启用的系统快捷键冲突。可更换组合，或在系统设置 → 键盘 → 键盘快捷键中检查“\(category)”。"
    }
    @discardableResult func applyPreview() -> Bool {
        apply(planned: Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, previewScheme.key(for: $0)) }))
    }
    @discardableResult func apply(planned: [ShortcutAction: KeyChord]) -> Bool {
        guard planned.count == ShortcutAction.allCases.count, planned.values.allSatisfy(\.valid) else { issue = "快捷键方案不完整。"; return false }
        stopListening()
        var additions: [ShortcutAction: EventHotKeyRef] = [:]
        for action in ShortcutAction.allCases {
            let chord = planned[action]!
            if keys[action] == chord && refs[action] != nil { continue }
            if chord.isSystemShortcut {
                additions.values.forEach { UnregisterEventHotKey($0) }
                issue = systemConflict(chord)
                return false
            }
            guard invoke != nil && !suspended.contains(action.rawValue) else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4D4B4954, id: action.rawValue)
            guard RegisterEventHotKey(chord.code, chord.mods, id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref) == noErr, let ref else {
                additions.values.forEach { UnregisterEventHotKey($0) }
                issue = "\(chord.title) 未能注册。原组合已保留，可单独修改冲突项再应用。"
                return false
            }
            additions[action] = ref
        }
        for (action, ref) in additions {
            if let old = refs.updateValue(ref, forKey: action) { UnregisterEventHotKey(old) }
        }
        keys = planned
        saveKeys()
        unavailable.removeAll()
        issue = ""
        updated()
        return true
    }
    private func saveKeys() {
        let data = Dictionary(uniqueKeysWithValues: keys.map { (String($0.key.rawValue), $0.value) })
        prefs.set(try? JSONEncoder().encode(data), forKey: "globalKeys")
    }
    func listen(for action: ShortcutAction) {
        stopListening()
        issue = ""
        editing = action
        releaseKeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == UInt16(kVK_Escape) { stopListening(); return nil }
            assign(KeyChord(event), to: action)
            return nil
        }
    }
    @discardableResult func assign(_ chord: KeyChord, to action: ShortcutAction) -> Bool {
        stopListening()
        guard chord.valid else { issue = "请按住 ⌃、⌥ 或 ⌘ 再按一个键，也可以使用功能键。"; return false }
        if let conflict = keys.first(where: { $0.key != action && $0.value == chord }) {
            issue = "这个组合已用于“\(conflict.key.name)”。请修改该项或选用其他组合。"; return false
        }
        guard !chord.isSystemShortcut else { issue = systemConflict(chord); return false }
        let oldRef = refs[action]
        if invoke != nil && !suspended.contains(action.rawValue) && (oldRef == nil || keys[action] != chord) {
            // Keep the last working binding until the OS grants its replacement.
            guard register(action, chord) else {
                issue = "\(chord.title) 注册失败，已保留原设置。"
                return false
            }
            if let oldRef { UnregisterEventHotKey(oldRef) }
        }
        keys[action] = chord
        saveKeys()
        unavailable.removeAll { $0 == action }
        issue = ""
        updated()
        return true
    }
    func stopListening() {
        guard editing != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        editing = nil
        retryUnavailable()
    }
    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        releaseKeys()
        if let handler { RemoveEventHandler(handler) }
    }
}
