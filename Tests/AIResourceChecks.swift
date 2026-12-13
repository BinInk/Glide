import AppKit

func checkAIResources(in root: URL) throws {
    let project = root.appendingPathComponent("隔离的 AI 项目")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
    let marker = project.appendingPathComponent("never-run")
    let sentinel = project.appendingPathComponent("test-server")
    try Data(("#!/bin/sh\ntouch '" + marker.path + "'\n").utf8).write(to: sentinel)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sentinel.path)
    let manager = AIResourceManager()
    manager.directory = project
    manager.draft.name = "local-notes"
    manager.draft.kind = .mcp
    manager.draft.command = sentinel.path
    manager.draft.arguments = "--sample\n路径 有空格"
    let config = project.appendingPathComponent(".mcp.json")
    let before = "{\"extra\":123456789012345678901234567890123456789,\"mcpServers\":{\"other\":{\"type\":\"http\",\"url\":\"https://example.org\"}}}"
    try Data(before.utf8).write(to: config)
    manager.review()
    precondition(manager.preview?.target == config && manager.preview?.added.contains("--sample") == true)
    manager.cancel()
    let cancelled = try String(contentsOf: config, encoding: .utf8)
    precondition(cancelled == before)
    manager.review()
    try Data((before + "\n").utf8).write(to: config)
    manager.apply()
    precondition(manager.message.contains("改动"))
    manager.review()
    manager.apply()
    let raw = try String(contentsOf: config, encoding: .utf8)
    precondition(raw.contains("123456789012345678901234567890123456789"))
    let json = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [String: Any]
    let servers = json["mcpServers"] as! [String: [String: Any]]
    precondition(servers["other"] != nil && servers["local-notes"]?["args"] as? [String] == ["--sample", "路径 有空格"])
    manager.draft.client = .codex
    manager.review()
    manager.apply()
    let toml = project.appendingPathComponent(".codex/config.toml")
    let codex = try String(contentsOf: toml, encoding: .utf8)
    precondition(codex.contains("[mcp_servers.local-notes]") && codex.contains("args = [\"--sample\", \"路径 有空格\"]"))
    manager.draft.transport = .http
    manager.draft.address = "https://example.org/mcp"
    manager.review()
    precondition(manager.preview?.removed.contains("command = ") == true && manager.preview?.added.contains("url = ") == true)
    manager.apply()
    precondition(!FileManager.default.fileExists(atPath: marker.path))

    for client in ResourceClient.allCases {
        manager.draft.client = client
        manager.draft.kind = .prompt
        manager.draft.body = "写周报时，先列已完成事项。"
        let file = project.appendingPathComponent(manager.draft.file)
        try Data("既有约定\n".utf8).write(to: file)
        manager.review()
        manager.apply()
        let first = try String(contentsOf: file, encoding: .utf8)
        precondition(first.contains("既有约定") && first.contains(manager.draft.body))
        manager.draft.body = "写周报时，先列本周进度。"
        manager.review()
        precondition(manager.preview?.removed.contains("已完成事项") == true)
        manager.apply()
        manager.draft.kind = .skill
        manager.draft.description = "整理团队每周会议纪要"
        manager.review()
        manager.apply()
        let skill = try String(contentsOf: project.appendingPathComponent(manager.draft.file), encoding: .utf8)
        precondition(skill.contains("name: local-notes") && skill.contains(manager.draft.body), manager.message)
    }
    manager.draft.name = "../outside"
    manager.review()
    precondition(manager.preview == nil)
    let elsewhere = root.appendingPathComponent("outside-skill")
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: false)
    let linked = project.appendingPathComponent(".agents/skills/link-demo")
    try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: elsewhere)
    manager.draft.name = "link-demo"
    manager.review()
    precondition(manager.preview == nil && !FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("SKILL.md").path))
    manager.draft.name = "rollback-check"
    manager.draft.kind = .prompt
    manager.draft.body = "回滚验收"
    manager.draft.client = .claude
    let prompt = project.appendingPathComponent("CLAUDE.md")
    let baseline = try Data(contentsOf: prompt)
    try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: prompt.path)
    let value: [UInt8] = [1, 2, 3]
    let key = "org.mackit.fixture"
    guard value.withUnsafeBytes({ setxattr(prompt.path, key, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }) == 0 else { fatalError("fixture metadata") }
    manager.review()
    manager.apply()
    let mode = try FileManager.default.attributesOfItem(atPath: prompt.path)[.posixPermissions] as? NSNumber
    precondition(mode?.intValue == 0o640 && getxattr(prompt.path, key, nil, 0, 0, XATTR_NOFOLLOW) == 3)
    manager.undo()
    let restored = try Data(contentsOf: prompt)
    precondition(restored == baseline && manager.lastChange == nil)
    manager.review()
    let displaced = project.appendingPathComponent("previous-prompt.md")
    try FileManager.default.moveItem(at: prompt, to: displaced)
    try Data(baseline).write(to: prompt)
    manager.apply()
    precondition(manager.message.contains("改动") && manager.lastChange == nil)
    manager.review()
    manager.apply()
    try Data("外部编辑".utf8).write(to: prompt)
    manager.undo()
    let external = try Data(contentsOf: prompt)
    precondition(external == Data("外部编辑".utf8) && manager.message.contains("改动"))
    manager.draft.kind = .skill
    manager.review()
    manager.apply()
    let newSkill = project.appendingPathComponent(manager.draft.file)
    precondition(FileManager.default.fileExists(atPath: newSkill.path))
    manager.undo()
    precondition(!FileManager.default.fileExists(atPath: newSkill.path))
    manager.review()
    let folder = newSkill.deletingLastPathComponent()
    try FileManager.default.moveItem(at: folder, to: folder.appendingPathExtension("original"))
    try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
    manager.apply()
    precondition(!FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("SKILL.md").path))
    print("PASS: Claude/Codex project adapters, command review without execution, cancelled changes, stale previews, symlink rejection and exact unknown JSON")
}
