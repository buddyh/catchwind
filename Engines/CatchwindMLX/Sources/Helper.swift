import Darwin
import Foundation

@main
enum Helper {
    static func main() async {
        do {
            let replies = try Replies()
            guard CommandLine.arguments.count == 2 else { exit(64) }
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let model = try await LocalModel(directory: directory)
            try replies.send("READY")
            while let request = try Request.read(allowing: model.languages) {
                try autoreleasepool { try replies.send(model.transcribe(request)) }
            }
        } catch {
            // No paths, model detail or transcript content belongs on the wire.
            exit(1)
        }
    }
}
