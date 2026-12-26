// Copies the app's files listed in Soak/sources.txt into the soak's build, so it always plays against
// today's logic. SwiftData doesn't exist on Linux: each `@Model` class becomes a plain one here, with
// what the stand-in store (Soak/Run/Store.swift) needs to copy and compare its records. Nothing else
// in them is changed. A text that is no longer found stops the build and says which.
import Foundation

struct Piece {
    let path: String, output: String
    var text: String
}

func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data("error: soak: \(s)\n".utf8))
    exit(1)
}

func replaced(_ s: String, _ pattern: String, _ with: String) -> String {
    try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]).stringByReplacingMatches(
        in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
}

func matches(_ s: String, _ pattern: String) -> [[String]] {
    try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]).matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
        (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
}

let args = CommandLine.arguments
guard args.count == 4 else { fail("usage: SoakGather <repo> <list> <output folder>") }
let repo = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[3])
guard let list = try? String(contentsOf: URL(fileURLWithPath: args[2]), encoding: .utf8) else { fail("can't read \(args[2])") }

var pieces: [Piece] = [], folder = ""
for line in list.split(separator: "\n") where !line.hasPrefix("#") {
    if line.hasSuffix(":") { folder = line.dropLast() + "/"; continue }
    let f = line.components(separatedBy: " | ").map { $0.replacingOccurrences(of: "\\n", with: "\n") }
    let path = folder + f[0]
    guard var text = try? String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8) else { fail("\(path) is gone; fix Soak/sources.txt") }
    if f.count > 1 {
        guard let from = text.range(of: f[1]) else { fail("\"\(f[1])\" is no longer in \(path); fix Soak/sources.txt") }
        text = String(text[from.lowerBound...])
    }
    if f.count > 2 {
        guard let to = text.range(of: f[2]) else { fail("\"\(f[2])\" is no longer in \(path); fix Soak/sources.txt") }
        text = String(text[..<to.lowerBound])
    }
    // Cut out of its screen, it has to be reachable from outside.
    if f.count > 3 { text = f[3] + "\n" + replaced(text, #"^    private (?=(static )?func )"#, "    ") }
    if f.count > 4 { text += "\n" + f[4] + "\n" }
    text = replaced(text, #"^import \w+\n"#, "")
    pieces.append(Piece(path: path, output: (path as NSString).lastPathComponent, text: text))
}

let model = #"^@Model\n(?:final )?class (\w+) \{\n"#
let models = Set(pieces.flatMap { matches($0.text, model).map { $0[1] } })

/// The class with what the store needs written into it.
func plain(_ name: String, _ body: String) -> String {
    var body = body, fields: [String] = [], extra = ""
    // Its own records, which go with it: `@Relationship(..., inverse: \LoggedSet.session) var storedSets: [LoggedSet]? = []`
    for m in matches(body, #"^    @Relationship\([^\n]*inverse: \\(\w+)\.(\w+)\)\n    var (\w+): \[\w+\]\? = \[\]\n"#) {
        body = body.replacingOccurrences(of: m[0], with: """
            var \(m[3]): [\(m[1])]? = [] {
                didSet {
                    for c in \(m[3]) ?? [] where c.\(m[2]) !== self { c.\(m[2]) = self }
                    if let context = soakState.context { for c in \(m[3]) ?? [] { context.insert(c) } }
                }
            }

        """)
        extra += """
            var children: [any PersistentModel] { \(m[3]) ?? [] }
            func dropChild(_ c: AnyObject) { \(m[3])?.removeAll { $0 === c } }
            func addChild(_ c: AnyObject) { if let c = c as? \(m[1]), !(\(m[3]) ?? []).contains(where: { $0 === c }) { \(m[3]) = (\(m[3]) ?? []) + [c] } }

        """
    }
    body = replaced(body, #"@Attribute\([^\n]*?\)\s*"#, "")
    for m in matches(body, #"^    var (\w+): ([^={\n]+?)(?: = [^\n]*)?$"#) where !m[0].hasSuffix("{") {
        let type = m[2].trimmingCharacters(in: CharacterSet(charactersIn: "[]? "))
        if models.contains(type) {
            if !m[2].contains("[") { extra += "    var parent: (any PersistentModel)? { \(m[1]) }\n    func leaveParent() { \(m[1]) = nil }\n" }
        } else {
            fields.append(m[1])
        }
    }
    return """
    final class \(name): PersistentModel {
        let soakState = StoredState()
        init(copyOf o: \(name)) {
    \(fields.map { "        \($0) = o.\($0)" }.joined(separator: "\n"))
        }
        func take(from o: \(name)) {
    \(fields.map { "        if \($0) != o.\($0) { \($0) = o.\($0) }" }.joined(separator: "\n"))
        }
        func says(theSameAs o: \(name)) -> Bool {
    \(fields.map { "        if \($0) != o.\($0) { return false }" }.joined(separator: "\n"))
            return true
        }
    \(extra)\(body)
    """
}

for piece in pieces {
    var text = piece.text
    while let m = matches(text, model).first, let head = text.range(of: m[0]) {
        guard let end = text.range(of: "\n}", range: head.upperBound..<text.endIndex) else { fail("\(m[1]) in \(piece.path) has no end") }
        text.replaceSubrange(head.lowerBound..<end.lowerBound, with: plain(m[1], String(text[head.upperBound..<end.lowerBound])))
    }
    let head = "// From \(piece.path), made by Soak/Gather. Don't edit.\nimport Foundation\n\n"
    do { try (head + text).write(to: out.appendingPathComponent(piece.output), atomically: true, encoding: .utf8) } catch { fail("can't write \(piece.output): \(error)") }
}
