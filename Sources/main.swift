import AppKit

// --seticon <image> <app>: used by build.sh. Stamps the image onto the app
// bundle as a custom icon, the same as pasting it into Finder's Get Info.
// macOS leaves custom icons in their own shape, where it would put a bundled
// icon that isn't a rounded square onto a grey plate.
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--seticon"), args.count > i + 2 {
    let imagePath = args[i + 1], target = args[i + 2]
    guard let image = NSImage(contentsOfFile: imagePath) else {
        print("Could not read \(imagePath)")
        exit(1)
    }
    let ok = NSWorkspace.shared.setIcon(image, forFile: target, options: [])
    print(ok ? "Custom icon set on \(target)" : "Could not set the custom icon on \(target)")
    exit(ok ? 0 : 1)
}

// --selftest: checks the game clock logic against real past games.
if args.contains("--selftest") { exit(SelfTest.run()) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
