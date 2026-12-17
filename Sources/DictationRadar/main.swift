import Foundation

let args = CommandLine.arguments
if args.count > 1, args[1] == "--selftest" {
    let code = await SelfTest.run(arguments: Array(args.dropFirst(2)))
    exit(code)
}
print("usage: DictationRadar --selftest <model.gguf> <clip.wav> [runs]")
