# Contributing to J-Barlow’s Blinker fork

[Güney’s original Blinker](https://github.com/guneysol/blinker) watches smart-card
waits and describes the programs that might be responsible. This fork adds USB
FIDO2 and OpenSSH detection and puts the likely action where you can see it
while you work. See the [popup examples](README.md) for the intended result.

## Design choices

- **Show the signal first.** A touch request can time out while Blinker looks up a process or loads an icon. Show what’s known immediately and fill in details later.
- **Keep the action and app separate.** A terminal can push code or sign a commit. The square should change with the action. The circle should stay recognizable. Either can be unknown.
- **Leave the user’s window alone.** Popups pass clicks through and preserve focus. Put controls and detailed explanations in the menu.
- **Keep the app small at rest.** Prefer system events. Prepare and reuse popup panels while a key is connected. Release them on disconnect.
- **Stay native and offline.** Use Swift Package Manager, AppKit and SwiftUI without third-party dependencies. Keep the menu bar icon in AppKit. A SwiftUI label caused update loops upstream.

## Build and test

Use macOS 14 or later and Xcode 16 or newer or the corresponding Command Line Tools.

```bash
git clone https://github.com/J-Barlow/blinker.git
cd blinker
swift test
swift build -c release -Xswiftc -warnings-as-errors
./build.sh
```

The last command builds and signs `build/Blinker.app`. Use `./build.sh --open` to
relaunch from there. It quits a running copy and shares its preferences.
`./build.sh --install` replaces the installed app. The v0.2.0 installer checks signed fork tags.

## Where to make a change

| Area | Files under [Sources/Blinker](Sources/Blinker) |
| --- | --- |
| Smart-card presence and driver events | CardPresence.swift, TouchWatcher.swift |
| USB keepalives, device clients and OpenSSH helpers | FIDOWatcher.swift |
| Processes, agent sockets, Git and SSH interpretation | Processes.swift, Requests.swift, TouchReason.swift |
| Combining signals, alert priority, history and Stop | Activity.swift, Store.swift |
| Popup panels and local app icons | TouchBanner.swift, SourceArtwork.swift |
| Custom alert matching, storage and tests | CustomAlerts.swift, [CustomAlertTests.swift](Tests/BlinkerTests/CustomAlertTests.swift) |
| Action colors, symbols and previews | PopupColors.swift, AppearanceEditor.swift |
| Menu bar, settings and activity details | StatusBar.swift, Views.swift |
| Startup, command-line tools and demo scenes | BlinkerApp.swift, DemoScene.swift |

## Review a change

1. **Requester labels.** Prefer executable paths. Treat names, arguments, folders and branches as untrusted. Pass process text through `Sanitize` and keep raw commands out of alerts and history. Check installation paths before matching filenames or script suffixes. Use the sanitized activity fields in local notifications and keep warnings first. Identify T3 Code only when its executable appears above the agent in the process tree. Include a lookalike case alongside a genuine example when adding recognition.
2. **Overlapping requests.** Keep all connected smart-card candidates visible. Check unknown sources, multiple clients, muted categories and cancellation priority. Preserve the ownership, start time and connection checks in `Store.stop`.
3. **Idle behavior.** Check with the key unplugged, connected but idle, and waiting. The SSH watcher samples briefly after a client change. It rechecks every 50 ms while the helper is open or device event registration has failed. Exercise that fallback separately from normal idle operation.
4. **Popup behavior.** Try **⋯ → Test Popup** and an Appearance preview. Check focus, click-through, contrast, long labels and multiple displays. Test reconnect and wake for watcher changes.
5. **Custom alerts.** Create a rule from Recent, preview it and restart the app. Check that the same action in another app keeps its usual style. Rename and delete the rule under Appearance. Keep the initial hardware alert independent of rule matching and keep warning text visible.

Add regression cases in [Tests/BlinkerTests](Tests/BlinkerTests). For a pull
request, target [J-Barlow/blinker](https://github.com/J-Barlow/blinker) for
fork changes. Describe what you observed, what you changed and which hardware
you actually tested. The in-app bug link goes to the original project.

## Diagnostics

```bash
B=build/Blinker.app/Contents/MacOS/Blinker
"$B" --login-status
"$B" --who
"$B" --watch
"$B" --snapshot menu.png --demo
"$B" --snapshot scene.png --demo --scene --dark
```

`--who` prints client and caution counts. `--watch` reports smart-card events
with the same summary until you press Control-C. Keep diagnostics limited to
fixed messages, counts, flags and status codes. Use demo snapshots for public
examples. Review raw system logs and screenshots separately before sharing.

## Full local check

Run `bash scripts/check-release.sh` with Python 3 and OpenSSH installed. It uses
disposable keys for the offline installer tests, runs the Swift checks,
builds the app and verifies its signature. It doesn’t install or publish the
app. Record the source commit and hardware checks separately. The
[upstream 0.1.3 notes](docs/releases/v0.1.3.md) explain which release checks
belong to the original project.

## Release and performance checks

The installer pins the dedicated Blinker SSH release key. Verify the key
against your intended release identity before publishing. Update both version
strings and increment the bundle build number for a new release. Sign an
annotated tag matching the app version, for example `git -c gpg.format=ssh -c user.signingkey=/path/to/release-key tag -s v0.2.1 -m "Blinker v0.2.1"`.
Publishing is a separate step. Verify the published tag with a reviewed
installer using `bash install.sh --verify-only` before sharing it.

Use `BLINKER_BENCH=1 swift test -c release --filter alertLatency` for synthetic
alert preparation timings. The test reports the median and 95th percentile
of 41 batch averages, each with 500 events. Check panel layout and physical
key timing separately.
