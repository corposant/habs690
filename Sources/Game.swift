import Foundation

// MARK: - Canadiens game clock and score (NHL public scoreboard)
//
// Everything in this section is plain logic with the clock and time zone
// passed in, so the self-test (run with --selftest) can exercise it.

struct GameInfo: Equatable {
    var id = 0
    var away = ""
    var home = ""
    var awayScore = 0
    var homeScore = 0
    var state = ""            // FUT, PRE, LIVE, CRIT, FINAL, OFF
    var scheduleState = "OK"  // OK, TBD, PPD, SUSP, CNCL
    var period = 0
    var periodType = "REG"    // REG, OT, SO
    var secondsRemaining = 0
    var running = false
    var intermission = false
    var start: Date?

    var isLive: Bool { state == "LIVE" || state == "CRIT" }
    var isFinal: Bool { state == "FINAL" || state == "OFF" }
    var isCalledOff: Bool { scheduleState == "PPD" || scheduleState == "CNCL" || scheduleState == "SUSP" }

    var periodName: String {
        switch periodType {
        case "SO": return "Shootout"
        case "OT": return period > 4 ? "\(period - 3)OT" : "Overtime"
        default:
            switch period {
            case 1: return "1st"
            case 2: return "2nd"
            case 3: return "3rd"
            default: return "\(period)th"
            }
        }
    }

    var clockText: String {
        let s = max(0, secondsRemaining)
        let seconds = s % 60
        return "\(s / 60):" + (seconds < 10 ? "0" : "") + "\(seconds)"
    }

    /// The line under the score, in the spot iTunes used for "Elapsed Time".
    func detailLine(now: Date, timeZone: TimeZone) -> String {
        if isLive {
            if periodType == "SO" { return "Shootout" }
            if intermission { return "End of \(periodName) · \(clockText)" }
            let suffix = periodType == "REG" ? " Period" : ""
            return "\(periodName)\(suffix) · \(clockText)"
        }
        if isFinal {
            switch periodType {
            case "OT": return "Final · Overtime"
            case "SO": return "Final · Shootout"
            default: return "Final"
            }
        }
        if scheduleState == "PPD" { return "Postponed" }
        if scheduleState == "CNCL" { return "Cancelled" }
        if scheduleState == "SUSP" { return "Suspended" }
        guard let start = start, scheduleState != "TBD" else { return "Time to be announced" }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        if calendar.isDate(start, inSameDayAs: now) {
            f.dateFormat = "h:mm a"
            return (state == "PRE" ? "Pregame · " : "Today · ") + f.string(from: start)
        }
        f.dateFormat = "EEE MMM d · h:mm a"
        return f.string(from: start)
    }

    /// How far through regulation the game is, 0...1.
    var progress: Double {
        if isFinal { return 1 }
        guard isLive else { return 0 }
        if periodType != "REG" { return 1 }
        let done = max(0, period - 1) * 1200 + (intermission ? 1200 : 1200 - min(1200, max(0, secondsRemaining)))
        return min(1, max(0, Double(done) / 3600))
    }

    /// One second of local clock between refreshes.
    mutating func tick() {
        if isLive && running && secondsRemaining > 0 { secondsRemaining -= 1 }
    }
}

enum GameSelector {
    struct Parsed { var game: GameInfo? }
    struct Entry { var date: String; var info: GameInfo }

    /// Reads the feed. nil means the data wasn't a scoreboard at all.
    static func entries(from data: Data) -> (focused: String, games: [Entry])? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let days = root["gamesByDate"] as? [[String: Any]] else { return nil }
        let focused = root["focusedDate"] as? String ?? ""
        let iso = ISO8601DateFormatter()

        var all: [Entry] = []
        for day in days {
            let date = day["date"] as? String ?? ""
            for g in (day["games"] as? [[String: Any]] ?? []) {
                let away = g["awayTeam"] as? [String: Any] ?? [:]
                let home = g["homeTeam"] as? [String: Any] ?? [:]
                let a = away["abbrev"] as? String ?? ""
                let h = home["abbrev"] as? String ?? ""
                guard a == "MTL" || h == "MTL" else { continue }

                var info = GameInfo()
                info.id = g["id"] as? Int ?? 0
                info.away = a
                info.home = h
                info.awayScore = away["score"] as? Int ?? 0
                info.homeScore = home["score"] as? Int ?? 0
                info.state = g["gameState"] as? String ?? ""
                info.scheduleState = g["gameScheduleState"] as? String ?? "OK"
                let descriptor = g["periodDescriptor"] as? [String: Any] ?? [:]
                info.period = descriptor["number"] as? Int ?? (g["period"] as? Int ?? 0)
                info.periodType = descriptor["periodType"] as? String ?? "REG"
                if let clock = g["clock"] as? [String: Any] {
                    info.secondsRemaining = clock["secondsRemaining"] as? Int ?? 0
                    info.running = clock["running"] as? Bool ?? false
                    info.intermission = clock["inIntermission"] as? Bool ?? false
                }
                if let s = g["startTimeUTC"] as? String { info.start = iso.date(from: s) }
                all.append(Entry(date: date, info: info))
            }
        }
        return (focused, all)
    }

    /// Which game to show:
    ///  1. one in progress;
    ///  2. the one on the feed's current date (start time, or final score);
    ///  3. the next one coming up (skipping postponed / cancelled games);
    ///  4. a final from the last day and a half;
    ///  otherwise nothing.
    static func pick(focused: String, games: [Entry], now: Date) -> GameInfo? {
        if let live = games.first(where: { $0.info.isLive }) { return live.info }
        if let today = games.first(where: { $0.date == focused }) { return today.info }

        let earliest = now.addingTimeInterval(-6 * 3600)   // a late start still counts as "next"
        let upcoming = games.filter {
            !$0.info.isFinal && !$0.info.isCalledOff && ($0.info.start ?? .distantPast) > earliest
        }
        if let next = upcoming.min(by: { ($0.info.start ?? .distantFuture) < ($1.info.start ?? .distantFuture) }) {
            return next.info
        }

        let recentCutoff = now.addingTimeInterval(-36 * 3600)
        let finished = games.filter { $0.info.isFinal && ($0.info.start ?? .distantPast) > recentCutoff }
        if let last = finished.max(by: { ($0.info.start ?? .distantPast) < ($1.info.start ?? .distantPast) }) {
            return last.info
        }
        return nil
    }

    static func parse(_ data: Data, now: Date) -> Parsed? {
        guard let feed = entries(from: data) else { return nil }
        return Parsed(game: pick(focused: feed.focused, games: feed.games, now: now))
    }
}

/// Which feed to ask. The Canadiens-only feed is the normal one; the
/// league-wide feed is a temporary stand-in when the team feed misbehaves.
struct FeedPolicy {
    enum Outcome { case ok, networkError, badResponse }
    private(set) var badTeamResponses = 0
    private(set) var leagueUntil: Date?

    func useLeague(now: Date) -> Bool {
        if let until = leagueUntil { return now < until }
        return false
    }

    mutating func record(_ outcome: Outcome, usedLeague: Bool, now: Date) {
        guard !usedLeague else { return }
        switch outcome {
        case .ok:
            badTeamResponses = 0
        case .networkError:
            break   // being offline says nothing about the feed itself
        case .badResponse:
            badTeamResponses += 1
            if badTeamResponses >= 2 {
                leagueUntil = now.addingTimeInterval(15 * 60)
                badTeamResponses = 0
            }
        }
    }
}

enum PollPolicy {
    /// Seconds until the next score fetch.
    static func interval(game: GameInfo?, showingGame: Bool, failing: Bool, now: Date) -> Int {
        if failing { return 15 }
        guard let g = game else { return showingGame ? 120 : 300 }
        if g.isLive { return showingGame ? 10 : 60 }
        if g.state == "PRE" { return showingGame ? 30 : 120 }
        if !g.isFinal, !g.isCalledOff, let start = g.start, start.timeIntervalSince(now) < 15 * 60 {
            return showingGame ? 30 : 120   // puck drop is close (or overdue)
        }
        return showingGame ? 120 : 300
    }
}

struct GameDisplay: Equatable {
    var line1 = "Canadiens"
    var line2 = ""
    var progress = 0.0

    /// Is what we hold too old to present as current?
    static func isStale(game: GameInfo?, lastSuccess: Date?, now: Date) -> Bool {
        guard let last = lastSuccess else { return false }
        let age = now.timeIntervalSince(last)
        guard let g = game else { return age > 900 }
        if g.isLive { return age > 75 }
        if g.state == "PRE" { return age > 300 }
        return age > 900
    }

    static func make(game: GameInfo?, loaded: Bool, failing: Bool, lastSuccess: Date?,
                     now: Date, timeZone: TimeZone) -> GameDisplay {
        var d = GameDisplay()
        guard let g = game else {
            if !loaded {
                d.line2 = failing ? "Score unavailable · retrying" : "Fetching the score…"
            } else {
                d.line2 = "No game on the schedule"
            }
            return d
        }
        if g.isLive || g.isFinal {
            d.line1 = "\(g.away)  \(g.awayScore) – \(g.homeScore)  \(g.home)"
        } else {
            d.line1 = "\(g.away) @ \(g.home)"
        }
        d.line2 = g.detailLine(now: now, timeZone: timeZone)
        d.progress = g.progress
        if let last = lastSuccess, isStale(game: g, lastSuccess: last, now: now) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = timeZone
            f.dateFormat = "h:mm a"
            d.line2 += " · as of " + f.string(from: last)
        }
        return d
    }
}

final class GameWatcher {
    var onUpdate: (() -> Void)?
    private(set) var game: GameInfo?
    private(set) var loaded = false
    private(set) var lastSuccess: Date?
    private(set) var lastError = "none"
    private(set) var consecutiveFailures = 0
    private(set) var feedName = "team"
    private var policy = FeedPolicy()
    private var inFlight = false

    static let teamURL = URL(string: "https://api-web.nhle.com/v1/scoreboard/MTL/now")!
    static let leagueURL = URL(string: "https://api-web.nhle.com/v1/scoreboard/now")!

    func refresh() {
        guard !inFlight else { return }
        inFlight = true
        let league = policy.useLeague(now: Date())
        feedName = league ? "league" : "team"
        var request = URLRequest(url: league ? GameWatcher.leagueURL : GameWatcher.teamURL)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            var parsed: GameSelector.Parsed? = nil
            var outcome = FeedPolicy.Outcome.badResponse
            var problem = "unexpected score data (HTTP \(code))"
            if let error = error {
                outcome = .networkError
                problem = error.localizedDescription
            } else if let data = data, (200...299).contains(code) {
                parsed = GameSelector.parse(data, now: Date())
                if parsed != nil { outcome = .ok }
            }
            let result = parsed
            let finalOutcome = outcome
            let finalProblem = problem
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.inFlight = false
                let now = Date()
                self.policy.record(finalOutcome, usedLeague: league, now: now)
                if let result = result {
                    self.game = result.game
                    self.loaded = true
                    self.lastSuccess = now
                    self.lastError = "none"
                    self.consecutiveFailures = 0
                } else {
                    self.lastError = finalProblem
                    self.consecutiveFailures += 1
                }
                self.onUpdate?()
                // Team feed just struck out: ask the league feed right away.
                if result == nil, !league, self.policy.useLeague(now: now) { self.refresh() }
            }
        }.resume()
    }

    /// Runs the game clock locally between refreshes.
    func tickSecond() {
        game?.tick()
    }
}
