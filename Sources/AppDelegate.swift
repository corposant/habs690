import AppKit
import AVFoundation

// MARK: - App

/// The gadget's window. Space plays and pauses, as in Music, unless a button
/// has the keyboard focus, in which case Space presses that button.
final class GadgetWindow: NSWindow {
    var onSpace: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.charactersIgnoringModifiers == " ", modifiers.isEmpty {
            if !event.isARepeat { onSpace?() }
        } else {
            super.keyDown(with: event)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    var window: GadgetWindow!
    var playButton: RoundButton!
    var volumeButton: RoundButton!
    var lcd: LCDView!
    var slider: NSSlider!
    let popover = NSPopover()
    lazy var settings = SettingsWindowController(
        diagnostics: { [unowned self] in self.diagnostics() },
        canRetryEngine: { [unowned self] in self.useLegacy },
        retryEngine: { [unowned self] in self.retryMainEngine() },
        windowPrefsChanged: { [unowned self] in self.applyWindowPrefs() })

    let analyzer = SpectrumAnalyzer()
    lazy var stream = StreamEngine(analyzer: analyzer)
    let watcher = GameWatcher()
    var spectrumTimer: Timer?
    var gameTimer: Timer?
    var pollCountdown = 0

    var wantsPlay = false
    var failures = 0
    var generation = 0
    var lastError = "none"

    // Fallback: plain AVPlayer (plays fine, but can't drive the spectrum).
    var useLegacy = false
    var engineStrikes = 0
    var player: AVPlayer?
    var itemObs: NSKeyValueObservation?
    var playerObs: NSKeyValueObservation?
    var endObs: NSObjectProtocol?
    var legacyFeed = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        Prefs.register()
        let size = NSSize(width: 330, height: 68)

        // A real titled window with a hidden, transparent title bar: this is
        // what gives the standard red / yellow / green traffic lights.
        window = GadgetWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.delegate = self
        window.onSpace = { [weak self] in self?.toggle() }
        window.title = "Just 690"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .aqua)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        applyWindowPrefs()

        let body = ChassisView(frame: NSRect(origin: .zero, size: size))
        body.autoresizingMask = [.width, .height]
        window.contentView = body

        // Left column: traffic lights on top, transport underneath.
        playButton = RoundButton(title: "", target: self, action: #selector(toggle))
        playButton.isBordered = false
        playButton.glyphSize = 13
        playButton.frame = NSRect(x: 11, y: 7, width: 34, height: 34)
        body.addSubview(playButton)

        volumeButton = RoundButton(title: "", target: self, action: #selector(showVolume(_:)))
        volumeButton.isBordered = false
        volumeButton.glyphSize = 9.5
        volumeButton.frame = NSRect(x: 50, y: 12, width: 24, height: 24)
        volumeButton.toolTip = "Volume"
        volumeButton.setAccessibilityLabel("Volume")
        body.addSubview(volumeButton)

        // The display.
        lcd = LCDView(frame: NSRect(x: 84, y: 7, width: 238, height: 54))
        lcd.mode = Prefs.lcdMode
        lcd.onToggle = { [weak self] in self?.toggleMode() }
        body.addSubview(lcd)

        // Volume lives in a pop-up under the speaker button.
        slider = NSSlider(value: Prefs.volume, minValue: 0, maxValue: 1,
                          target: self, action: #selector(volumeChanged))
        slider.isVertical = true
        slider.controlSize = .small
        slider.setAccessibilityLabel("Volume")
        slider.frame = NSRect(x: 10, y: 10, width: 20, height: 120)
        let popView = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 140))
        popView.addSubview(slider)
        let vc = NSViewController()
        vc.view = popView
        popover.contentViewController = vc
        popover.contentSize = popView.frame.size
        popover.behavior = .transient
        updateVolumeIcon()

        body.menu = buildContextMenu()
        buildMainMenu()

        // Set the Dock icon directly while running. An icon set this way is
        // drawn exactly as given, whatever macOS does to bundled icons.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }

        stream.onState = { [weak self] state in self?.streamStateChanged(state) }
        watcher.onUpdate = { [weak self] in self?.gameFeedUpdated() }
        updateGameDisplay()

        if !window.setFrameUsingName("Just690Window"), let screen = NSScreen.main {
            let v = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: v.maxX - size.width - 20, y: v.maxY - size.height - 20))
        }
        window.setFrameAutosaveName("Just690Window")
        window.orderFrontRegardless()

        // One-second heartbeat: runs the game clock and decides when to re-fetch.
        watcher.refresh()
        pollCountdown = 60
        let gt = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.gameTick() }
        gt.tolerance = 0.1   // lets macOS batch this wakeup with others
        RunLoop.main.add(gt, forMode: .common)
        gameTimer = gt

        // Stop animating the bars while nobody can see them (minimised, hidden,
        // covered, or on another desktop), and start again when they show.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                               object: window, queue: .main) { [weak self] _ in
            guard let self = self, self.wantsPlay else { return }
            self.startSpectrumTimer()
        }

        if Prefs.playAtLaunch {
            start()
        } else {
            setPlaying(false)
            setStatus("Paused")
        }
    }

    /// Window behaviour chosen in Settings.
    func applyWindowPrefs() {
        window.level = Prefs.floatOnTop ? .floating : .normal
        window.collectionBehavior = Prefs.allDesktops ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
    }

    // Closing the gadget quits it, even if Settings or About is still open.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    // Clicking the Dock icon brings the gadget back, including from minimised.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Right-click on the gadget.
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        add("Play", #selector(toggle), to: menu)
        add("Jump to Live", #selector(jumpToLive), to: menu)
        add("Show Game Clock", #selector(toggleMode), to: menu)
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings), to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Just 690", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    /// Right-click on the Dock icon. macOS adds Quit and the rest below these.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        add(playTitle, #selector(toggle), to: menu)
        add("Jump to Live", #selector(jumpToLive), to: menu)
        return menu
    }

    /// The menu bar shown while the gadget is the active app: the standard
    /// Mac menus, in the standard order, plus Controls.
    func buildMainMenu() {
        let main = NSMenu()

        let appMenu = addMenu("Just 690", to: main)
        add("About Just 690", #selector(showAbout), to: appMenu)
        appMenu.addItem(.separator())
        add("Settings…", #selector(showSettings), key: ",", to: appMenu)
        appMenu.addItem(.separator())
        let services = NSMenu(title: "Services")
        appMenu.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Just 690", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                        keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Just 690", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileMenu = addMenu("File", to: main)
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // For the selectable text in Settings and About.
        let editMenu = addMenu("Edit", to: main)
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let controls = addMenu("Controls", to: main)
        add("Play", #selector(toggle), key: "p", to: controls)
        add("Jump to Live", #selector(jumpToLive), key: "l", to: controls)
        controls.addItem(.separator())
        add("Increase Volume", #selector(increaseVolume), key: "\u{F700}", to: controls)   // up arrow
        add("Decrease Volume", #selector(decreaseVolume), key: "\u{F701}", to: controls)   // down arrow
        controls.addItem(.separator())
        add("Show Game Clock", #selector(toggleMode), key: "g", to: controls)

        let windowMenu = addMenu("Window", to: main)
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")

        let helpMenu = addMenu("Help", to: main)
        add("Just 690 Help", #selector(openHelp), key: "?", to: helpMenu)
        helpMenu.addItem(.separator())
        add("Latest Release on GitHub", #selector(openReleases), to: helpMenu)
        add("Report a Problem", #selector(openIssues), to: helpMenu)

        NSApp.mainMenu = main
        NSApp.servicesMenu = services
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    private func addMenu(_ title: String, to main: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    /// Adds an item handled by this class.
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
    }

    var playTitle: String { wantsPlay ? "Pause" : "Play" }

    /// Called as a menu opens: items that switch something say what they will do.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggle): item.title = playTitle
        case #selector(toggleMode): item.title = lcd.mode == .analyzer ? "Show Game Clock" : "Show Analyzer"
        case #selector(increaseVolume): return slider.doubleValue < 1
        case #selector(decreaseVolume): return slider.doubleValue > 0
        default: break
        }
        return true
    }

    // MARK: About and Help

    /// The standard About window. The name, version, icon and copyright come
    /// from Info.plist; this adds the text underneath.
    @objc func showAbout() {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.paragraphSpacing = 6
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: centred,
        ]
        let credits = NSMutableAttributedString(string: """
            Plays \(stationName) and follows the \(teamName) score.
            A fan project, not affiliated with or endorsed by TSN, Bell Media, \
            the NHL, the Montreal Canadiens or Apple.

            """, attributes: plain)
        credits.append(NSAttributedString(string: "Just 690 on GitHub",
                                          attributes: plain.merging([.link: projectPage]) { $1 }))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc func openHelp() { open("#using-it") }
    @objc func openReleases() { open("/releases/latest") }
    @objc func openIssues() { open("/issues") }

    private func open(_ path: String) {
        if let url = URL(string: projectPage.absoluteString + path) { NSWorkspace.shared.open(url) }
    }

    // MARK: Controls

    func setStatus(_ s: String) { lcd.status = s }

    func setPlaying(_ playing: Bool) {
        playButton.symbol = playing ? "pause.fill" : "play.fill"
        playButton.toolTip = playing ? "Pause" : "Play"
        playButton.setAccessibilityLabel(playing ? "Pause" : "Play")
    }

    func updateVolumeIcon() {
        let v = slider.doubleValue
        volumeButton.symbol = v <= 0.001 ? "speaker.slash.fill"
            : v < 0.34 ? "speaker.wave.1.fill"
            : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    @objc func showVolume(_ sender: NSButton) {
        if popover.isShown {
            popover.close()
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }

    @objc func volumeChanged() {
        let v = Float(slider.doubleValue)
        stream.volume = v
        player?.volume = v
        Prefs.volume = slider.doubleValue
        updateVolumeIcon()
    }

    @objc func increaseVolume() { nudgeVolume(by: 0.1) }
    @objc func decreaseVolume() { nudgeVolume(by: -0.1) }

    private func nudgeVolume(by step: Double) {
        slider.doubleValue = min(1, max(0, slider.doubleValue + step))
        volumeChanged()
    }

    @objc func toggleMode() {
        lcd.mode = lcd.mode == .analyzer ? .game : .analyzer
        Prefs.lcdMode = lcd.mode
        if lcd.mode == .game {
            watcher.refresh()
            pollCountdown = 10
        }
        if wantsPlay { startSpectrumTimer() }   // the bars only animate in the analyzer
        updateGameDisplay()
    }

    var showingGame: Bool { lcd.mode == .game }

    func updateGameDisplay() {
        lcd.display = GameDisplay.make(game: watcher.game, loaded: watcher.loaded,
                                       failing: watcher.consecutiveFailures > 0,
                                       lastSuccess: watcher.lastSuccess, now: Date(), timeZone: .current)
    }

    /// A fetch finished (well or badly): redraw, and pull the next fetch
    /// closer if the new situation calls for it (a failure, or a game now live).
    func gameFeedUpdated() {
        let wanted = PollPolicy.interval(game: watcher.game, showingGame: showingGame,
                                         failing: watcher.consecutiveFailures > 0, now: Date())
        pollCountdown = min(pollCountdown, wanted)
        updateGameDisplay()
    }

    func gameTick() {
        let now = Date()
        // Only run the clock on data we still trust.
        watcher.tickSecond(runClock: !GameDisplay.isStale(game: watcher.game, lastSuccess: watcher.lastSuccess, now: now))
        pollCountdown -= 1
        if pollCountdown <= 0 {
            watcher.refresh()
            pollCountdown = PollPolicy.interval(game: watcher.game, showingGame: showingGame,
                                                failing: watcher.consecutiveFailures > 0, now: now)
        }
        updateGameDisplay()
    }

    @objc func toggle() { wantsPlay ? pause() : resume() }

    @objc func jumpToLive() { start() }

    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)   // right-clicking the gadget doesn't
        settings.show(level: window.level)
    }

    // MARK: Diagnostics (shown in Settings)

    func diagnostics() -> [(String, String)] {
        let updated = watcher.lastSuccess.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .medium) }
        return [
            ("Status", lcd.status.isEmpty ? "–" : lcd.status),
            ("Audio engine", useLegacy ? "AVPlayer fallback (no analyzer)" : "Native"),
            ("Stream format", useLegacy ? "–" : stream.formatInfo),
            ("Audio analysed", "\(analyzer.framesSeen.formatted()) frames"),
            ("Last audio error", lastError),
            ("Score feed", watcher.feedName == "league" ? "League-wide (fallback)" : "Team"),
            ("Last score update", updated ?? "never"),
            ("Last score error", watcher.lastError),
        ]
    }

    /// Leaves the AVPlayer fallback and tries the native engine again.
    func retryMainEngine() {
        useLegacy = false
        engineStrikes = 0
        if wantsPlay { start() }
    }

    // MARK: Playback

    /// Connects fresh, at the live edge.
    func start() {
        wantsPlay = true
        generation += 1
        setPlaying(true)
        setStatus("Connecting")
        stopAll()
        analyzer.reset(frameCount: true)
        startSpectrumTimer()
        if useLegacy {
            startLegacy()
        } else {
            stream.volume = Float(slider.doubleValue)
            stream.start(url: aacFeed)
        }
    }

    func stopAll() {
        stream.stop()
        teardownLegacy()
        analyzer.reset()
    }

    func streamStateChanged(_ state: StreamEngine.State) {
        switch state {
        case .buffering:
            if wantsPlay { setStatus("Buffering") }
        case .playing:
            engineStrikes = 0
            failures = 0
            if wantsPlay { setStatus("Live") }
        case .failed(let reason, let hadAudio):
            lastError = reason
            if !hadAudio {
                // Never got sound out of the native engine: after two tries,
                // fall back to AVPlayer so there is at least audio.
                engineStrikes += 1
                if engineStrikes >= 2 { useLegacy = true }
            }
            scheduleRestart()
        }
    }

    func scheduleRestart() {
        guard wantsPlay else { return }
        failures += 1
        generation += 1
        let g = generation
        setStatus("Reconnecting")
        let delay = min(Double(failures) * 2.0, 15.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == g, self.wantsPlay else { return }
            self.start()
        }
    }

    func pause() {
        wantsPlay = false
        generation += 1
        let g = generation
        if useLegacy { player?.pause() } else { stream.pause() }
        analyzer.reset()
        setPlaying(false)
        setStatus("Paused")
        // Let the bars fall, then stop redrawing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.generation == g else { return }
            self.spectrumTimer?.invalidate()
            self.spectrumTimer = nil
            self.lcd.clearBars()
        }
        // A pause longer than a minute drops the connection; resuming then
        // reconnects at the live edge.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self = self, self.generation == g else { return }
            self.stopAll()
        }
    }

    /// A short pause picks up where it left off; otherwise reconnect live.
    func resume() {
        let alive = useLegacy ? (player?.currentItem?.status == .readyToPlay) : stream.active
        guard alive else { start(); return }
        wantsPlay = true
        generation += 1
        setPlaying(true)
        startSpectrumTimer()
        if useLegacy {
            setStatus("Buffering")
            player?.play()
            armLegacyWatchdog()
        } else {
            setStatus("Live")
            stream.resume()
        }
    }

    /// Are the analyzer bars on screen? The 30 fps timer runs only while they are.
    var barsVisible: Bool { lcd.mode == .analyzer && window.occlusionState.contains(.visible) }

    /// Starts (or restarts) the bar animation, or stops it if the bars can't be seen.
    func startSpectrumTimer() {
        spectrumTimer?.invalidate()
        spectrumTimer = nil
        guard barsVisible else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.lcd.push(self.analyzer.snapshot())
        }
        RunLoop.main.add(t, forMode: .common)
        spectrumTimer = t
    }

    // MARK: AVPlayer fallback

    func startLegacy() {
        let url = legacyFeed % 2 == 0 ? aacFeed : hlsFeed
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.volume = Float(slider.doubleValue)
        player = p

        itemObs = item.observe(\.status) { [weak self] item, _ in
            DispatchQueue.main.async {
                if item.status == .failed { self?.legacyFailed() }
            }
        }
        playerObs = p.observe(\.timeControlStatus) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self = self, self.wantsPlay, self.player === p else { return }
                if p.timeControlStatus == .playing {
                    self.failures = 0
                    self.setStatus("Live · basic")
                } else {
                    self.setStatus("Buffering")
                }
            }
        }
        endObs = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item, queue: .main
        ) { [weak self] _ in self?.legacyFailed() }

        p.play()
        armLegacyWatchdog()
    }

    func legacyFailed() {
        guard useLegacy, wantsPlay else { return }
        legacyFeed += 1
        lastError = "AVPlayer could not play the feed"
        teardownLegacy()
        scheduleRestart()
    }

    func armLegacyWatchdog() {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self = self, self.generation == g, self.wantsPlay, self.useLegacy else { return }
            if self.player?.timeControlStatus != .playing { self.legacyFailed() }
        }
    }

    func teardownLegacy() {
        itemObs?.invalidate(); itemObs = nil
        playerObs?.invalidate(); playerObs = nil
        if let o = endObs { NotificationCenter.default.removeObserver(o); endObs = nil }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
