import AppKit

// MARK: - Saved settings

enum Prefs {
    private static let store = UserDefaults.standard

    static func register() {
        store.register(defaults: [
            "volume": 0.8,
            "floatOnTop": true,
            "allDesktops": true,
            "playAtLaunch": true,
        ])
    }

    static var volume: Double {
        get { store.double(forKey: "volume") }
        set { store.set(newValue, forKey: "volume") }
    }
    static var lcdMode: LCDView.Mode {
        get { LCDView.Mode(rawValue: store.integer(forKey: "lcdMode")) ?? .analyzer }
        set { store.set(newValue.rawValue, forKey: "lcdMode") }
    }
    static var floatOnTop: Bool {
        get { store.bool(forKey: "floatOnTop") }
        set { store.set(newValue, forKey: "floatOnTop") }
    }
    static var allDesktops: Bool {
        get { store.bool(forKey: "allDesktops") }
        set { store.set(newValue, forKey: "allDesktops") }
    }
    static var playAtLaunch: Bool {
        get { store.bool(forKey: "playAtLaunch") }
        set { store.set(newValue, forKey: "playAtLaunch") }
    }
}

// MARK: - Settings window
//
// The few options, and a diagnostics panel that refreshes once a second
// while the window is open.

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let diagnostics: () -> [(String, String)]
    private let canRetryEngine: () -> Bool
    private let retryEngine: () -> Void
    private let windowPrefsChanged: () -> Void

    private var floatBox: NSButton!
    private var desktopsBox: NSButton!
    private var launchBox: NSButton!
    private var retryButton: NSButton!
    private var values: [NSTextField] = []
    private var timer: Timer?

    init(diagnostics: @escaping () -> [(String, String)],
         canRetryEngine: @escaping () -> Bool,
         retryEngine: @escaping () -> Void,
         windowPrefsChanged: @escaping () -> Void) {
        self.diagnostics = diagnostics
        self.canRetryEngine = canRetryEngine
        self.retryEngine = retryEngine
        self.windowPrefsChanged = windowPrefsChanged

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                              backing: .buffered, defer: true)
        window.title = "Just 690 Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let content = buildContent()
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Opens the window at the gadget's window level, so a floating gadget
    /// doesn't cover it.
    func show(level: NSWindow.Level) {
        guard let window = window else { return }
        floatBox.state = Prefs.floatOnTop ? .on : .off
        desktopsBox.state = Prefs.allDesktops ? .on : .off
        launchBox.state = Prefs.playAtLaunch ? .on : .off
        window.level = level
        refresh()
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
            t.tolerance = 0.1
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Layout

    private func buildContent() -> NSView {
        floatBox = checkbox("Keep the gadget above other windows")
        desktopsBox = checkbox("Show the gadget on every desktop")
        launchBox = checkbox("Start playing when the gadget opens")

        let rows = diagnostics()
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 4
        grid.columnSpacing = 10
        for (name, _) in rows {
            let label = NSTextField(labelWithString: name + ":")
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            let value = NSTextField(wrappingLabelWithString: "")
            value.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            value.isSelectable = true
            value.preferredMaxLayoutWidth = 280
            value.widthAnchor.constraint(equalToConstant: 280).isActive = true
            values.append(value)
            grid.addRow(with: [label, value])
        }
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        let copy = NSButton(title: "Copy Diagnostics", target: self, action: #selector(copyDiagnostics))
        retryButton = NSButton(title: "Retry Main Audio Engine", target: self, action: #selector(retry))
        retryButton.toolTip = "Leave the AVPlayer fallback and try the native engine again"
        let buttons = NSStackView(views: [copy, retryButton])
        buttons.spacing = 8

        let stack = NSStackView(views: [
            heading("General"), floatBox, desktopsBox, launchBox,
            heading("Diagnostics"), grid, buttons,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(18, after: launchBox)
        stack.setCustomSpacing(12, after: grid)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        return stack
    }

    private func checkbox(_ title: String) -> NSButton {
        NSButton(checkboxWithTitle: title, target: self, action: #selector(optionChanged))
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    // MARK: Actions

    @objc private func optionChanged() {
        Prefs.floatOnTop = floatBox.state == .on
        Prefs.allDesktops = desktopsBox.state == .on
        Prefs.playAtLaunch = launchBox.state == .on
        windowPrefsChanged()
        window?.level = Prefs.floatOnTop ? .floating : .normal
    }

    @objc private func retry() {
        retryEngine()
        refresh()
    }

    @objc private func copyDiagnostics() {
        let text = diagnostics().map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func refresh() {
        for (field, row) in zip(values, diagnostics()) where field.stringValue != row.1 {
            field.stringValue = row.1
        }
        retryButton.isEnabled = canRetryEngine()
    }
}
