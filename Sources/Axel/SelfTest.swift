import AxelCore
import AxelMLX
import Foundation

enum SelfTest {
    static func run(folder: String) async -> Int32 {
        let url = URL(fileURLWithPath: NSString(string: folder).expandingTildeInPath, isDirectory: true)
        let profile = ModelCatalog.profile(forFolderName: url.lastPathComponent) ?? .untested
        let model = BuiltInModel(folder: url, profile: profile, idleUnloadSeconds: 300)

        do {
            let reply = try await model.respond(system: "Reply with one word.", user: "Say ready", options: ModelOptions(maxOutputTokens: 200))

            print("reply: \(reply.text)")
            print("prompt_tokens=\(reply.promptTokens) output_tokens=\(reply.outputTokens) seconds=\(String(format: "%.1f", reply.seconds))")

            return 0
        } catch {
            print("error: \((error as? ModelError)?.userMessage ?? String(describing: error))")

            return 1
        }
    }
}

@main
enum Entry {
    static func main() {
        if let folder = LaunchArguments.value(after: "--model-selftest") {
            Task {
                exit(await SelfTest.run(folder: folder))
            }

            dispatchMain()
        }

        AxelApp.main()
    }
}
