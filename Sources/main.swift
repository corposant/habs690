import AppKit

let args = CommandLine.arguments

// --selftest: checks the game clock logic against real past games.
if args.contains("--selftest") { exit(SelfTest.run()) }

// The app used to have other names. Copy its settings over, once.
do {
    let store = UserDefaults.standard
    if !store.bool(forKey: "importedOldSettings") {
        for old in ["local.gadget.habs690", "local.gadget.just690"] {   // the later name wins
            for (key, value) in store.persistentDomain(forName: old) ?? [:] {
                store.set(value, forKey: key.replacingOccurrences(of: "Habs690Window", with: "Just690Window"))
            }
        }
        store.set(true, forKey: "importedOldSettings")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
