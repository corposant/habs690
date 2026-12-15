import Foundation

// MARK: - Self-test (run the binary with --selftest; the build script does)

final class ResultBox {
    var line = "no answer within 15 s"
    var ok = false
}

enum SelfTest {
    static var failures = 0
    static var count = 0

    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if ok {
            print("  PASS  \(name)")
        } else {
            failures += 1
            print("  FAIL  \(name)\(detail.isEmpty ? "" : "  →  \(detail)")")
        }
    }

    static func equal(_ name: String, _ got: String, _ want: String) {
        check(name, got == want, "got \"\(got)\", wanted \"\(want)\"")
    }

    static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// One game, shaped like the NHL feed (upcoming games carry no score, period or clock).
    static func game(_ id: Int, _ state: String, _ away: String, _ home: String, start: String,
                     score: (Int, Int)? = nil, period: (Int, String)? = nil,
                     clock: (seconds: Int, running: Bool, intermission: Bool)? = nil,
                     schedule: String = "OK") -> [String: Any] {
        var a: [String: Any] = ["abbrev": away]
        var h: [String: Any] = ["abbrev": home]
        if let s = score { a["score"] = s.0; h["score"] = s.1 }
        var g: [String: Any] = ["id": id, "gameState": state, "gameScheduleState": schedule,
                                "startTimeUTC": start, "awayTeam": a, "homeTeam": h]
        if let p = period {
            g["period"] = p.0
            g["periodDescriptor"] = ["number": p.0, "periodType": p.1, "maxRegulationPeriods": 3] as [String: Any]
        }
        if let c = clock {
            let mm = c.seconds / 60, ss = c.seconds % 60
            g["clock"] = ["timeRemaining": "\(mm < 10 ? "0" : "")\(mm):\(ss < 10 ? "0" : "")\(ss)",
                          "secondsRemaining": c.seconds, "running": c.running,
                          "inIntermission": c.intermission] as [String: Any]
        }
        return g
    }

    static func feed(focused: String, _ days: [(String, [[String: Any]])]) -> Data {
        let root: [String: Any] = [
            "focusedDate": focused,
            "gamesByDate": days.map { ["date": $0.0, "games": $0.1] as [String: Any] },
        ]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    static func one(_ g: [String: Any], focused: String = "2026-12-14", now: Date) -> GameInfo? {
        GameSelector.parse(feed(focused: focused, [("2026-12-14", [g])]), now: now)?.game
    }

    static func run() -> Int32 {
        let tz = TimeZone(secondsFromGMT: -5 * 3600)!          // fixed, so results don't depend on this Mac
        let now = date("2026-12-14T20:00:00Z")                 // 3:00 PM at UTC-5
        let tonight = "2026-12-15T00:30:00Z"                   // 7:30 PM at UTC-5

        func show(_ g: GameInfo?, loaded: Bool = true, failing: Bool = false,
                  fetched: Date? = nil, at: Date? = nil) -> GameDisplay {
            let t = at ?? now
            return GameDisplay.make(game: g, loaded: loaded, failing: failing,
                                    lastSuccess: fetched ?? t, now: t, timeZone: tz)
        }

        print("Wording and clock")
        let live = one(game(533, "LIVE", "EDM", "MTL", start: tonight, score: (2, 3), period: (2, "REG"),
                            clock: (265, true, false)), now: now)
        equal("live: score line", show(live).line1, "EDM  2 – 3  MTL")
        equal("live: period and clock", show(live).line2, "2nd Period · 4:25")
        check("live: progress bar position", abs(show(live).progress - 2135.0 / 3600.0) < 0.0001, "\(show(live).progress)")

        let inter = one(game(533, "LIVE", "EDM", "MTL", start: tonight, score: (1, 0), period: (1, "REG"),
                             clock: (754, true, true)), now: now)
        equal("intermission wording", show(inter).line2, "End of 1st · 12:34")
        check("intermission: bar sits on the period mark", abs(show(inter).progress - 1.0 / 3.0) < 0.0001)

        let ot = one(game(533, "LIVE", "EDM", "MTL", start: tonight, score: (3, 3), period: (4, "OT"),
                          clock: (180, true, false)), now: now)
        equal("overtime wording", show(ot).line2, "Overtime · 3:00")
        check("overtime: bar is full", show(ot).progress == 1)

        let ot2 = one(game(533, "LIVE", "EDM", "MTL", start: tonight, score: (3, 3), period: (5, "OT"),
                           clock: (1199, true, false)), now: now)
        equal("playoff double overtime wording", show(ot2).line2, "2OT · 19:59")

        let so = one(game(533, "LIVE", "EDM", "MTL", start: tonight, score: (3, 3), period: (5, "SO"),
                          clock: (0, false, false)), now: now)
        equal("shootout wording", show(so).line2, "Shootout")

        let crit = one(game(533, "CRIT", "EDM", "MTL", start: tonight, score: (2, 3), period: (3, "REG"),
                            clock: (59, true, false)), now: now)
        equal("final-minutes state counts as live", show(crit).line2, "3rd Period · 0:59")

        let finalReg = one(game(533, "OFF", "EDM", "MTL", start: tonight, score: (2, 3), period: (3, "REG")), now: now)
        equal("final", show(finalReg).line2, "Final")
        equal("final: score line", show(finalReg).line1, "EDM  2 – 3  MTL")
        check("final: bar is full", show(finalReg).progress == 1)
        let finalOT = one(game(533, "FINAL", "ANA", "MTL", start: tonight, score: (4, 3), period: (4, "OT")), now: now)
        equal("final in overtime", show(finalOT).line2, "Final · Overtime")
        let finalSO = one(game(533, "OFF", "ANA", "MTL", start: tonight, score: (4, 3), period: (5, "SO")), now: now)
        equal("final in a shootout", show(finalSO).line2, "Final · Shootout")

        let fut = one(game(533, "FUT", "EDM", "MTL", start: tonight), now: now)
        equal("upcoming today: matchup line", show(fut).line1, "EDM @ MTL")
        equal("upcoming today: start time", show(fut).line2, "Today · 7:30 PM")
        check("upcoming: missing score reads as 0, bar empty", fut?.awayScore == 0 && show(fut).progress == 0)
        let pre = one(game(533, "PRE", "EDM", "MTL", start: tonight), now: now)
        equal("pregame", show(pre).line2, "Pregame · 7:30 PM")
        let later = one(game(559, "FUT", "MTL", "BUF", start: "2026-12-19T00:30:00Z"), now: now)
        equal("upcoming another day", show(later).line2, "Fri Dec 18 · 7:30 PM")
        let ppd = one(game(559, "FUT", "MTL", "BUF", start: tonight, schedule: "PPD"), now: now)
        equal("postponed", show(ppd).line2, "Postponed")
        let tbd = one(game(559, "FUT", "MTL", "BUF", start: tonight, schedule: "TBD"), now: now)
        equal("time not announced", show(tbd).line2, "Time to be announced")

        var ticking = live!
        ticking.tick()
        check("clock ticks down a second", ticking.secondsRemaining == 264)
        var stopped = live!
        stopped.running = false
        stopped.tick()
        check("clock holds at a whistle", stopped.secondsRemaining == 265)
        var zero = live!
        zero.secondsRemaining = 0
        zero.tick()
        check("clock never goes below zero", zero.secondsRemaining == 0)

        print("Stale and missing data")
        equal("live data 2 minutes old is marked",
              show(live, fetched: now.addingTimeInterval(-120)).line2, "2nd Period · 4:25 · as of 2:58 PM")
        equal("live data 30 seconds old is not marked",
              show(live, fetched: now.addingTimeInterval(-30)).line2, "2nd Period · 4:25")
        equal("upcoming game 10 minutes old is not marked",
              show(later, fetched: now.addingTimeInterval(-600)).line2, "Fri Dec 18 · 7:30 PM")
        equal("upcoming game 20 minutes old is marked",
              show(later, fetched: now.addingTimeInterval(-1200)).line2, "Fri Dec 18 · 7:30 PM · as of 2:40 PM")
        equal("before the first answer", GameDisplay.make(game: nil, loaded: false, failing: false,
              lastSuccess: nil, now: now, timeZone: tz).line2, "Fetching the score…")
        equal("first fetch failed", GameDisplay.make(game: nil, loaded: false, failing: true,
              lastSuccess: nil, now: now, timeZone: tz).line2, "Score unavailable · retrying")
        equal("nothing scheduled", show(nil).line2, "No game on the schedule")
        check("garbage is rejected", GameSelector.parse(Data("not json".utf8), now: now) == nil)
        check("JSON that isn't a scoreboard is rejected", GameSelector.parse(Data("{\"a\":1}".utf8), now: now) == nil)

        print("Which game is shown")
        // Shaped like the real Canadiens feed on 2026-12-14.
        func schedule(_ tonightGame: [String: Any], extra: [(String, [[String: Any]])] = []) -> [(String, [[String: Any]])] {
            [("2026-12-08", [game(486, "OFF", "VGK", "MTL", start: "2026-12-09T00:00:00Z", score: (5, 3), period: (3, "REG"))]),
             ("2026-12-10", [game(500, "OFF", "ANA", "MTL", start: "2026-12-11T00:00:00Z", score: (4, 3), period: (4, "OT"))]),
             ("2026-12-12", [game(515, "OFF", "MTL", "CBJ", start: "2026-12-12T18:00:00Z", score: (5, 2), period: (3, "REG"))]),
             ("2026-12-14", [tonightGame]),
             ("2026-12-18", [game(559, "FUT", "MTL", "BUF", start: "2026-12-19T00:30:00Z")]),
             ("2026-12-19", [game(573, "FUT", "MTL", "MIN", start: "2026-12-20T00:00:00Z")])] + extra
        }
        func pick(_ focused: String, _ days: [(String, [[String: Any]])], at: String) -> Int {
            GameSelector.parse(feed(focused: focused, days), now: date(at))?.game?.id ?? -1
        }
        let futTonight = game(533, "FUT", "EDM", "MTL", start: tonight)
        let liveTonight = game(533, "LIVE", "EDM", "MTL", start: tonight, score: (2, 3), period: (2, "REG"), clock: (265, true, false))
        let doneTonight = game(533, "OFF", "EDM", "MTL", start: tonight, score: (2, 3), period: (3, "REG"))

        check("afternoon of game day: tonight's game", pick("2026-12-14", schedule(futTonight), at: "2026-12-14T20:00:00Z") == 533)
        check("during the game: the live game", pick("2026-12-14", schedule(liveTonight), at: "2026-12-15T01:30:00Z") == 533)
        check("after the game, same feed day: tonight's final", pick("2026-12-14", schedule(doneTonight), at: "2026-12-15T04:00:00Z") == 533)
        check("next feed day: moves on to the next game", pick("2026-12-15", schedule(doneTonight), at: "2026-12-15T15:00:00Z") == 559)
        check("game still live after the feed day rolls over: stays on it", pick("2026-12-15", schedule(liveTonight), at: "2026-12-15T05:30:00Z") == 533)
        check("day of the next game: that game", pick("2026-12-18", schedule(doneTonight), at: "2026-12-18T15:00:00Z") == 559)

        var postponed = schedule(doneTonight)
        postponed[4] = ("2026-12-18", [game(559, "FUT", "MTL", "BUF", start: "2026-12-19T00:30:00Z", schedule: "PPD")])
        check("postponed game is skipped for the next one", pick("2026-12-15", postponed, at: "2026-12-15T15:00:00Z") == 573)

        let endOfList = Array(schedule(doneTonight).prefix(4))
        check("nothing upcoming, final from last night: shows that final", pick("2026-12-15", endOfList, at: "2026-12-15T10:30:00Z") == 533)
        check("nothing upcoming, last final days old: shows no game", pick("2026-12-18", endOfList, at: "2026-12-18T15:00:00Z") == -1)

        let leagueDay: [(String, [[String: Any]])] = [("2026-12-14", [
            game(530, "LIVE", "TOR", "BOS", start: "2026-12-15T00:00:00Z", score: (1, 1), period: (2, "REG"), clock: (600, true, false)),
            futTonight,
        ])]
        check("league-wide feed: other teams' games are ignored", pick("2026-12-14", leagueDay, at: "2026-12-14T20:00:00Z") == 533)
        let noHabs: [(String, [[String: Any]])] = [("2026-12-14", [
            game(530, "LIVE", "TOR", "BOS", start: "2026-12-15T00:00:00Z", score: (1, 1), period: (2, "REG"), clock: (600, true, false)),
        ])]
        check("league-wide feed with no Canadiens game: shows no game", pick("2026-12-14", noHabs, at: "2026-12-14T20:00:00Z") == -1)

        print("Refresh timing")
        check("live, game view: every 10 s", PollPolicy.interval(game: live, showingGame: true, failing: false, now: now) == 10)
        check("live, analyzer view: every 60 s", PollPolicy.interval(game: live, showingGame: false, failing: false, now: now) == 60)
        check("pregame, game view: every 30 s", PollPolicy.interval(game: pre, showingGame: true, failing: false, now: now) == 30)
        check("hours before the game: every 2 min", PollPolicy.interval(game: fut, showingGame: true, failing: false, now: now) == 120)
        check("10 minutes before puck drop: every 30 s",
              PollPolicy.interval(game: fut, showingGame: true, failing: false, now: date("2026-12-15T00:20:00Z")) == 30)
        check("start time passed but not live yet: every 30 s",
              PollPolicy.interval(game: fut, showingGame: true, failing: false, now: date("2026-12-15T00:40:00Z")) == 30)
        check("final: every 2 min", PollPolicy.interval(game: finalReg, showingGame: true, failing: false, now: now) == 120)
        check("after a failed fetch: retry in 15 s", PollPolicy.interval(game: fut, showingGame: false, failing: true, now: now) == 15)

        print("Feed fallback")
        var policy = FeedPolicy()
        policy.record(.networkError, usedLeague: false, now: now)
        policy.record(.networkError, usedLeague: false, now: now)
        policy.record(.networkError, usedLeague: false, now: now)
        check("being offline never switches feeds", !policy.useLeague(now: now))
        policy.record(.badResponse, usedLeague: false, now: now)
        check("one bad answer does not switch feeds", !policy.useLeague(now: now))
        policy.record(.ok, usedLeague: false, now: now)
        policy.record(.badResponse, usedLeague: false, now: now)
        check("a good answer in between resets the count", !policy.useLeague(now: now))
        policy.record(.badResponse, usedLeague: false, now: now)
        check("two bad answers in a row switch to the league feed", policy.useLeague(now: now))
        policy.record(.badResponse, usedLeague: true, now: now)
        check("still on the league feed 10 minutes later", policy.useLeague(now: now.addingTimeInterval(600)))
        check("back to the Canadiens feed after 15 minutes", !policy.useLeague(now: now.addingTimeInterval(901)))

        print(failures == 0 ? "Self-test: all \(count) checks passed." : "Self-test: \(failures) of \(count) checks FAILED.")
        return failures == 0 ? 0 : 1
    }

    /// Fetches the real feeds once and prints what the display would show right now.
    static func liveCheck() -> Int32 {
        var worst: Int32 = 0
        for (name, url) in [("Canadiens feed", GameWatcher.teamURL), ("League feed", GameWatcher.leagueURL)] {
            let done = DispatchSemaphore(value: 0)
            let box = ResultBox()
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            URLSession.shared.dataTask(with: request) { data, response, error in
                defer { done.signal() }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if let error = error { box.line = "error: \(error.localizedDescription)"; return }
                guard let data = data, let parsed = GameSelector.parse(data, now: Date()) else {
                    box.line = "HTTP \(code), but not a scoreboard this gadget understands"
                    return
                }
                let now = Date()
                let d = GameDisplay.make(game: parsed.game, loaded: true, failing: false,
                                         lastSuccess: now, now: now, timeZone: .current)
                box.line = "HTTP \(code), \(data.count / 1024) KB  →  \"\(d.line1)\"  /  \"\(d.line2)\""
                box.ok = true
            }.resume()
            _ = done.wait(timeout: .now() + 15)
            print("  \(box.ok ? "OK  " : "FAIL")  \(name): \(box.line)")
            if !box.ok { worst = 1 }
        }
        return worst
    }
}
