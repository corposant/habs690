# Habs690

A tiny floating macOS gadget that plays the TSN 690 Montreal live radio stream,
styled after the iTunes 5/6 mini player. Its display switches between a
spectrum analyzer and the Canadiens game clock and score.

A personal project, built from source on your own Mac. There is no download
and no installer.

## Install

**You need**

- macOS 12 or later. It has only been built and run on one Mac, on macOS 27.
- Apple's Command Line Tools, for the Swift compiler: `xcode-select --install`
- A network connection. The build asks the NHL feed once as a check, and the
  app needs the stream.

**Build and install**

```
git clone https://github.com/corposant/habs690.git
cd habs690
./build.sh
```

`build.sh` does five things, in order:

1. Compiles everything in `Sources/` into `build/Habs690`.
2. Runs the self-test (see [Tests](#tests)).
3. Runs the live feed check.
4. Installs `Habs690.app` into `~/Applications`, replacing any earlier copy.
5. Launches it. Playback starts straight away.

If a test fails, the script says so and still installs; the tests cover the
score display, not the audio.

**Update:** `git pull`, then `./build.sh` again. It stops the running gadget,
replaces the app and relaunches it.

**Uninstall:** quit the gadget, drag `~/Applications/Habs690.app` to the Trash,
and optionally clear its saved settings:

```
defaults delete local.gadget.habs690
```

## Using it

| Control | What it does |
|---|---|
| Red traffic light | Quits the gadget |
| Yellow traffic light | Minimises it to the Dock |
| Green traffic light | Disabled; the window is a fixed size |
| Play / pause button | Pauses and resumes the stream |
| Speaker button | Opens a pop-up volume slider |
| Small round button at the left of the display | Switches between the analyzer and the game clock |
| Drag anywhere else | Moves the gadget |
| Right-click | Play/Pause, Jump to Live, the view switch, a diagnostics line, Quit |

- The gadget floats above other windows and appears on every desktop.
- It has a Dock icon while running. Clicking it brings the gadget forward, or
  back from minimised.
- While it is the active app, the menu bar has Play / Pause (⌘P), Jump to
  Live (⌘L), the view switch (⌘G), Minimize (⌘M) and Quit (⌘Q).
- It remembers its position, volume and which view was showing.
- **Pause:** a pause under a minute resumes where it left off, so you are that
  far behind live. A longer pause drops the connection and resumes at the
  live edge. "Jump to Live" catches up at any time.
- The traffic lights are grey until you click or hover over the gadget, as
  with any inactive window.

### The game clock view

- **During a game:** the score on the top line, the period and clock under it,
  and a progress bar whose diamond tracks how far through regulation the game
  is. The marks on the bar are the intermissions.
- **Before a game:** the matchup and the start time, in your local time.
- **After a game:** the final score, until the NHL feed's date rolls over.
  Then it moves on to the next game.
- **Nothing coming up:** a final from the last day and a half, otherwise
  "No game on the schedule".
- **Spoilers:** the score usually changes before you hear the goal call,
  because the radio stream runs behind real time.
- **Stale data:** if a live score is more than 75 seconds old, the clock stops
  ticking and the line gains "· as of" and the time it was last fetched.

## Components

Everything is in `Sources/`. There are no third-party dependencies; it uses
only Apple's frameworks (AppKit, AVFoundation, AudioToolbox, Accelerate).

| File | What it holds |
|---|---|
| `main.swift` | Entry point. Handles the `--selftest` and `--livecheck` switches, otherwise starts the app. |
| `Config.swift` | The two stream addresses. |
| `StreamEngine.swift` | The audio path: downloads the AAC stream, parses and decodes it, and plays it through `AVAudioEngine`. Handles buffering, underruns, stalls and reconnects. |
| `SpectrumAnalyzer.swift` | Turns the audio being played into 20 band levels with an FFT, scaled automatically to the stream's loudness. |
| `Game.swift` | The score logic: reading the NHL feed, choosing which game to show, the wording for each game state, refresh timing, stale-data marking and the feed fallback rules. |
| `Interface.swift` | Drawing: the window body, the round buttons and the display in both views. |
| `AppDelegate.swift` | Window setup, the controls, playback state, and the `AVPlayer` fallback. |
| `SelfTest.swift` | The checks that `build.sh` runs. |

Outside `Sources/`:

| File | What it holds |
|---|---|
| `build.sh` | Build, test, install, launch. |
| `Info.plist` | The app's name, identifier and settings (plain-http streams allowed). |
| `Resources/AppIcon.icns` | The app icon, as installed. |
| `Resources/AppIcon.png` | The same icon as a 1024-pixel PNG, kept as the editable source. |

### How the pieces fit

- **Audio.** The gadget fetches the station's AAC stream itself and decodes it,
  instead of handing the address to Apple's player. That is what lets the
  analyzer read the audio: `AVPlayer` does not expose a live stream's audio.
  If the engine twice fails to produce any sound, the gadget falls back to
  `AVPlayer`. You then get audio with a flat analyzer, and the status reads
  "Live · basic".
- **Score.** Read from the NHL's public scoreboard feed, which needs no key.
  The Canadiens-only feed is the normal source. After two bad answers in a
  row it uses the league-wide feed for 15 minutes, then goes back. Being
  offline never switches feeds.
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

The app allows plain-http connections because the station's redirect can
point at an unencrypted stream server.

## Tests

```
./build.sh --no-install     # compile and run both checks, without installing
build/Habs690 --selftest    # the self-test on its own
build/Habs690 --livecheck   # the live feed check on its own
```

- **Self-test:** 59 checks of the score logic against built-in sample data
  shaped like the real feed. It covers the wording for every game state
  (live, intermission, overtime, shootout, final, pregame, postponed), which
  game is shown across a day rollover, refresh timing, stale-data marking and
  the feed fallback. It uses a fixed clock and time zone, so the result does
  not depend on your Mac or on whether a game is on. It prints PASS or FAIL
  per check and exits non-zero on any failure.
- **Live feed check:** asks both real NHL feeds once and prints the two lines
  the display would show right now. It fails if a feed does not answer or
  answers with something the gadget cannot read.

**Not covered by any test:** the audio path, the analyzer and the look. Those
are checked by running the gadget.

To add a check, add a line to `SelfTest.run()` in `Sources/SelfTest.swift`;
the `game(...)` and `feed(...)` helpers there build sample feed data.

## Troubleshooting

- **Diagnostics line.** Right-click the gadget; the long line in the menu
  reports which audio engine is running, the decoded format, how much audio
  the analyzer has seen, the last audio error, and the score feed's state.
  Click it to copy it.
- **No sound, status stuck on Connecting or Reconnecting.** The stream is not
  reachable or not decodable. The diagnostics line gives the reason.
- **Sound but flat analyzer, status "Live · basic".** The gadget is on the
  `AVPlayer` fallback. Quit and relaunch to try the main engine again.
- **"Score unavailable · retrying".** The first score fetch failed. It
  retries every 15 seconds.
- **`swiftc` not found.** Install the Command Line Tools:
  `xcode-select --install`.

## Known limits

- The stream address and the scoreboard feed are unofficial entry points.
  Either can change or disappear without notice, and the gadget breaks if
  they do.
- The intermission, overtime and shootout wording is tested against sample
  data, and has not yet been watched against a real game in those states.
- The build is signed ad hoc for the Mac it is built on. Copying the built
  app to another Mac is not supported; build it there instead.
- The station and team are fixed in the code (`Config.swift` for the stream,
  `MTL` in `Game.swift` for the team).
- There is no licence file yet.

## Not affiliated

Not affiliated with or endorsed by TSN, Bell Media, the NHL, the Montreal
Canadiens or Apple. The stream and the scoreboard feed belong to their
owners, and the Canadiens logo used as the app icon is a trademark of the
club.
