import AppKit

// Entry point. `--selftest`, `--livecheck` and `--seticon` are used by build.sh.

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}
if CommandLine.arguments.contains("--livecheck") {
    exit(SelfTest.liveCheck())
}

// --seticon <image> <app>: stamps the image onto the app bundle as a custom
// icon, the same thing as pasting it into Finder's Get Info. macOS leaves
// custom icons in their own shape, where it would put a bundled icon that
// isn't a rounded square onto a grey plate.
if let i = CommandLine.arguments.firstIndex(of: "--seticon"), CommandLine.arguments.count > i + 2 {
    let imagePath = CommandLine.arguments[i + 1]
    let target = CommandLine.arguments[i + 2]
    guard let image = NSImage(contentsOfFile: imagePath) else {
        print("Could not read \(imagePath)")
        exit(1)
    }
    let ok = NSWorkspace.shared.setIcon(image, forFile: target, options: [])
    print(ok ? "Custom icon set on \(target)" : "Could not set the custom icon on \(target)")
    exit(ok ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
