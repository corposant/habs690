import Foundation

// MARK: - Self-test (./build.sh --test)
//
// Checks the game clock logic against real past games. Each case rebuilds a
// game the way the NHL feeds reported it (ids, scores, periods, start times,
// records, series and shootout attempts are the real values) and compares
// the two display lines and the bottom row with what they should read.
// Cases marked "constructed" put a real game back into a state the feed no
// longer shows, such as the middle of an overtime.

enum SelfTest {
    private static var failures = 0
    private static var count = 0

    private static func check(_ name: String, _ got: String, _ want: String) {
        count += 1
        if got == want {
            print("PASS  \(name)")
        } else {
            failures += 1
            print("FAIL  \(name)\n        got:  \(got)\n        want: \(want)")
        }
    }

    private static func check(_ name: String, _ ok: Bool) {
        check(name, ok ? "true" : "false", "true")
    }

    private static let zone = TimeZone(identifier: "America/Toronto")!
    private static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// One game in the scoreboard feed's shape.
    private static func game(_ id: Int, _ away: String, _ home: String, start: String, state: String,
                             score: (Int, Int)? = nil, period: (Int, String)? = nil,
                             clock: (seconds: Int, running: Bool, intermission: Bool)? = nil,
                             situation: [String: Any]? = nil,
                             records: (String, String)? = nil,
                             series: (round: String, game: Int, top: String, topWins: Int,
                                      bottom: String, bottomWins: Int)? = nil) -> [String: Any] {
        var a: [String: Any] = ["abbrev": away], h: [String: Any] = ["abbrev": home]
        if let score = score { a["score"] = score.0; h["score"] = score.1 }
        if let records = records { a["record"] = records.0; h["record"] = records.1 }
        var g: [String: Any] = ["id": id, "gameType": series == nil ? 2 : 3, "gameState": state,
                                "gameScheduleState": "OK", "startTimeUTC": start,
                                "awayTeam": a, "homeTeam": h]
        if let period = period {
            g["period"] = period.0
            g["periodDescriptor"] = ["number": period.0, "periodType": period.1, "maxRegulationPeriods": 3] as [String: Any]
        }
        if let clock = clock {
            g["clock"] = ["secondsRemaining": clock.seconds, "running": clock.running,
                          "inIntermission": clock.intermission] as [String: Any]
        }
        if let situation = situation { g["situation"] = situation }
        if let s = series {
            g["seriesStatus"] = ["round": 1, "seriesAbbrev": s.round, "neededToWin": 4,
                                 "gameNumberOfSeries": s.game,
                                 "topSeedTeamAbbrev": s.top, "topSeedWins": s.topWins,
                                 "bottomSeedTeamAbbrev": s.bottom, "bottomSeedWins": s.bottomWins] as [String: Any]
        }
        return g
    }

    private static func feed(_ games: [[String: Any]]) -> Data {
        let day: [String: Any] = ["date": "", "games": games]
        return try! JSONSerialization.data(withJSONObject: ["gamesByDate": [day]])
    }

    /// A game's "landing" data with its shootout, as (team, result) in order.
    private static func landing(_ shots: [(String, String)]) -> Data {
        let events = shots.enumerated().map { i, shot -> [String: Any] in
            ["sequence": i + 1, "teamAbbrev": ["default": shot.0], "result": shot.1]
        }
        return try! JSONSerialization.data(withJSONObject: ["summary": ["shootout": ["events": events]]])
    }

    /// Parses one game for `club` and builds its display at `now`.
    private static func display(_ g: [String: Any], club: String, now: String,
                                shootout: Data? = nil) -> GameDisplay {
        guard var info = GameSelector.games(from: feed([g]), for: club)?.first else { return GameDisplay() }
        if let shootout = shootout { info.shootout = GameSelector.shootout(from: shootout) ?? [] }
        return GameDisplay.make(game: info, loaded: true, failing: false, lastSuccess: date(now),
                                now: date(now), timeZone: zone)
    }

    private static func marks(_ d: GameDisplay) -> String {
        func row(_ club: String) -> String {
            club + " " + d.shootout.filter { $0.team == club }.map { $0.goal ? "●" : "✕" }.joined()
        }
        return d.inShootout ? row(d.away) + " | " + row(d.home) : "no shootout"
    }

    static func run() -> Int32 {
        // MARK: Overtime and shootouts, regular season

        // ANA 4 @ MTL 3, Dec 10 2026, decided in overtime.
        var d = display(game(2026020500, "ANA", "MTL", start: "2026-12-11T00:00:00Z", state: "OFF",
                             score: (4, 3), period: (4, "OT")), club: "MTL", now: "2026-12-11T04:00:00Z")
        check("OT final: score", d.line1, "ANA  4 – 3  MTL")
        check("OT final: line", d.line2, "Final · Overtime")
        check("OT final: bottom row is the bar", d.footer.isEmpty && !d.inShootout)

        // The same game with 2:14 left in overtime (constructed).
        d = display(game(2026020500, "ANA", "MTL", start: "2026-12-11T00:00:00Z", state: "LIVE",
                         score: (3, 3), period: (4, "OT"), clock: (134, true, false)),
                    club: "MTL", now: "2026-12-11T02:40:00Z")
        check("OT live: line", d.line2, "Overtime · 2:14")

        // ...and in the break before overtime (constructed).
        d = display(game(2026020500, "ANA", "MTL", start: "2026-12-11T00:00:00Z", state: "LIVE",
                         score: (3, 3), period: (3, "REG"), clock: (60, true, true)),
                    club: "MTL", now: "2026-12-11T02:35:00Z")
        check("End of regulation: line", d.line2, "End of 3rd · Resumes 1m")

        // Mid-intermission, 10:01 left: minutes round up (constructed).
        d = display(game(2026020500, "ANA", "MTL", start: "2026-12-11T00:00:00Z", state: "LIVE",
                         score: (1, 0), period: (2, "REG"), clock: (601, true, true)),
                    club: "MTL", now: "2026-12-11T01:30:00Z")
        check("Intermission: line", d.line2, "End of 2nd · Resumes 11m")

        // Intermission clock run out, play not yet started (constructed).
        d = display(game(2026020500, "ANA", "MTL", start: "2026-12-11T00:00:00Z", state: "LIVE",
                         score: (1, 0), period: (2, "REG"), clock: (0, false, true)),
                    club: "MTL", now: "2026-12-11T01:40:00Z")
        check("Intermission over: line", d.line2, "End of 2nd · Resuming")

        // PIT 2 @ TBL 1, Dec 12 2026, shootout. TBL shot first; Crosby won it.
        let pitTbl = landing([("TBL", "save"), ("PIT", "save"), ("TBL", "save"), ("PIT", "goal"), ("TBL", "save")])
        d = display(game(2026020516, "PIT", "TBL", start: "2026-12-12T20:30:00Z", state: "OFF",
                         score: (2, 1), period: (5, "SO")), club: "TBL", now: "2026-12-13T00:00:00Z",
                    shootout: pitTbl)
        check("Shootout final: score", d.line1, "PIT  2 – 1  TBL")
        check("Shootout final: line", d.line2, "Final · Shootout")
        check("Shootout final: marks", marks(d), "PIT ✕● | TBL ✕✕✕")

        // The same shootout after three shots (constructed).
        d = display(game(2026020516, "PIT", "TBL", start: "2026-12-12T20:30:00Z", state: "LIVE",
                         score: (1, 1), period: (5, "SO"), clock: (0, false, false)),
                    club: "TBL", now: "2026-12-12T23:20:00Z",
                    shootout: landing([("TBL", "save"), ("PIT", "save"), ("TBL", "save")]))
        check("Shootout live: line", d.line2, "Shootout")
        check("Shootout live: marks", marks(d), "PIT ✕ | TBL ✕✕")

        // ...and before the first shot: the row shows, with nothing filled in.
        d = display(game(2026020516, "PIT", "TBL", start: "2026-12-12T20:30:00Z", state: "LIVE",
                         score: (1, 1), period: (5, "SO"), clock: (0, false, false)),
                    club: "TBL", now: "2026-12-12T23:18:00Z")
        check("Shootout live, no shots yet: marks", marks(d), "PIT  | TBL ")

        // FLA 5 @ DET 4, Dec 12 2026, shootout. Lundell won it.
        d = display(game(2026020521, "FLA", "DET", start: "2026-12-13T00:00:00Z", state: "OFF",
                         score: (5, 4), period: (5, "SO")), club: "DET", now: "2026-12-13T04:00:00Z",
                    shootout: landing([("DET", "save"), ("FLA", "save"), ("DET", "save"), ("FLA", "goal"), ("DET", "save")]))
        check("Shootout final 2: marks", marks(d), "FLA ✕● | DET ✕✕✕")

        // MARK: Playoffs (2026, first round)

        // DAL 4 @ MIN 3, Apr 22, game 3, won in the second overtime.
        d = display(game(2025030163, "DAL", "MIN", start: "2026-04-23T01:30:00Z", state: "OFF",
                         score: (4, 3), period: (5, "OT"),
                         series: ("R1", 3, "DAL", 2, "MIN", 1)), club: "MIN", now: "2026-04-23T06:00:00Z")
        check("2OT final: line", d.line2, "Final · 2OT")
        check("2OT final: series", d.footer, "R1 · Game 3 · DAL leads 2–1")

        // The same game with 7:50 left in the second overtime (constructed).
        d = display(game(2025030163, "DAL", "MIN", start: "2026-04-23T01:30:00Z", state: "LIVE",
                         score: (3, 3), period: (5, "OT"), clock: (470, true, false),
                         series: ("R1", 3, "DAL", 1, "MIN", 1)), club: "MIN", now: "2026-04-23T05:20:00Z")
        check("2OT live: line", d.line2, "2OT · 7:50 · Gm 3 · Tied 1–1")
        check("2OT live: bottom row is the bar", d.footer.isEmpty)

        // ...and had it reached a fourth overtime (constructed).
        d = display(game(2025030163, "DAL", "MIN", start: "2026-04-23T01:30:00Z", state: "LIVE",
                         score: (3, 3), period: (7, "OT"), clock: (1200, false, false),
                         series: ("R1", 3, "DAL", 1, "MIN", 1)), club: "MIN", now: "2026-04-23T07:30:00Z")
        check("4OT live: line", d.line2, "4OT · 20:00 · Gm 3 · Tied 1–1")

        // A playoff game in regulation (constructed from the same game).
        d = display(game(2025030163, "DAL", "MIN", start: "2026-04-23T01:30:00Z", state: "LIVE",
                         score: (1, 2), period: (2, "REG"), clock: (754, true, false),
                         series: ("R1", 3, "DAL", 1, "MIN", 1)), club: "MIN", now: "2026-04-23T02:40:00Z")
        check("Playoff regulation: line", d.line2, "2nd · 12:34 · Gm 3 · Tied 1–1")

        // TBL 1 @ MTL 0, May 1, game 6, overtime: series tied.
        d = display(game(2025030126, "TBL", "MTL", start: "2026-05-01T23:00:00Z", state: "OFF",
                         score: (1, 0), period: (4, "OT"),
                         series: ("R1", 6, "TBL", 3, "MTL", 3)), club: "MTL", now: "2026-05-02T03:00:00Z")
        check("Playoff OT final: line", d.line2, "Final · Overtime")
        check("Playoff OT final: series", d.footer, "R1 · Game 6 · Tied 3–3")

        // MTL 2 @ TBL 1, May 3, game 7: series over.
        d = display(game(2025030127, "MTL", "TBL", start: "2026-05-03T23:00:00Z", state: "OFF",
                         score: (2, 1), period: (3, "REG"),
                         series: ("R1", 7, "TBL", 3, "MTL", 4)), club: "MTL", now: "2026-05-04T03:00:00Z")
        check("Game 7 final: line", d.line2, "Final")
        check("Game 7 final: series", d.footer, "R1 · Game 7 · MTL wins 4–3")

        // Game 7 that morning (constructed): the series before it.
        d = display(game(2025030127, "MTL", "TBL", start: "2026-05-03T23:00:00Z", state: "FUT",
                         series: ("R1", 7, "TBL", 3, "MTL", 3)), club: "MTL", now: "2026-05-03T14:00:00Z")
        check("Game 7 morning: matchup", d.line1, "MTL @ TBL")
        check("Game 7 morning: start time", d.line2.hasPrefix("Today · 7:00 PM"))
        check("Game 7 morning: series", d.footer, "R1 · Game 7 · Tied 3–3")

        // MARK: Which game shows, and when (Canadiens, December 2026)

        let atCBJ = game(2026020515, "MTL", "CBJ", start: "2026-12-12T18:00:00Z", state: "OFF",
                         score: (5, 2), period: (3, "REG"))
        let edm = game(2026020533, "EDM", "MTL", start: "2026-12-15T00:30:00Z", state: "FUT",
                       records: ("24-7-4", "16-12-6"))
        let edmFinal = game(2026020533, "EDM", "MTL", start: "2026-12-15T00:30:00Z", state: "OFF",
                            score: (2, 3), period: (3, "REG"))
        let atBUF = game(2026020559, "MTL", "BUF", start: "2026-12-19T00:30:00Z", state: "FUT",
                         records: ("16-12-6", "14-13-5"))

        func shown(_ games: [[String: Any]], at now: String) -> String {
            let all = GameSelector.games(from: feed(games), for: "MTL") ?? []
            return GameSelector.pick(all, now: date(now), timeZone: zone).map { String($0.id) } ?? "none"
        }
        let before = [atCBJ, edm, atBUF], after = [atCBJ, edmFinal, atBUF]
        check("Off day (Dec 13, noon): last final stays", shown(before, at: "2026-12-13T17:00:00Z"), "2026020515")
        check("Game day, 4:59 AM: still the last final", shown(before, at: "2026-12-14T09:59:00Z"), "2026020515")
        check("Game day, 5:00 AM: today's game", shown(before, at: "2026-12-14T10:00:00Z"), "2026020533")
        check("After the game, 3:00 AM: its final", shown(after, at: "2026-12-15T08:00:00Z"), "2026020533")
        check("Next morning, 5:00 AM: final stays", shown(after, at: "2026-12-15T10:00:00Z"), "2026020533")
        check("Two days later: final stays", shown(after, at: "2026-12-17T17:00:00Z"), "2026020533")
        check("Next game day, 4:59 AM: final stays", shown(after, at: "2026-12-18T09:59:00Z"), "2026020533")
        check("Next game day, 5:00 AM: that day's game", shown(after, at: "2026-12-18T10:00:00Z"), "2026020559")

        d = display(edm, club: "MTL", now: "2026-12-14T10:00:00Z")
        check("Game day: matchup with records", d.line1, "(24-7-4) EDM @ MTL (16-12-6)")
        check("Game day: local start time", d.line2.hasPrefix("Today · 7:30 PM"))
        check("Game day: time zone shown", d.line2.count > "Today · 7:30 PM".count)
        check("Game day: records kept for styling", d.awayRecord == "(24-7-4)" && d.homeRecord == "(16-12-6)")
        check("Game day: no third line", d.twoLines && d.footer.isEmpty)

        // FLA 0 @ PHI 2, Dec 14, as the feed showed it during the second period.
        d = display(game(2026020532, "FLA", "PHI", start: "2026-12-15T00:00:00Z", state: "LIVE",
                         score: (0, 2), period: (2, "REG"), clock: (753, true, false)),
                    club: "PHI", now: "2026-12-15T01:00:00Z")
        check("Live: score", d.line1, "FLA  0 – 2  PHI")
        check("Live: line", d.line2, "2nd Period · 12:33")

        // MARK: Power plays (MTL @ BUF, Dec 18 2026, as the feed showed them)

        func situation(_ code: String, pp: String? = nil) -> [String: Any] {
            let digits = code.compactMap { $0.wholeNumberValue }
            var away: [String: Any] = ["abbrev": "MTL", "strength": digits[1]]
            var home: [String: Any] = ["abbrev": "BUF", "strength": digits[2]]
            if pp == "MTL" { away["situationDescriptions"] = ["PP"] }
            if pp == "BUF" { home["situationDescriptions"] = ["PP"] }
            return ["awayTeam": away, "homeTeam": home, "situationCode": code, "secondsRemaining": 47]
        }
        func atBuffalo(_ situation: [String: Any]?, state: String = "LIVE", intermission: Bool = false) -> GameDisplay {
            display(game(2026020559, "MTL", "BUF", start: "2026-12-19T00:30:00Z", state: state,
                         score: (2, 1), period: (3, "REG"), clock: (871, !intermission, intermission),
                         situation: situation), club: "MTL", now: "2026-12-19T02:40:00Z")
        }
        check("Five on five: no tag", atBuffalo(nil).powerPlay, "")
        check("4 on 4: no tag", atBuffalo(situation("1441")).powerPlay, "")
        check("Canadiens power play: tag on MTL", atBuffalo(situation("1541", pp: "MTL")).powerPlay, "MTL")
        // Constructed from the same game.
        check("Sabres power play: tag on BUF", atBuffalo(situation("1451", pp: "BUF")).powerPlay, "BUF")
        check("Power play, no PP mark: skaters decide", atBuffalo(situation("1351")).powerPlay, "BUF")
        check("Empty net is not a power play", atBuffalo(situation("0651")).powerPlay, "")
        check("Power play into intermission: tag stays",
              atBuffalo(situation("1541", pp: "MTL"), intermission: true).powerPlay, "MTL")
        check("Final: no tag", atBuffalo(situation("1541", pp: "MTL"), state: "OFF").powerPlay, "")
        check("Power play: score line unchanged", atBuffalo(situation("1541", pp: "MTL")).line1, "MTL  2 – 1  BUF")

        print("\n\(count - failures) of \(count) checks passed.")
        return failures == 0 ? 0 : 1
    }
}
