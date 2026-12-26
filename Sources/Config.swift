import Foundation

// The station and the team. Change these to follow someone else.

/// Name shown on the display.
let stationName = "TSN 690 Montréal"

/// The station's live stream. AAC is what the gadget plays; HLS is only used
/// by the AVPlayer fallback.
let aacFeed = URL(string: "https://playerservices.streamtheworld.com/api/livestream-redirect/CKGMAMAAC.aac")!
let hlsFeed = URL(string: "https://playerservices.streamtheworld.com/api/livestream-redirect/CKGMAM_ADP.m3u8")!

/// The NHL team whose games the clock follows: its three-letter code, and the
/// name shown when there is no game to show.
let team = "MTL"
let teamName = "Canadiens"
let teamFeed = URL(string: "https://api-web.nhle.com/v1/scoreboard/\(team)/now")!
let leagueFeed = URL(string: "https://api-web.nhle.com/v1/scoreboard/now")!

/// The project's page, linked from the About window and the Help menu.
let projectPage = URL(string: "https://github.com/corposant/just690")!
