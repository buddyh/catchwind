import Darwin
import Foundation

@main
enum Helper {
    static func main() async {
        do {
            let replies = try Replies()
            guard (2...3).contains(CommandLine.arguments.count) else { exit(64) }
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let pins = CommandLine.arguments.dropFirst(2).first
            let model = try await LocalModel(directory: directory, pins: pins)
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
