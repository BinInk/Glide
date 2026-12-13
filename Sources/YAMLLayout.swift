import Foundation

/// Converts JSON-compatible YAML values. Reject alias expansion, application tags and
/// non-string mapping keys instead of silently changing their meaning.
enum YAMLLayout {
    static func json(_ yaml: String) throws -> String {
        let code = #"""
        require 'psych'
        require 'json'
        def emit(n, depth)
          raise 'YAML nesting limit' if depth > 120 || n.nil?
          raise 'YAML tags and anchors require manual conversion' if (n.respond_to?(:tag) && n.tag) || (n.respond_to?(:anchor) && n.anchor)
          case n
          when Psych::Nodes::Mapping
            keys = {}
            values = n.children.each_slice(2).map do |k, v|
              encoded = emit(k, depth + 1)
              raise 'Only string keys are supported' unless encoded.start_with?('"')
              raise 'Duplicate key is ambiguous' if keys[encoded]
              keys[encoded] = true
              encoded + ':' + emit(v, depth + 1)
            end
            '{' + values.join(',') + '}'
          when Psych::Nodes::Sequence
            '[' + n.children.map { |v| emit(v, depth + 1) }.join(',') + ']'
          when Psych::Nodes::Scalar
            v = n.value
            return JSON.generate(v) unless n.plain
            return 'null' if v == '~' || v.empty?
            return v if %w[null true false].include?(v)
            return v if v.match?(/\A-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?\z/)
            raise 'Quote non-JSON numbers, timestamps, merge keys and ambiguous scalars' if v.match?(/\A([-+.]?[0-9]|[+-]?\.(nan|inf)|yes\z|no\z|on\z|off\z|null\z|true\z|false\z|<<\z)/i)
            JSON.generate(v)
          else
            raise 'Aliases and unsupported YAML values require manual conversion'
          end
        end
        begin
          docs = Psych.parse_stream(STDIN.read).children
          raise 'Select one YAML document' unless docs.size == 1
          STDOUT.write(emit(docs.first.root, 0))
        rescue StandardError => e
          STDERR.write(e.class == Psych::SyntaxError ? 'Invalid YAML syntax' : e.message)
          exit 1
        end
        """#
        guard yaml.utf8.count <= 1024 * 1024 else { throw DocumentToolError.message("单次转换最多支持 1 MiB 文本。") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:directory) }
        let input = directory.appendingPathComponent("input"), output = directory.appendingPathComponent("output")
        try Data(yaml.utf8).write(to:input)
        try Data().write(to:output)
        let reader = try FileHandle(forReadingFrom:input), writer = try FileHandle(forWritingTo:output)
        defer { try? reader.close(); try? writer.close() }
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/ruby")
        process.arguments = ["--disable-gems","-EUTF-8","-e",code]
        process.environment = ["PATH":"/usr/bin:/bin","LC_ALL":"en_US.UTF-8"]
        process.standardInput = reader; process.standardOutput = writer; process.standardError = errors
        do { try process.run() } catch { throw DocumentToolError.message("此系统缺少用于读取 YAML 的 Ruby/Psych。") }
        let detail = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DocumentToolError.message("无法无损转换。请检查语法，或把非 JSON 数值和含糊的键加引号。\n" + String(decoding:detail.prefix(300),as:UTF8.self))
        }
        var layout = JSONLayout(try String(contentsOf:output,encoding:.utf8))
        return try layout.formatted()
    }
}
