import Foundation

// MARK: - Game clock and score (NHL public scoreboard)
//
// Everything up to GameWatcher is plain logic with the clock and time zone
// passed in; GameWatcher does the fetching.

private let posix = Locale(identifier: "en_US_POSIX")
private let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = posix
    f.dateFormat = "h:mm a"
    return f
}()
private let dayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = posix
    f.dateFormat = "EEE MMM d"
    return f
}()

/// "7:00 PM EST": a time with the abbreviation of the zone it is shown in.
private func clockTime(_ date: Date, in timeZone: TimeZone) -> String {
    timeFormatter.timeZone = timeZone
    let zone = timeZone.abbreviation(for: date).map { " " + $0 } ?? ""
    return timeFormatter.string(from: date) + zone
}

/// The gadget's day runs from 5 AM to 5 AM local time, so that a late game
/// still belongs to the evening it started on. Returns that day as yyyymmdd.
func gameDay(of date: Date, in timeZone: TimeZone) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let c = calendar.dateComponents([.year, .month, .day], from: date.addingTimeInterval(-5 * 3600))
    return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
}

/// Where a playoff series stands.
struct Series: Equatable {
    var round = ""          // R1, R2, ECF, WCF, SCF
    var gameNumber = 0
    var neededToWin = 4
    var topSeed = ""
    var topWins = 0
    var bottomSeed = ""
    var bottomWins = 0

    /// "MTL leads 3–2", "Tied 2–2", "MTL wins 4–2".
    var status: String {
        if topWins == bottomWins { return "Tied \(topWins)–\(bottomWins)" }
        let topAhead = topWins > bottomWins
        let leader = topAhead ? topSeed : bottomSeed
        let high = max(topWins, bottomWins), low = min(topWins, bottomWins)
        return "\(leader) \(high >= neededToWin ? "wins" : "leads") \(high)–\(low)"
    }

    /// "R1 · Game 6 · Tied 3–3"
    var summary: String {
        [round, gameNumber > 0 ? "Game \(gameNumber)" : "", status].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One shootout attempt.
struct ShootoutAttempt: Equatable {
    var team = ""
    var goal = false
}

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
    var awayRecord = ""       // "16-12-6"; the feed only gives it before a game
    var homeRecord = ""
    var series: Series?
    var shootout: [ShootoutAttempt] = []
    /// The team on a power play, or "" at even strength (4 on 4 included).
    var powerPlay = ""

    var isLive: Bool { state == "LIVE" || state == "CRIT" }
    var isFinal: Bool { state == "FINAL" || state == "OFF" }
    var isCalledOff: Bool { scheduleState == "PPD" || scheduleState == "CNCL" || scheduleState == "SUSP" }
    var isUpcoming: Bool { !isLive && !isFinal }
    var inShootout: Bool { periodType == "SO" && !isUpcoming }

    var periodName: String {
        switch periodType {
        case "SO": return "Shootout"
        case "OT": return period > 4 ? "\(period - 3)OT" : "Overtime"   // playoffs: 2OT, 3OT, …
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

    /// The intermission countdown, in whole minutes rounded up, so it can't
    /// be mistaken for the game clock.
    var resumesText: String {
        "\((max(0, secondsRemaining) + 59) / 60)m"
    }

    /// The line under the score, in the spot iTunes used for "Elapsed Time".
    func detailLine(now: Date, timeZone: TimeZone) -> String {
        if isLive {
            if periodType == "SO" { return "Shootout" }
            // A playoff line also carries the series, so it uses the short
            // period name to leave room.
            var line: String
            if intermission {
                // Written out, not as a clock. A playoff line drops "Resumes"
                // to leave room for the series.
                line = "End of \(periodName) · "
                if secondsRemaining <= 0 { line += "Resuming" }
                else { line += (series == nil ? "Resumes " : "") + resumesText }
            } else {
                line = periodType == "REG" && series == nil ? "\(periodName) Period" : periodName
                line += " · \(clockText)"
            }
            if let series = series { line += " · Gm \(series.gameNumber) · \(series.status)" }
            return line
        }
        if isFinal {
            switch periodType {
            case "OT": return "Final · \(periodName)"
            case "SO": return "Final · Shootout"
            default: return "Final"
            }
        }
        if scheduleState == "PPD" { return "Postponed" }
        if scheduleState == "CNCL" { return "Cancelled" }
        if scheduleState == "SUSP" { return "Suspended" }
        guard let start = start, scheduleState != "TBD" else { return "Time to be announced" }

        let time = clockTime(start, in: timeZone)
        if gameDay(of: start, in: timeZone) == gameDay(of: now, in: timeZone) {
            return (state == "PRE" ? "Pregame · " : "Today · ") + time
        }
        dayFormatter.timeZone = timeZone
        return dayFormatter.string(from: start) + " · " + time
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
    /// Reads one club's games out of the feed. nil means the data wasn't a
    /// scoreboard at all.
    static func games(from data: Data, for club: String = team) -> [GameInfo]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let days = root["gamesByDate"] as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()

        var all: [GameInfo] = []
        for day in days {
            for g in (day["games"] as? [[String: Any]] ?? []) {
                let away = g["awayTeam"] as? [String: Any] ?? [:]
                let home = g["homeTeam"] as? [String: Any] ?? [:]
                let a = away["abbrev"] as? String ?? ""
                let h = home["abbrev"] as? String ?? ""
                guard a == club || h == club else { continue }

                var info = GameInfo()
                info.id = g["id"] as? Int ?? 0
                info.away = a
                info.home = h
                info.awayScore = away["score"] as? Int ?? 0
                info.homeScore = home["score"] as? Int ?? 0
                info.awayRecord = away["record"] as? String ?? ""
                info.homeRecord = home["record"] as? String ?? ""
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
                info.powerPlay = powerPlayTeam(g["situation"] as? [String: Any])
                if let s = g["seriesStatus"] as? [String: Any] {
                    info.series = Series(round: s["seriesAbbrev"] as? String ?? "",
                                         gameNumber: s["gameNumberOfSeries"] as? Int ?? 0,
                                         neededToWin: s["neededToWin"] as? Int ?? 4,
                                         topSeed: s["topSeedTeamAbbrev"] as? String ?? "",
                                         topWins: s["topSeedWins"] as? Int ?? 0,
                                         bottomSeed: s["bottomSeedTeamAbbrev"] as? String ?? "",
                                         bottomWins: s["bottomSeedWins"] as? Int ?? 0)
                }
                all.append(info)
            }
        }
        return all
    }

    /// Which team has the man advantage. The feed sends `situation` only
    /// while the strength isn't the usual five on five, and marks the team
    /// on the power play with "PP". Without that mark, the skater counts in
    /// situationCode (away goalie, away skaters, home skaters, home goalie)
    /// decide, but only with both goalies in, so an empty net isn't taken
    /// for a power play.
    static func powerPlayTeam(_ situation: [String: Any]?) -> String {
        guard let situation = situation else { return "" }
        let away = situation["awayTeam"] as? [String: Any] ?? [:]
        let home = situation["homeTeam"] as? [String: Any] ?? [:]
        func marked(_ side: [String: Any]) -> Bool {
            (side["situationDescriptions"] as? [String] ?? []).contains("PP")
        }
        let awayPP = marked(away), homePP = marked(home)
        if awayPP != homePP { return (awayPP ? away : home)["abbrev"] as? String ?? "" }
        if awayPP { return "" }

        let digits = (situation["situationCode"] as? String ?? "").compactMap { $0.wholeNumberValue }
        guard digits.count == 4, digits[0] == 1, digits[3] == 1, digits[1] != digits[2] else { return "" }
        return (digits[1] > digits[2] ? away : home)["abbrev"] as? String ?? ""
    }

    /// Reads the shootout attempts, in order, out of a game's "landing" data.
    static func shootout(from data: Data) -> [ShootoutAttempt]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let summary = root["summary"] as? [String: Any] else { return nil }
        // The attempts are under summary.shootout.events.
        let shots = ((summary["shootout"] as? [String: Any])?["events"] as? [[String: Any]] ?? [])
            .sorted { ($0["sequence"] as? Int ?? 0) < ($1["sequence"] as? Int ?? 0) }
        return shots.map { shot in
            let abbrev = (shot["teamAbbrev"] as? [String: Any])?["default"] as? String ?? ""
            return ShootoutAttempt(team: abbrev, goal: (shot["result"] as? String) == "goal")
        }
    }

    /// Which game to show. The day changes at 5 AM local time (see `gameDay`).
    ///  1. a game in progress;
    ///  2. today's game: its start time before, its score during and after;
    ///  3. the last finished game, which stays up until the next game day;
    ///  4. with no finished game in the feed, the next one coming up;
    ///  otherwise nothing.
    static func pick(_ games: [GameInfo], now: Date, timeZone: TimeZone) -> GameInfo? {
        if let live = games.first(where: { $0.isLive }) { return live }

        let today = gameDay(of: now, in: timeZone)
        if let game = games.first(where: { g in g.start.map { gameDay(of: $0, in: timeZone) == today } ?? false }) {
            return game
        }

        let finished = games.filter { $0.isFinal && ($0.start ?? .distantFuture) <= now }
        if let last = finished.max(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }) {
            return last
        }

        let upcoming = games.filter { $0.isUpcoming && !$0.isCalledOff && ($0.start ?? .distantPast) > now }
        return upcoming.min(by: { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) })
    }
}

/// Which feed to ask. The team's own feed is the normal one; the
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
    var line1 = teamName
    var line2 = ""
    var progress = 0.0
    /// Text shown in place of the progress bar: the series around a playoff
    /// game. Empty means draw the bar, unless there is no bottom row.
    var footer = ""
    /// Before a game with records: line2 holds the records and the start time
    /// moves to this bottom line, in place of the progress bar.
    var line3 = ""
    /// Before a game without records there is nothing for the bar to show,
    /// so the display is just the two lines.
    var twoLines = false
    /// In a shootout the attempts are drawn in place of the progress bar.
    var inShootout = false
    var shootout: [ShootoutAttempt] = []
    var away = ""
    var home = ""
    /// The team on a power play, tagged "PP" beside its name; "" for none.
    var powerPlay = ""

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
        var detail = g.detailLine(now: now, timeZone: timeZone)
        if let last = lastSuccess, isStale(game: g, lastSuccess: last, now: now) {
            timeFormatter.timeZone = timeZone
            detail += " · as of " + timeFormatter.string(from: last)
        }
        d.line2 = detail
        d.progress = g.progress
        d.away = g.away
        d.home = g.home
        if g.isLive, !g.inShootout { d.powerPlay = g.powerPlay }
        if g.inShootout {
            d.inShootout = true
            d.shootout = g.shootout
        } else if !g.isLive, let series = g.series {
            d.footer = series.summary
        } else if g.isUpcoming, !g.isCalledOff, !g.awayRecord.isEmpty, !g.homeRecord.isEmpty {
            // "TOR @ MTL" / "12-20-6 · 18-12-7" / "Today · 6:00 PM CST"
            d.line2 = "\(g.awayRecord) · \(g.homeRecord)"
            d.line3 = detail
        } else if g.isUpcoming {
            d.twoLines = true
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

    private var games: [GameInfo] = []
    // Shootout attempts for one game, fetched separately from the scoreboard.
    private var shootoutGame = 0
    private var shootout: [ShootoutAttempt] = []
    private var shootoutComplete = false
    private var shootoutInFlight = false

    func refresh() {
        guard !inFlight else { return }
        inFlight = true
        let league = policy.useLeague(now: Date())
        feedName = league ? "league" : "team"

        fetch(league ? leagueFeed : teamFeed) { [weak self] data, problem in
            guard let self = self else { return }
            self.inFlight = false
            let now = Date()
            let parsed = data.flatMap { GameSelector.games(from: $0) }
            let outcome: FeedPolicy.Outcome = parsed != nil ? .ok : (data == nil ? .networkError : .badResponse)
            self.policy.record(outcome, usedLeague: league, now: now)
            if let parsed = parsed {
                self.games = parsed
                self.loaded = true
                self.lastSuccess = now
                self.lastError = "none"
                self.consecutiveFailures = 0
                self.choose(now: now)
                self.refreshShootoutIfNeeded()
            } else {
                self.lastError = problem ?? "unexpected score data"
                self.consecutiveFailures += 1
            }
            self.onUpdate?()
            // Team feed just struck out: ask the league feed right away.
            if parsed == nil, !league, self.policy.useLeague(now: now) { self.refresh() }
        }
    }

    /// Call once a second. Runs a live game's clock locally between
    /// refreshes; otherwise re-chooses the game, so the 5 AM switch to the
    /// day's game happens on time and not at the next fetch.
    func tickSecond(runClock: Bool) {
        if game?.isLive == true {
            if runClock { game?.tick() }
        } else if loaded {
            choose(now: Date())
        }
    }

    private func choose(now: Date) {
        game = GameSelector.pick(games, now: now, timeZone: .current)
        if let id = game?.id, id == shootoutGame { game?.shootout = shootout }
    }

    /// The scoreboard says a game is in a shootout but not how it is going;
    /// the attempts come from the game's own feed. Asked on every refresh
    /// while the shootout is on, and once more when the game is final.
    private func refreshShootoutIfNeeded() {
        guard let g = game, g.inShootout, !shootoutInFlight else { return }
        if g.id != shootoutGame {
            shootoutGame = g.id
            shootout = []
            shootoutComplete = false
        }
        guard !shootoutComplete, let url = URL(string: "https://api-web.nhle.com/v1/gamecenter/\(g.id)/landing") else { return }
        let id = g.id, final = g.isFinal
        shootoutInFlight = true
        fetch(url) { [weak self] data, _ in
            guard let self = self else { return }
            self.shootoutInFlight = false
            guard id == self.shootoutGame, let attempts = data.flatMap({ GameSelector.shootout(from: $0) }) else { return }
            self.shootout = attempts
            self.shootoutComplete = final && !attempts.isEmpty
            if self.game?.id == id { self.game?.shootout = attempts }
            self.onUpdate?()
        }
    }

    /// GETs a feed and answers on the main thread with the data, or with nil
    /// data when nothing usable came back. `problem` describes a failure; a
    /// network failure has no data at all, a bad answer has empty data.
    private func fetch(_ url: URL, completion: @escaping (_ data: Data?, _ problem: String?) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let result: (Data?, String?)
            if let error = error {
                result = (nil, error.localizedDescription)
            } else if let data = data, (200...299).contains(code) {
                result = (data, "unexpected score data")
            } else {
                result = (Data(), "unexpected score data (HTTP \(code))")
            }
            DispatchQueue.main.async { completion(result.0, result.1) }
        }.resume()
    }
}
