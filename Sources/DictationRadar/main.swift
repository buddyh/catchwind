import AppKit

let args = CommandLine.arguments
if args.count == 3, args[1] == "--probe-model" {
    exit(await ModelProbe.run(args[2]))
}
if args.count == 4, args[1] == "--selftest-import" {
    exit(await SelfTest.importRoundTrip(first: args[2], second: args[3]))
}
if args.count > 1, args[1] == "--selftest-engines" {
    exit(await SelfTest.engineRoundTrip(paths: Array(args.dropFirst(2))))
}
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
if args.count > 1, args[1] == "--render-comparison" {
    exit(await SettingsSnapshot.comparison(arguments: Array(args.dropFirst(2))))
}

// A mistyped command must not start the app, which would move the user's files.
// macOS itself can pass settings such as `-NSName value` or `-psn_0_1`.
if args.count > 1, args[1].range(of: "^-([A-Z]|psn_)", options: .regularExpression) == nil {
    FileHandle.standardError.write(Data("unknown command \(args[1])\n".utf8))
    exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
LegacyUpgrade.runAtLaunch() // before AppDelegate, which reads the settings
let delegate = AppDelegate()
app.delegate = delegate
app.run()
