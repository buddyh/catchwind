import AppKit

let args = CommandLine.arguments
if args.count > 1, args[1] == "--selftest" {
    let code = await SelfTest.run(arguments: Array(args.dropFirst(2)))
    exit(code)
}
if args.count > 1, args[1] == "--install-model" {
    let code = await SelfTest.installModel(arguments: Array(args.dropFirst(2)))
    exit(code)
}

if args.count > 1, args[1] == "vocab" {
    exit(VocabularyCommand.run(arguments: Array(args.dropFirst(2))))
}
if args.count > 1, args[1] == "--ab-test" {
    let code = await SelfTest.abTest(arguments: Array(args.dropFirst(2)))
    exit(code)
}
if args.count > 1, args[1] == "--radar-check" {
    exit(SelfTest.radarCheck(arguments: Array(args.dropFirst(2))))
}
if args.count > 1, args[1] == "--render-settings" {
    exit(SettingsSnapshot.run(arguments: Array(args.dropFirst(2))))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
