import AppKit

let args = CommandLine.arguments

// --selftest: checks the game clock logic against real past games.
if args.contains("--selftest") { exit(SelfTest.run()) }

// The app used to be called Habs690. Copy its settings over, once.
do {
    let store = UserDefaults.standard
    if !store.bool(forKey: "copiedHabs690Settings") {
        for (key, value) in store.persistentDomain(forName: "local.gadget.habs690") ?? [:] {
            store.set(value, forKey: key.replacingOccurrences(of: "Habs690Window", with: "Just690Window"))
        }
        store.set(true, forKey: "copiedHabs690Settings")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
