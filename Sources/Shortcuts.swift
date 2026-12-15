import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

enum ShortcutAction: UInt32, CaseIterable, Identifiable {
    // Persisted raw IDs 1…8 are shared with older builds and exported preferences.
    case screenshot = 2, history = 1, tasks = 9, jot = 8, ocr = 3, shelf = 5
    case writing = 10, search = 4, selectionBar = 6, upload = 7
    static let core: Set<Self> = [.screenshot, .history, .tasks]
    static let legacy: Set<Self> = Set(allCases.filter { $0.rawValue <= 8 })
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
        case .tasks: return "待办清单"
        case .writing: return "AI 写作"
        }
    }
    var original: KeyChord {
        let letter: Int
        switch self {
        case .screenshot: letter = kVK_ANSI_X
        case .history: letter = kVK_ANSI_V
        case .tasks: letter = kVK_ANSI_L
        case .jot: letter = kVK_ANSI_N
        case .ocr: letter = kVK_ANSI_O
        case .shelf: letter = kVK_ANSI_J
        case .writing: letter = kVK_ANSI_A
        case .search: letter = kVK_ANSI_K
        case .selectionBar: letter = kVK_ANSI_D
        case .upload: letter = kVK_ANSI_U
        }
        return KeyChord(code:UInt32(letter),mods:UInt32(shiftKey | cmdKey))
    }
    var legacyKey: KeyChord {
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
        case .writing, .tasks: return original
        }
        return KeyChord(code: UInt32(code), mods: UInt32(controlKey | optionKey))
    }
}

struct KeyChord: Codable, Hashable {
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
    case standard = "⇧⌘ · X / V / L", classic = "经典 ⌃⌥", mnemonic = "截图数字键"
    var enabled: Set<ShortcutAction> { self == .standard ? ShortcutAction.core : ShortcutAction.legacy }
    var id: Self { self }
    func key(for action: ShortcutAction) -> KeyChord {
        if self == .mnemonic && action == .screenshot {
            return KeyChord(code: UInt32(kVK_ANSI_4), mods: UInt32(optionKey | shiftKey))
        }
        if self == .mnemonic && action == .ocr {
            return KeyChord(code: UInt32(kVK_ANSI_5), mods: UInt32(optionKey | shiftKey))
        }
        return self == .standard ? action.original : action.legacyKey
    }
}

final class ShortcutSettings: ObservableObject {
    private let prefs: UserDefaults
    @Published private(set) var keys: [ShortcutAction: KeyChord] = [:]
    @Published private(set) var enabled: Set<ShortcutAction>
    @Published private(set) var avoidConflicts: Bool
    @Published private(set) var editing: ShortcutAction?
    @Published private(set) var issue = ""
    @Published private(set) var unavailable = [ShortcutAction]()
    @Published var showMore = false
    @Published var previewScheme = ShortcutScheme.standard
    @Published private(set) var pausedApps: [String: Set<UInt32>]
    private var foregroundID: String?
    private static let enabledKey = "enabledGlobalKeys.v2"
    // Only yield a known conflicting chord, never every shortcut in a browser or editor.
    // Hand-picked exceptions remain independent of this optional rule.
    func suspended(_ action:ShortcutAction, chord:KeyChord, in app:String?) -> Bool {
        guard let app else { return false }
        if pausedApps[app]?.contains(action.rawValue) == true { return true }
        guard avoidConflicts, chord.mods == UInt32(cmdKey | shiftKey) else { return false }
        switch app {
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders":
            return [kVK_ANSI_X,kVK_ANSI_L,kVK_ANSI_K,kVK_ANSI_V].contains(Int(chord.code))
        case "com.apple.Notes": return Int(chord.code) == kVK_ANSI_L
        case "com.apple.finder": return [kVK_ANSI_N,kVK_ANSI_A,kVK_ANSI_D,kVK_ANSI_U,kVK_ANSI_K].contains(Int(chord.code))
        default: return false
        }
    }
    func setAvoidConflicts(_ value:Bool) {
        avoidConflicts = value
        prefs.set(value,forKey:"avoidShortcutConflicts")
        foregroundChanged(foregroundID)
    }
    private var refs: [ShortcutAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var monitor: Any?
    private var invoke: ((ShortcutAction) -> Void)?
    var updated: () -> Void = {}
    init(preferences: UserDefaults) {
        prefs = preferences
        pausedApps = preferences.data(forKey: "shortcutPausedApps").flatMap { try? JSONDecoder().decode([String: Set<UInt32>].self, from: $0) } ?? [:]
        avoidConflicts = prefs.bool(forKey:"avoidShortcutConflicts")
        let saved = prefs.data(forKey:"globalKeys").flatMap { try? JSONDecoder().decode([String:KeyChord].self,from:$0) }
        let stored = prefs.array(forKey:Self.enabledKey) as? [Int]
        let existing = stored == nil && (saved != nil || prefs.object(forKey:"didFinishGuide") != nil ||
            prefs.object(forKey:"guideProgress") != nil || prefs.object(forKey:"clipRich") != nil)
        if let stored {
            enabled = Set(stored.compactMap { UInt32(exactly:$0).flatMap(ShortcutAction.init(rawValue:)) })
        } else {
            enabled = existing ? ShortcutAction.legacy : ShortcutAction.core
        }
        for action in ShortcutAction.allCases {
            let chord = saved?[String(action.rawValue)]
            keys[action] = chord?.valid == true ? chord : (existing ? action.legacyKey : action.original)
        }
    }
    func configured(_ action:ShortcutAction) -> String { (keys[action] ?? action.original).title }
    func hint(_ action:ShortcutAction) -> String? { enabled.contains(action) ? configured(action) : nil }
    func title(_ action:ShortcutAction) -> String { hint(action) ?? "未启用" }
    func menuTitle(_ action:ShortcutAction) -> String {
        action.name + (hint(action).map { "　" + $0 } ?? "")
    }
    private func active(_ action:ShortcutAction) -> Bool {
        enabled.contains(action) && !suspended(action,chord:keys[action] ?? action.original,in:foregroundID)
    }
    private func pressed(_ action:ShortcutAction) {
        guard editing == nil, active(action), refs[action] != nil else { return }
        invoke?(action)
    }
    func install(_ target: @escaping (ShortcutAction) -> Void) {
        invoke = target
        if prefs.object(forKey:Self.enabledKey) == nil { saveKeys() }
        if handler != nil { retryUnavailable(); return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x4D4B4954, let action = ShortcutAction(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<ShortcutSettings>.fromOpaque(info).takeUnretainedValue().pressed(action)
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
        guard invoke != nil, editing == nil else { return }
        unavailable = ShortcutAction.allCases.filter { action in
            active(action) && refs[action] == nil && !register(action, keys[action] ?? action.original)
        }
        updated()
    }
    func foregroundChanged(_ identifier: String?) {
        foregroundID = identifier
        for action in ShortcutAction.allCases where !active(action) {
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
    func chooseAppToPause(_ action:ShortcutAction) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "暂停此应用中的“\(action.name)”"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        setPause(app: id, action: action, enabled: true)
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
        // Keep inactive custom combinations around in case the user opts back in.
        var plan = keys
        if previewScheme == .standard {
            for action in ShortcutAction.allCases where keys[action] == action.legacyKey {
                plan[action] = action.original
            }
        }
        for action in previewScheme.enabled { plan[action] = previewScheme.key(for:action) }
        return apply(planned:plan,enabled:previewScheme.enabled)
    }
    @discardableResult func setEnabled(_ active:Bool, for action:ShortcutAction) -> Bool {
        var next = enabled
        if active { next.insert(action) } else { next.remove(action) }
        return apply(planned:keys,enabled:next)
    }
    @discardableResult func apply(planned: [ShortcutAction: KeyChord], enabled target:Set<ShortcutAction>? = nil) -> Bool {
        guard planned.count == ShortcutAction.allCases.count, planned.values.allSatisfy(\.valid) else {
            issue = "快捷键方案不完整。"; return false
        }
        stopListening()
        let next = target ?? enabled
        var owner = [KeyChord:ShortcutAction]()
        var required = Set<ShortcutAction>()
        for action in ShortcutAction.allCases where next.contains(action) {
            let chord = planned[action]!
            if let other = owner.updateValue(action,forKey:chord) {
                issue = "\(chord.title) 同时分配给了“\(other.name)”和“\(action.name)”。"; return false
            }
            if (!enabled.contains(action) || keys[action] != chord) && chord.isSystemShortcut {
                issue = systemConflict(chord); return false
            }
            if !suspended(action,chord:chord,in:foregroundID) { required.insert(action) }
        }
        // Release only changing bindings, including both halves of a swap. Restore the
        // previous plan on failure; an unrelated unavailable key must not block edits.
        if invoke != nil {
            for action in ShortcutAction.allCases where !required.contains(action) || planned[action] != keys[action] {
                if let old = refs.removeValue(forKey:action) { UnregisterEventHotKey(old) }
            }
            var acquired = [ShortcutAction]()
            for action in ShortcutAction.allCases where required.contains(action) && refs[action] == nil {
                if active(action), keys[action] == planned[action], unavailable.contains(action) { continue }
                let chord = planned[action]!
                guard register(action,chord) else {
                    for key in acquired {
                        if let ref = refs.removeValue(forKey:key) { UnregisterEventHotKey(ref) }
                    }
                    retryUnavailable()
                    issue = "\(chord.title) 已被占用，已保留原设置。请更换组合或退出占用它的应用。"
                    return false
                }
                acquired.append(action)
            }
        }
        keys = planned
        enabled = next
        saveKeys()
        unavailable.removeAll { !required.contains($0) || refs[$0] != nil }
        issue = ""
        updated()
        return true
    }
    private func saveKeys() {
        let data = Dictionary(uniqueKeysWithValues: keys.map { (String($0.key.rawValue), $0.value) })
        prefs.set(try? JSONEncoder().encode(data), forKey: "globalKeys")
        prefs.set(enabled.map { Int($0.rawValue) }.sorted(),forKey:Self.enabledKey)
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
        var next = keys
        next[action] = chord
        return apply(planned:next,enabled:enabled.union([action]))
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
