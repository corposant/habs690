import AppKit
import AVFoundation

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var window: NSWindow!
    var playButton: RoundButton!
    var volumeButton: RoundButton!
    var lcd: LCDView!
    var slider: NSSlider!
    let popover = NSPopover()
    var modeItem: NSMenuItem!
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
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Habs690"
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

        // Show the bare logo in the Dock while running. An icon set this way is
        // drawn exactly as given, with no rounded-square plate behind it.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }

        stream.onState = { [weak self] state in self?.streamStateChanged(state) }
        watcher.onUpdate = { [weak self] in self?.gameFeedUpdated() }
        updateGameDisplay()

        if !window.setFrameUsingName("Habs690Window"), let screen = NSScreen.main {
            let v = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: v.maxX - size.width - 20, y: v.maxY - size.height - 20))
        }
        window.setFrameAutosaveName("Habs690Window")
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

    // The red traffic light closes the only window, which quits the gadget.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Clicking the Dock icon brings the gadget back, including from minimised.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Right-click on the gadget.
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Play / Pause", action: #selector(toggle), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Jump to Live", action: #selector(jumpToLive), keyEquivalent: "").target = self
        modeItem = menu.addItem(withTitle: "Show Game Clock", action: #selector(toggleMode), keyEquivalent: "")
        modeItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Habs690", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.delegate = self
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        modeItem.title = lcd.mode == .analyzer ? "Show Game Clock" : "Show Analyzer"
    }

    /// The menu bar shown while the gadget is the active app.
    func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Habs690",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Habs690", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Habs690", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let controlsItem = NSMenuItem()
        let controls = NSMenu(title: "Controls")
        let items = [
            controls.addItem(withTitle: "Play / Pause", action: #selector(toggle), keyEquivalent: "p"),
            controls.addItem(withTitle: "Jump to Live", action: #selector(jumpToLive), keyEquivalent: "l"),
            controls.addItem(withTitle: "Switch Analyzer / Game Clock", action: #selector(toggleMode), keyEquivalent: "g"),
        ]
        for item in items { item.target = self }
        controlsItem.submenu = controls
        main.addItem(controlsItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    // MARK: Controls

    func setStatus(_ s: String) { lcd.status = s }

    func setPlaying(_ playing: Bool) { playButton.symbol = playing ? "pause.fill" : "play.fill" }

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
