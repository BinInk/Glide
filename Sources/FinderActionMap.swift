import Foundation

/// Finder copies menu items across processes; representedObject is not preserved.
/// Keep each menu's URL snapshot in the extension and send only its integer tag.
struct FinderActionMap {
    private var nextTag = 1
    private var actions = [Int:URL]()
    mutating func register(_ url: URL) -> Int {
        let tag = nextTag
        nextTag += 1
        actions[tag] = url
        if actions.count > 1024 { actions = actions.filter { $0.key > tag-512 } }
        return tag
    }
    func url(for tag: Int) -> URL? { actions[tag] }
}
