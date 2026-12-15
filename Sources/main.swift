import AppKit

// Entry point. `--selftest` and `--livecheck` are used by build.sh.

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}
if CommandLine.arguments.contains("--livecheck") {
    exit(SelfTest.liveCheck())
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
