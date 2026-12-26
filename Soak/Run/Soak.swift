import Foundation

/// See Soak/README.md.
@main
struct Soak {
    static let usage = """
        soak run --seconds N --seed S --cores C --out DIR [--commit ID]
        soak replay --seed S --out DIR  plays the situation with this seed and shortens what breaks
        soak replay --id ID --out DIR   the same for a finding in DIR/result.json
        """

    @MainActor
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        var args = Array(CommandLine.arguments.dropFirst()), options: [String: String] = [:]
        let command = args.isEmpty ? "" : args.removeFirst()
        while args.count >= 2, args[0].hasPrefix("--") {
            options[String(args[0].dropFirst(2))] = args[1]
            args.removeFirst(2)
        }
        func number(_ k: String) -> UInt64? { options[k].flatMap { UInt64($0) } }
        switch command {
        case "run":
            guard args.isEmpty, let seconds = number("seconds"), seconds > 0, let seed = number("seed"), let cores = number("cores"), (1...64).contains(cores), let out = options["out"] else { break }
            exit(await Crew(seconds: Double(seconds), seed: seed, cores: Int(cores), out: URL(fileURLWithPath: out), commit: options["commit"]).run())
        case "replay":
            // The order of sets as it was in the run, which only holds for a process started with it.
            if ProcessInfo.processInfo.environment["SWIFT_DETERMINISTIC_HASHING"] == nil {
                setenv("SWIFT_DETERMINISTIC_HASHING", "1", 1)
                var argv = CommandLine.arguments.map { strdup($0) } + [nil]
                execv("/proc/self/exe", &argv)
            }
            var seed = number("seed")
            if let id = options["id"], let out = options["out"] {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: out).appendingPathComponent("result.json")),
                      let r = try? JSONDecoder().decode(Result.self, from: data), let f = r.findings.first(where: { $0.id == id }) else {
                    print("No finding \(id) in \(out)/result.json")
                    exit(1)
                }
                seed = f.seed
            }
            guard let seed, let out = options["out"] else { break }
            FilesArea.folder = URL(fileURLWithPath: out).appendingPathComponent("replay.files")
            await replay(seed, only: options["id"])
            exit(0)
        case Worker.command:
            guard let night = number("night"), let first = number("first"), let every = number("every"), let until = options["until"].flatMap(Double.init), let out = options["out"] else { break }
            await Worker.run(night: night, first: first, every: every, until: until, out: URL(fileURLWithPath: out))
            exit(0)
        case Worker.tryCommand:
            FilesArea.folder = URL(fileURLWithPath: options["out"] ?? "/nonexistent")
            // Whether the app's logic survives this one: by whether this process does.
            guard let data = options["situation"]?.data(using: .utf8), let s = try? JSONDecoder().decode(Situation.self, from: data) else { break }
            let end = await Search.play(s, tells: true)
            print(end.lines.joined(separator: "\n"))
            exit(0)
        default: break
        }
        print(usage)
        exit(2)
    }

    @MainActor
    static func replay(_ seed: UInt64, only id: String?) async {
        let s = Search.situation(seed), end = await Search.play(s, tells: true)
        print("Seed \(seed), \(Search.areas[s.area].title), as it was found:\n")
        print(end.lines.joined(separator: "\n"))
        if end.broken.isEmpty { print("\nEvery rule holds.") }
        for (key, b) in end.broken.sorted(by: { $0.key < $1.key }) {
            guard let f = await Search.suspect(s, key, seed: seed) else { continue }
            print("\n\(f.finding.id)\(f.finding.id == id ? " (the one you asked for)" : "")  \(b.rule)")
            for line in f.finding.steps { print("  \(line)") }
            print("  expected: \(f.finding.expected)\n  got:      \(f.finding.got)")
        }
    }
}

struct Result: Codable {
    var app = "Ironloop"
    let commit: String
    let areas: [String]
    let situations: Int
    let seconds: Int
    let seed: UInt64
    let situationsByArea: [String: Int]
    let findings: [Finding]
}
