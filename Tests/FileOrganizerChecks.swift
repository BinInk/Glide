import AppKit

func checkFileOrganizer(in directory: URL) throws {
    let fm = FileManager.default
    let root = directory.appendingPathComponent("路径检验")
    let src = root.appendingPathComponent("源 目'录")
    let out = root.appendingPathComponent("新位置")
    try fm.createDirectory(at: src, withIntermediateDirectories: true)
    try fm.createDirectory(at: out, withIntermediateDirectories: false)
    let one = src.appendingPathComponent("项目 A.txt")
    let two = src.appendingPathComponent("项目 B.txt")
    for url in [one, two] { try Data(url.lastPathComponent.utf8).write(to: url) }
    let model = FileOrganizer()
    model.load([one, two])
    model.base = root
    model.pathFormat = .relative
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    model.copyPath(to: board)
    precondition(board.string(forType: .string) == "源 目'录/项目 A.txt\n源 目'录/项目 B.txt")
    model.pathFormat = .shell
    model.copyPath(to: board)
    precondition(board.string(forType: .string)?.contains("'\\''") == true)
    model.suffix = "!"
    model.moveFolder = out
    precondition(model.plans.allSatisfy { $0.problem == nil })
    let preview = model.plans
    // A competing operation claims the second path between preview and commit.
    try Data("unrelated".utf8).write(to: preview[1].destination)
    model.execute(preview)
    func wait() {
        let end = Date().addingTimeInterval(8)
        while model.busy && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        precondition(!model.busy)
    }
    wait()
    precondition(model.undoable.count == 1 && !fm.fileExists(atPath: one.path) && fm.fileExists(atPath: two.path))
    let originalBytes = try Data(contentsOf: preview[1].destination)
    precondition(originalBytes == Data("unrelated".utf8))
    model.undo()
    wait()
    precondition(model.undoable.isEmpty && fm.fileExists(atPath: one.path))
    model.load([one, two])
    model.pattern = "B"; model.replacement = "A"
    precondition(model.plans.allSatisfy { $0.problem != nil })
    model.prefix = "../"
    precondition(model.plans.contains { $0.problem != nil })

    let archived = root.appendingPathComponent("fixture-trash")
    let copied = out.appendingPathComponent("cross-volume.txt")
    let receipt = try FileOrganization.move(ShelfEntry(one)!, to: copied, forceCopy: true) { source in
        let match = try Data(contentsOf: copied)
        precondition(match == Data(one.lastPathComponent.utf8))
        try fm.moveItem(at: source, to: archived)
    }
    precondition(receipt.output.stillAtPath && fm.fileExists(atPath: archived.path))
    let directoryCopy = out.appendingPathComponent("folder")
    let errorDestination = root.appendingPathComponent("留存副本.txt")
    do {
        _ = try FileOrganization.move(ShelfEntry(two)!, to: errorDestination, forceCopy: true) { _ in throw FileOrganization.error("fixture failure") }
        preconditionFailure("trash failure must be visible")
    } catch { precondition(fm.fileExists(atPath: two.path) && fm.fileExists(atPath: errorDestination.path)) }
    _ = try FileOrganization.move(ShelfEntry(src)!, to: directoryCopy, forceCopy: true) {
        try fm.moveItem(at: $0, to: root.appendingPathComponent("fixture-trash-folder"))
    }
    let folderItem = try Data(contentsOf: directoryCopy.appendingPathComponent(two.lastPathComponent))
    precondition(folderItem == Data(two.lastPathComponent.utf8))
    print("PASS: relative/quoted paths, rename preview, collision retention, partial undo and verified copy-before-retire")
}
