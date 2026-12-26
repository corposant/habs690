# Just 690

A tiny floating macOS gadget that plays the TSN 690 Montreal live radio stream.
One click, one station, light on your Mac. It is styled after the iTunes 5/6
mini player, and its display switches between a spectrum analyzer and the
Canadiens game clock and score.

A personal project for fellow fans. Download it from
[Releases](https://github.com/corposant/just690/releases), or build it from
source on your own Mac. See [Install](#install).


<img width="601" height="342" alt="The gadget showing the spectrum analyzer" src="https://github.com/user-attachments/assets/59ac3135-fc6e-46ac-b582-a32f58724cd2" />

<img width="543" height="279" alt="The gadget showing the score" src="https://github.com/user-attachments/assets/d115a46d-1a94-44ff-8586-640d6de720c1" />

## Install

### Download

1. Get `Just690-<version>.zip` from the latest
   [release](https://github.com/corposant/just690/releases).
2. Double-click it to unzip, and drag `Just 690.app` into your Applications
   folder.
3. Open it. The app is signed and notarized by Apple, so it opens without a
   warning. Playback starts straight away.

It runs on macOS 12 or later, on Apple silicon or Intel. It has only been
tested on one Mac, on macOS 27.

**Update:** download the new zip and replace the app in Applications.

### Build from source

**You need**

- macOS 12 or later.
- Apple's Command Line Tools, for the Swift compiler: `xcode-select --install`
- A network connection, for the stream and the scoreboard.

**Build and install**

```
git clone https://github.com/corposant/just690.git
cd just690
./build.sh
```

Or download the source of a [release](https://github.com/corposant/just690/releases),
unzip it, and run `./build.sh` in that folder.

`build.sh` compiles everything in `Sources/`, installs `Just 690.app` into
`~/Applications` (replacing any earlier copy) and launches it. Playback starts
straight away. `./build.sh --no-install` only compiles, into `build/Just690`.

**Update:** `git pull`, then `./build.sh` again. It stops the running gadget,
replaces the app and relaunches it. If you have the app under its old name,
Habs690, `build.sh` moves that copy to the Trash, and Just 690 keeps its
settings.

**Uninstall:** quit the gadget, drag `Just 690.app` to the Trash (from
Applications, or `~/Applications` if you built it),
and optionally clear its saved settings:

```
defaults delete io.github.corposant.just690
```

## Using it

| Control | What it does |
|---|---|
| Red traffic light, or ⌘W | Quits the gadget |
| Yellow traffic light | Minimises it to the Dock |
| Green traffic light | Disabled; the window is a fixed size |
| Play / pause button, or Space | Pauses and resumes the stream |
| Speaker button | Opens a pop-up volume slider |
| Small round button at the left of the display | Switches between the analyzer and the game clock |
| Drag anywhere else | Moves the gadget |
| Right-click | Play/Pause, Jump to Live, the view switch, Settings, Quit |

- By default the gadget floats above other windows and appears on every
  desktop. Both can be turned off in Settings.
- It has a Dock icon while running. Clicking it brings the gadget forward, or
  back from minimised.
- While it is the active app, the menu bar has the usual Mac menus. The
  gadget's own commands are under Controls: Play / Pause (⌘P), Jump to Live
  (⌘L), volume up and down (⌘↑ and ⌘↓) and the view switch (⌘G). Settings is
  ⌘, and the Help menu opens this page.
- Right-clicking the Dock icon also has Play / Pause and Jump to Live.
- VoiceOver reads the buttons and what the display shows.
- If the sound output changes (say, you plug in headphones), the gadget may
  reconnect, which takes a few seconds.
- It remembers its position, volume and which view was showing.
- **Pause:** a pause under a minute resumes where it left off, so you are that
  far behind live. A longer pause drops the connection and resumes at the
  live edge. "Jump to Live" catches up at any time.
- The traffic lights are grey until you click or hover over the gadget, as
  with any inactive window.

### Settings

Open with ⌘, or from the right-click menu.

- **Keep the gadget above other windows.** On by default.
- **Show the gadget on every desktop.** On by default.
- **Start playing when the gadget opens.** On by default. Off, it opens
  paused.
- **Diagnostics.** A live readout of the playback status, which audio engine
  is running, the stream format, how much audio the analyzer has seen, the
  last audio error, which score feed is in use, and when the score was last
  fetched or why it failed. "Copy Diagnostics" puts it on the clipboard, and
  "Retry Main Audio Engine" leaves the `AVPlayer` fallback without a relaunch.

### The game clock view

The gadget's day runs from 5 AM to 5 AM in your local time.

| When | Top line | Second line | Bottom row |
|---|---|---|---|
| No game today | Last game's final score | `Final` | Full progress bar |
| Game day, from 5 AM | `CAR @ MTL` | Both teams' records | `Today · 7:00 PM EST` |
| About 30 minutes before the start | `CAR @ MTL` | Both teams' records | `Pregame · 7:00 PM EST` |
| During the game | `CAR  2 – 1  MTL` | `2nd Period · 12:34` | Progress bar |
| Intermission | The score | `End of 2nd · Resumes 11m` | Progress bar |
| Overtime | The score | `Overtime · 3:10` | Full progress bar |
| Shootout | The score | `Shootout` | One mark per shot |
| After the game, until 5 AM | The final score | `Final`, `Final · Overtime` or `Final · Shootout` | Full progress bar, or the shootout marks |

- **The last score stays** until the next game day, however many days away
  that is. At 5 AM on a game day the display switches to that day's game.
- **Start times** are in your Mac's time zone, with its abbreviation.
- **Progress bar:** its diamond tracks how far through regulation the game
  is. The marks on the bar are the intermissions.
- **Power play:** a small outlined `PP` tag sits just outside the name of
  the team with the man advantage, for as long as the NHL feed reports it
  (through an intermission too). Nothing shows at even strength, 4 on 4, or
  when a goalie is pulled for an extra attacker.
- **Shootout marks:** away team on the left, home on the right. A filled
  circle is a goal, a cross is a miss, an empty circle is a shot still to
  come. Past seven rounds, the latest seven are shown.
- **Playoffs:** before and after a game the bottom row shows the series, as
  in `R1 · Game 6 · Tied 3–3`. During the game the series moves up to the
  second line: `2OT · 12:34 · Gm 6 · MTL leads 3–2`. Overtime periods count
  up for as long as the game runs: `Overtime`, `2OT`, `3OT`, `4OT`.
- **Nothing in the feed:** "No game on the schedule".
- **Spoilers:** the score usually changes before you hear the goal call,
  because the radio stream runs behind real time.
- **Stale data:** if a live score is more than 75 seconds old, the clock stops
  ticking and the line gains "· as of" and the time it was last fetched.

## Components

Everything is in `Sources/`. There are no third-party dependencies; it uses
only Apple's frameworks (AppKit, AVFoundation, AudioToolbox, Accelerate).

| File | What it holds |
|---|---|
| `main.swift` | Entry point. Starts the app, or with `--selftest` checks the game clock. |
| `Config.swift` | The station's name and stream addresses, the team, and the scoreboard addresses. |
| `StreamEngine.swift` | The audio path: downloads the AAC stream, parses and decodes it, and plays it through `AVAudioEngine`. Handles buffering, underruns, stalls and reconnects. |
| `SpectrumAnalyzer.swift` | Turns the audio being played into 20 band levels with an FFT, scaled automatically to the stream's loudness. |
| `Game.swift` | The score logic: reading the NHL feed, choosing which game to show, the wording for each game state, refresh timing, stale-data marking and the feed fallback rules. |
| `Interface.swift` | Drawing: the window body, the round buttons and the display in both views. |
| `AppDelegate.swift` | Window setup, menus, the controls, playback state, diagnostics and the `AVPlayer` fallback. |
| `Settings.swift` | The saved settings and the Settings window. |
| `SelfTest.swift` | The game clock checks that `./build.sh --test` runs. |

Outside `Sources/`:

| File | What it holds |
|---|---|
| `build.sh` | Build, install, launch. |
| `release.sh` | Build a signed, notarized zip for a GitHub release. |
| `Info.plist` | The app's name, identifier and settings (plain-http streams allowed). |
| `Resources/AppIcon.icns` | The app icon, as installed. |
| `Resources/AppIcon.svg` | The icon's drawing, kept as the editable source. `AppIcon-32.svg` and `AppIcon-16.svg` are simpler drawings for the small sizes. |
| `Resources/AppIcon.png` | The same icon as a 1024-pixel PNG. |

### How the pieces fit

- **Audio.** The gadget fetches the station's AAC stream itself and decodes it,
  instead of handing the address to Apple's player. That is what lets the
  analyzer read the audio: `AVPlayer` does not expose a live stream's audio.
  If the engine twice fails to produce any sound, the gadget falls back to
  `AVPlayer`. You then get audio with a flat analyzer, and the status reads
  "Live · basic".
- **Score.** Read from the NHL's public scoreboard feed, which needs no key.
  The team's own feed is the normal source. After two bad answers in a
  row it uses the league-wide feed for 15 minutes, then goes back. Being
  offline never switches feeds.
- **Shootouts.** The scoreboard feed says a game is in a shootout but not
  how it is going, so during one the gadget also reads that game's own feed
  for the attempts.
- **Refresh timing.** With the game view showing: every 10 seconds during a
  game, 30 seconds in pregame or near puck drop, 2 minutes otherwise. With the
  analyzer showing: every minute during a game, 5 minutes otherwise. After a
  failed fetch it retries in 15 seconds. Between fetches the game clock ticks
  locally.

### Network connections

| Host | Why |
|---|---|
| `playerservices.streamtheworld.com`, and the stream server it redirects to | The radio stream |
| `api-web.nhle.com` | The scoreboard |

The gadget has no accounts, ads, analytics or tracking, and sends nothing
about you anywhere. As with any stream or website, those hosts see your IP
address. Its settings stay on your Mac.

The app allows plain-http connections because the station's redirect can
point at an unencrypted stream server.

## Self-test

```
./build.sh --test
```

Builds, then checks the game clock against real past games: overtime and
shootout results, multi-overtime playoff games with their series, power plays, and which
game shows at each point of a week of the Canadiens' schedule. It prints PASS
or FAIL per check. It does not install anything and does not touch the
audio.

## Making a release

`./release.sh` builds one app for Apple silicon and Intel, signs it with a
Developer ID certificate, has Apple notarize it, and leaves
`build/Just690-<version>.zip` ready to attach to a GitHub release. Bump
`CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist` first.

One-time setup, on the Mac that makes releases:

1. **Certificate.** In Xcode, Settings → Accounts → your team → Manage
   Certificates → + → Developer ID Application. (Or create one at
   developer.apple.com under Certificates and open it in Keychain Access.)
2. **Notary password.** At account.apple.com, Sign-In and Security →
   App-Specific Passwords, make one for notarytool.
3. **Store it** in the keychain under the profile name the script uses:

   ```
   xcrun notarytool store-credentials just690 \
     --apple-id <your Apple ID> --team-id <your team ID> --password <app-specific password>
   ```

   The team ID is on developer.apple.com under Membership details.

## Troubleshooting

- **Diagnostics.** Open Settings (⌘,). The Diagnostics section updates every
  second; "Copy Diagnostics" copies it for a bug report.
- **No sound, status stuck on Connecting or Reconnecting.** The stream is not
  reachable or not decodable. "Last audio error" in Diagnostics gives the
  reason.
- **Sound but flat analyzer, status "Live · basic".** The gadget is on the
  `AVPlayer` fallback. Click "Retry Main Audio Engine" in Settings.
- **"Score unavailable · retrying".** The first score fetch failed. It
  retries every 15 seconds.
- **`swiftc` not found.** Install the Command Line Tools:
  `xcode-select --install`.

## Known limits

- The stream address and the scoreboard feed are unofficial entry points.
  Either can change or disappear without notice, and the gadget breaks if
  they do.
- The intermission, overtime, shootout and playoff displays are checked
  against the feed's data for past games, and have not yet been watched live
  through a real game in those states.
- A copy you build yourself with `build.sh` is signed only for that Mac. To
  use the gadget on another Mac, download the release or build it there.
- It doesn't check for updates. Help → Latest Release on GitHub shows the
  newest version, and About Just 690 shows yours.
- The station and team are fixed in the code, in `Config.swift`.

## Licence

The code is under the MIT licence; see [LICENSE](LICENSE). The licence covers
the code and the app icon, not the stream or the scoreboard data.

## Not affiliated

Not affiliated with or endorsed by TSN, Bell Media, the NHL, the Montreal
Canadiens or Apple. This is not the station's own app; the name says which
frequency it plays. The stream and the scoreboard feed belong to their owners.
