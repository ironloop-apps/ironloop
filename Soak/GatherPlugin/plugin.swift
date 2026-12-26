import Foundation
import PackagePlugin

@main
struct GatherPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let repo = context.package.directory, list = repo.appending(["Soak", "sources.txt"])
        let out = context.pluginWorkDirectory
        var paths: [String] = [], folder = ""
        for line in try String(contentsOfFile: list.string, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            if line.hasSuffix(":") { folder = line.dropLast() + "/" } else { paths.append(folder + line.components(separatedBy: " | ")[0]) }
        }
        return [.buildCommand(
            displayName: "Taking the app's logic as it is now",
            executable: try context.tool(named: "SoakGather").path,
            arguments: [repo.string, list.string, out.string],
            inputFiles: [list] + paths.map { repo.appending($0.split(separator: "/").map(String.init)) },
            outputFiles: paths.map { out.appending(($0 as NSString).lastPathComponent) })]
    }
}
