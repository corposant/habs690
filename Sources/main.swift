import AppKit

let args = CommandLine.arguments

// --selftest: checks the game clock logic against real past games.
if args.contains("--selftest") { exit(SelfTest.run()) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
