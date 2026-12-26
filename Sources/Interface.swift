import AppKit

// MARK: - The look: an iTunes 5/6 mini player, carried forward

let lcdInk = NSColor(srgbRed: 0.15, green: 0.16, blue: 0.12, alpha: 1)

/// Pale platinum body.
final class ChassisView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: NSColor(white: 0.95, alpha: 1), ending: NSColor(white: 0.82, alpha: 1))?
            .draw(in: bounds, angle: -90)
        NSColor(white: 1, alpha: 0.9).setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

/// Round transport-style button.
final class RoundButton: NSButton {
    var symbol = "play.fill" { didSet { needsDisplay = true } }
    var glyphSize: CGFloat = 13

    override var mouseDownCanMoveWindow: Bool { false }

    // The focus ring for keyboard navigation follows the circle.
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
        let top = isHighlighted ? NSColor(white: 0.74, alpha: 1) : NSColor(white: 1.0, alpha: 1)
        let bottom = isHighlighted ? NSColor(white: 0.84, alpha: 1) : NSColor(white: 0.86, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: circle, angle: -90)
        NSColor(white: 0.42, alpha: 1).setStroke()
        circle.lineWidth = 0.75
        circle.stroke()

        let cfg = NSImage.SymbolConfiguration(pointSize: glyphSize, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(white: 0.22, alpha: 1)]))
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?
            .withSymbolConfiguration(cfg) {
            let s = img.size
            img.draw(in: NSRect(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2,
                                width: s.width, height: s.height))
        }
    }
}

/// The little round button at the left of the display that flips its view.
final class ToggleDot: NSButton {
    override var mouseDownCanMoveWindow: Bool { false }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 11
        let r = NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        let circle = NSBezierPath(ovalIn: r)
        lcdInk.withAlphaComponent(0.85).setStroke()
        circle.lineWidth = 1
        circle.stroke()
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: r.midX - 1.6, y: r.midY + 2.8))
        tri.line(to: NSPoint(x: r.midX + 2.6, y: r.midY))
        tri.line(to: NSPoint(x: r.midX - 1.6, y: r.midY - 2.8))
        tri.close()
        lcdInk.withAlphaComponent(0.85).setFill()
        tri.fill()
    }
}

/// A transparent layer over the display that holds only the analyzer bars, so
/// the 30 fps updates repaint the bars and leave the paper and text cached.
/// It also speaks for the whole display, which is drawn rather than made of
/// text fields, so VoiceOver has something to read.
private final class BarsView: NSView {
    var drawer: (() -> Void)?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the display
    override func draw(_ dirtyRect: NSRect) { drawer?() }

    var spokenText: (() -> String)?
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { spokenText?() }
}

/// The paper-and-ink display: spectrum analyzer or game clock.
final class LCDView: NSView {
    enum Mode: Int { case analyzer = 0, game = 1 }

    var mode: Mode = .analyzer { didSet { needsDisplay = true; bars.needsDisplay = true } }
    var status = "" { didSet { needsDisplay = true } }
    var display = GameDisplay() { didSet { if display != oldValue { needsDisplay = true } } }
    var onToggle: (() -> Void)?

    private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var peaks = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private let toggle = ToggleDot(frame: .zero)
    private let bars = BarsView(frame: .zero)
    // Made once: creating a colour per segment per frame was a quarter of the drawing time.
    private static let segmentLit = lcdInk.withAlphaComponent(0.88).cgColor
    private static let segmentUnlit = lcdInk.withAlphaComponent(0.08).cgColor
    private var litRects: [CGRect] = []
    private var unlitRects: [CGRect] = []

    override var mouseDownCanMoveWindow: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        toggle.frame = NSRect(x: 4, y: (frame.height - 22) / 2, width: 22, height: 22)
        toggle.title = ""
        toggle.isBordered = false
        toggle.target = self
        toggle.action = #selector(toggleClicked)
        toggle.toolTip = "Switch between the analyzer and the game clock"
        toggle.setAccessibilityLabel("Switch between the analyzer and the game clock")
        bars.frame = bounds
        bars.autoresizingMask = [.width, .height]
        bars.drawer = { [unowned self] in if self.mode == .analyzer { self.drawBars() } }
        bars.spokenText = { [unowned self] in self.spokenText }
        addSubview(bars)   // under the toggle dot, which is added next
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggleClicked() { onToggle?() }

    /// What the display says, in words, for VoiceOver.
    private var spokenText: String {
        guard mode == .game else { return "\(stationName), \(status)" }
        var parts = [display.line1, display.line2]
        if !display.powerPlay.isEmpty { parts.append("\(display.powerPlay) power play") }
        if display.inShootout {
            for name in [display.away, display.home] {
                let goals = display.shootout.filter { $0.team == name && $0.goal }.count
                parts.append("\(name) shootout goals: \(goals)")
            }
        }
        parts += [display.line3, display.footer]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Bars rise quickly, fall gradually, and leave a slow-falling peak mark.
    func push(_ target: [Float]) {
        for i in 0..<levels.count {
            let t = i < target.count ? target[i] : 0
            if t > levels[i] {
                levels[i] += (t - levels[i]) * 0.6
            } else {
                levels[i] = max(t, levels[i] - 0.06)
            }
            peaks[i] = max(levels[i], peaks[i] - 0.012)
        }
        if mode == .analyzer { bars.needsDisplay = true }
    }

    func clearBars() {
        levels = [Float](repeating: 0, count: levels.count)
        peaks = levels
        bars.needsDisplay = true
    }

    private func text(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat,
                      in rect: NSRect, align: NSTextAlignment, kern: CGFloat = 0) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
            .foregroundColor: lcdInk.withAlphaComponent(alpha),
            .paragraphStyle: p,
            .kern: kern,
        ]
        (s as NSString).draw(in: rect, withAttributes: attrs)
    }

    override func draw(_ dirtyRect: NSRect) {
        let H = bounds.height
        let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)

        // Paper.
        NSGraphicsContext.saveGraphicsState()
        panel.addClip()
        NSGradient(starting: NSColor(srgbRed: 0.875, green: 0.890, blue: 0.795, alpha: 1),
                   ending: NSColor(srgbRed: 0.805, green: 0.825, blue: 0.715, alpha: 1))?
            .draw(in: bounds, angle: -90)
        // Recessed: a soft shadow under the top lip.
        NSGradient(starting: NSColor(white: 0, alpha: 0.16), ending: NSColor(white: 0, alpha: 0))?
            .draw(in: NSRect(x: 0, y: H - 5, width: bounds.width, height: 5), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        NSColor(srgbRed: 0.40, green: 0.42, blue: 0.34, alpha: 1).setStroke()
        panel.lineWidth = 1
        panel.stroke()

        let cx: CGFloat = 30
        let cw = bounds.width - cx - 12

        switch mode {
        case .analyzer: drawAnalyzer(cx: cx, cw: cw, H: H)
        case .game: drawGame(cx: cx, cw: cw, H: H)
        }
    }

    private func drawAnalyzer(cx: CGFloat, cw: CGFloat, H: CGFloat) {
        text(stationName, size: 10, weight: .semibold, alpha: 0.92,
             in: NSRect(x: cx, y: H - 18, width: cw * 0.62, height: 13), align: .left)
        let live = status == "Live"
        text((live ? "● " : "") + status.uppercased(), size: 8, weight: .semibold, alpha: 0.7,
             in: NSRect(x: cx + cw * 0.5, y: H - 17, width: cw * 0.5, height: 11), align: .right, kern: 0.7)
    }

    /// Segmented ink columns; unlit segments stay faintly visible, like LCD
    /// ghosting. Drawn into `bars`, in two fills, one per colour.
    private func drawBars() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cx: CGFloat = 30
        let cw = bounds.width - cx - 12
        let n = levels.count
        let gap: CGFloat = 3
        let w = (cw - gap * CGFloat(n - 1)) / CGFloat(n)
        let segments = 13
        let pitch: CGFloat = 2
        let segH: CGFloat = 1.25
        let baseY: CGFloat = 7

        litRects.removeAll(keepingCapacity: true)
        unlitRects.removeAll(keepingCapacity: true)
        for i in 0..<n {
            let x = cx + CGFloat(i) * (w + gap)
            let lit = Int((levels[i] * Float(segments)).rounded())
            let peak = min(segments - 1, Int(peaks[i] * Float(segments)))
            for s in 0..<segments {
                let on = s < lit || (s == peak && peaks[i] > 0.04)
                let r = CGRect(x: x, y: baseY + CGFloat(s) * pitch, width: w, height: segH)
                if on { litRects.append(r) } else { unlitRects.append(r) }
            }
        }
        ctx.setFillColor(LCDView.segmentUnlit)
        ctx.fill(unlitRects)
        ctx.setFillColor(LCDView.segmentLit)
        ctx.fill(litRects)
    }

    private func drawGame(cx: CGFloat, cw: CGFloat, H: CGFloat) {
        if !display.line3.isEmpty && !display.twoLines {
            drawThreeLines(cx: cx, cw: cw, H: H)
            return
        }
        // With no bottom row, the two lines drop to sit in the middle.
        let drop: CGFloat = display.twoLines ? 7 : 0
        let line1 = NSRect(x: cx, y: H - 20 - drop, width: cw, height: 15)
        text(display.line1, size: 12, weight: .semibold, alpha: 0.95, in: line1, align: .center)
        if !display.powerPlay.isEmpty { drawPowerPlayTag(beside: line1) }
        text(display.line2, size: 9.5, weight: .medium, alpha: 0.75,
             in: NSRect(x: cx, y: H - 33 - drop, width: cw, height: 12), align: .center)

        // The bottom row: shootout marks, a line of text, or the progress bar.
        if display.twoLines {
            return
        } else if display.inShootout {
            drawShootout(cx: cx, cw: cw)
        } else if !display.footer.isEmpty {
            text(display.footer, size: 9, weight: .medium, alpha: 0.75,
                 in: NSRect(x: cx, y: 5, width: cw, height: 12), align: .center)
        } else {
            drawProgress(cx: cx, cw: cw)
        }
    }

    /// A small outlined "PP" tag, like the iTunes Store's HD and CLEAN tags,
    /// just outside the name of the team on the power play.
    private func drawPowerPlayTag(beside line: NSRect) {
        let scoreFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let scoreWidth = (display.line1 as NSString).size(withAttributes: [.font: scoreFont]).width
        let label = NSAttributedString(string: "PP", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .bold),
            .foregroundColor: lcdInk.withAlphaComponent(0.95),
            .kern: 0.35,
        ])
        let gap: CGFloat = 7, padding: CGFloat = 2.5, height: CGFloat = 10
        let labelSize = label.size()
        let width = ceil(labelSize.width + padding * 2)
        let onLeft = display.powerPlay == display.away
        guard onLeft || display.powerPlay == display.home else { return }
        let x = onLeft ? line.midX - scoreWidth / 2 - gap - width : line.midX + scoreWidth / 2 + gap
        // Centred on the capitals of the team name.
        let tag = NSRect(x: x, y: line.minY + 2.5, width: width, height: height)

        let box = NSBezierPath(roundedRect: tag.insetBy(dx: 0.45, dy: 0.45), xRadius: 2, yRadius: 2)
        lcdInk.withAlphaComponent(0.95).setStroke()
        box.lineWidth = 0.9
        box.stroke()
        label.draw(at: NSPoint(x: tag.midX - labelSize.width / 2 + 0.2, y: tag.midY - labelSize.height / 2))
    }

    /// Three lines of text (before a game: teams, records, start time), spaced
    /// evenly: the gaps above, between and below the lines' capitals match.
    private func drawThreeLines(cx: CGFloat, cw: CGFloat, H: CGFloat) {
        let lines: [(String, CGFloat, NSFont.Weight, CGFloat)] = [
            (display.line1, 12, .semibold, 0.95),
            (display.line2, 9.5, .medium, 0.75),
            (display.line3, 9.5, .medium, 0.75),
        ]
        let fonts = lines.map { NSFont.monospacedDigitSystemFont(ofSize: $0.1, weight: $0.2) }
        let space = (H - fonts.reduce(0) { $0 + $1.capHeight }) / CGFloat(lines.count + 1)
        var capTop = H - space
        for (line, font) in zip(lines, fonts) {
            let baseline = capTop - font.capHeight
            // draw(in:) puts the first baseline one ascender below the rect's top.
            let h = ceil(font.ascender - font.descender) + 1
            let rect = NSRect(x: cx, y: baseline + font.ascender - h, width: cw, height: h)
            text(line.0, size: line.1, weight: line.2, alpha: line.3, in: rect, align: .center)
            capTop = baseline - space
        }
    }

    /// One mark per shootout attempt, away team on the left: a filled circle
    /// for a goal, a cross for a miss, an empty circle for a shot still to come.
    private func drawShootout(cx: CGFloat, cw: CGFloat) {
        let maxRounds = 7   // what fits; a longer shootout shows its latest rounds
        let away = display.shootout.filter { $0.team == display.away }
        let home = display.shootout.filter { $0.team == display.home }
        let rounds = max(3, away.count, home.count)
        let shown = min(rounds, maxRounds)
        let first = rounds - shown

        let d: CGFloat = 6, pitch: CGFloat = 9, labelW: CGFloat = 24, between: CGFloat = 14
        let groupW = labelW + CGFloat(shown) * pitch - (pitch - d)
        var x = cx + (cw - (groupW * 2 + between)) / 2
        let y: CGFloat = 8

        for (abbrev, attempts) in [(display.away, away), (display.home, home)] {
            text(abbrev, size: 8, weight: .semibold, alpha: 0.8,
                 in: NSRect(x: x, y: y - 3, width: labelW, height: 11), align: .left)
            for i in 0..<shown {
                let r = NSRect(x: x + labelW + CGFloat(i) * pitch, y: y, width: d, height: d)
                let round = first + i
                if round >= attempts.count {
                    lcdInk.withAlphaComponent(0.4).setStroke()
                    let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
                    ring.lineWidth = 0.8
                    ring.stroke()
                } else if attempts[round].goal {
                    lcdInk.withAlphaComponent(0.9).setFill()
                    NSBezierPath(ovalIn: r).fill()
                } else {
                    lcdInk.withAlphaComponent(0.75).setStroke()
                    let cross = NSBezierPath()
                    cross.move(to: NSPoint(x: r.minX + 0.5, y: r.minY + 0.5))
                    cross.line(to: NSPoint(x: r.maxX - 0.5, y: r.maxY - 0.5))
                    cross.move(to: NSPoint(x: r.minX + 0.5, y: r.maxY - 0.5))
                    cross.line(to: NSPoint(x: r.maxX - 0.5, y: r.minY + 0.5))
                    cross.lineWidth = 1.1
                    cross.stroke()
                }
            }
            x += groupW + between
        }
    }

    private func drawProgress(cx: CGFloat, cw: CGFloat) {
        let progress = CGFloat(min(1, max(0, display.progress)))

        // iTunes' progress capsule and diamond playhead, tracking the game.
        let bw: CGFloat = min(150, cw)
        let bx = cx + (cw - bw) / 2
        let bar = NSRect(x: bx, y: 8, width: bw, height: 6)
        let capsule = NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3)

        NSGraphicsContext.saveGraphicsState()
        capsule.addClip()
        lcdInk.withAlphaComponent(0.85).setFill()
        NSRect(x: bx, y: bar.minY, width: bw * progress, height: bar.height).fill()
        // Period marks at the one-third and two-thirds points.
        for third in [CGFloat(1) / 3, CGFloat(2) / 3] where third > progress {
            lcdInk.withAlphaComponent(0.45).setFill()
            NSRect(x: bx + bw * third - 0.4, y: bar.minY, width: 0.8, height: bar.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        lcdInk.withAlphaComponent(0.85).setStroke()
        capsule.lineWidth = 0.8
        capsule.stroke()

        let px = bx + bw * progress
        let py = bar.midY
        let half: CGFloat = 4.5
        let diamond = NSBezierPath()
        diamond.move(to: NSPoint(x: px, y: py + half))
        diamond.line(to: NSPoint(x: px + half, y: py))
        diamond.line(to: NSPoint(x: px, y: py - half))
        diamond.line(to: NSPoint(x: px - half, y: py))
        diamond.close()
        lcdInk.setFill()
        diamond.fill()
        NSColor(srgbRed: 0.84, green: 0.86, blue: 0.755, alpha: 1).setStroke()
        diamond.lineWidth = 0.8
        diamond.stroke()
    }
}
