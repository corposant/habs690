import Foundation

// The station's live stream. AAC is what the gadget plays; HLS is only used by
// the AVPlayer fallback.
let aacFeed = URL(string: "https://playerservices.streamtheworld.com/api/livestream-redirect/CKGMAMAAC.aac")!
let hlsFeed = URL(string: "https://playerservices.streamtheworld.com/api/livestream-redirect/CKGMAM_ADP.m3u8")!
