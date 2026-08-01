# Caffeinate+

Caffeinate+ is a lightweight macOS menu bar app for controlling power
management. It creates IOKit power assertions (the same mechanism the
built-in `caffeinate` tool uses) directly in-process: you choose which
assertions to apply, set a duration, or tie them to a PID. Because the
assertions live inside the app process, the OS releases them automatically
if the app exits or crashes — nothing can be left behind keeping the Mac
awake.

## Status

- Version: 0.1 (first working version)
- State: feature-complete for the initial scope, but still needs testing

## Features

- Menu bar status icon with Start/Stop/Restart controls
- Settings window with clear descriptions for each assertion
- Duration and PID-based modes
- **Host Watchdog**: monitors high-CPU background processes (Spotlight
  workers, photoanalysisd, mediaanalysisd, plus custom names) and either
  kills (SIGTERM, then SIGKILL) or throttles them to the background QoS
  band. Includes respawn-loop backoff and a persistent event log.
  Optionally manages Spotlight indexing via `mdutil` (requires admin).
- Stores settings in UserDefaults

## Requirements

- macOS 13 or newer
- Xcode Command Line Tools (for `swift run`)

## Run

From the project directory:

```sh
swift run
```

You should see a cup icon in the menu bar. Use the menu to start/stop
caffeinate and open Settings.

## Build Artifacts

If you want a clickable `.app` bundle or a standalone binary without running
`swift run`, use the helper scripts:

```sh
./scripts/build_app.sh
```

This produces `dist/CaffeinatePlus.app`. You can launch it with:

```sh
open dist/CaffeinatePlus.app
```

To build a standalone executable:

```sh
./scripts/build_bin.sh
```

This produces `dist/CaffeinatePlus`, which you can run directly:

```sh
./dist/CaffeinatePlus
```

## Launch at Login (LaunchAgent)

To install a LaunchAgent that starts Caffeinate+ automatically on login, first
place the `.app` bundle where you want it. Then run:

```sh
./scripts/install_launchagent.sh /Applications/CaffeinatePlus.app
```

If you omit the argument, the script looks for:

```
/Applications/CaffeinatePlus.app
~/Applications/CaffeinatePlus.app
```

It does not create new folders and fails if the app bundle is not found. The
LaunchAgent is installed at:

```
~/Library/LaunchAgents/com.valtteri.caffeinateplus.plist
```

If `launchctl bootstrap` fails (e.g. "Bootstrap failed: 5"), try the open-based
mode which launches the app bundle via `/usr/bin/open`:

```sh
./scripts/install_launchagent.sh --open /Applications/CaffeinatePlus.app
```

To uninstall the LaunchAgent:

```sh
./scripts/uninstall_launchagent.sh
```

## App Icon

To regenerate the app icon from the SF Symbol `cup.and.saucer` with the
project colors, run:

```sh
./scripts/generate_app_icon.sh
```

This writes `Resources/AppIcon.icns`, which is bundled by `build_app.sh`.

If the icon does not update immediately, remove the old app bundle and rebuild:

```sh
rm -rf /Applications/CaffeinatePlus.app ~/Applications/CaffeinatePlus.app
./scripts/build_app.sh
open dist/CaffeinatePlus.app
```

## Settings Reference

Caffeinate+ exposes the following assertions (the equivalent `caffeinate`
flag is shown for reference):

- Prevent display sleep (`-d`) — `PreventUserIdleDisplaySleep`
- Prevent idle sleep (`-i`) — `PreventUserIdleSystemSleep`
- Prevent disk sleep (`-m`) — `PreventDiskIdle`
- Prevent system sleep on AC power (`-s`) — `PreventSystemSleep`
- Send a user activity pulse (`-u`) — `IOPMAssertionDeclareUserActivity`
- Duration (`-t`) — assertions are released after the set minutes
- Wait for PID (`-w`) — assertions are released when the process exits

Notes:

- Active assertions are visible system-wide with `pmset -g assertions`
  (named `Caffeinate+: …`).
- PID mode keeps the assertions active while the specified process runs.

## UI Behavior

- The Settings window is centered and forced to the front when opened.
- The status menu shows the active configuration summary.

## Host Watchdog

The Host Watchdog (off by default) monitors named macOS background
processes and enforces a CPU limit on them. CPU usage is measured with
direct libproc syscalls (no `ps` helper), and a process must stay above the
threshold (default 50% of one core) for **two consecutive polls** before
anything happens, so momentary spikes are ignored.

**Target processes:**
- Spotlight workers: `mdworker_shared`, `mdworker`
- Photos/Media: `photoanalysisd`, `mediaanalysisd`, `mediaanalysisd-access`
- Custom names via the hidden `watchdogExtraTargets` default (see below)

Only processes owned by the current user are ever touched, and process
identity (start time) is re-verified before every signal so a reused PID is
never hit.

**Actions:**
- *Kill* (default): SIGTERM first; SIGKILL only if the process is still
  alive 5 seconds later. macOS respawns most of these daemons via launchd,
  so if the same name is killed 5 times within 10 minutes, enforcement for
  that name pauses for 30 minutes (shown in the menu as "backing off").
- *Throttle*: moves the process to the low-priority background band
  (equivalent to `taskpolicy -b -p PID`) instead of killing it. Throttled
  processes are restored to normal priority when the watchdog stops or the
  app quits.

**Event log:**
Every action (kill, throttle, backoff, Spotlight change) is appended to
`~/Library/Application Support/CaffeinatePlus/watchdog-events.jsonl` and
mirrored to the unified log (subsystem `com.valtteri.caffeinateplus`).
Retention is configurable from 1 to 30 days (default 7); the Settings
window shows the most recent events.

**Spotlight indexing management (off by default):**
When enabled, the watchdog disables system-wide Spotlight indexing via
`mdutil -a -i off` (admin password prompt) and re-enables it when the
watchdog stops or the app quits — including quits via SIGTERM (logout,
`launchctl bootout`). Ownership is persisted, so:

- if indexing was already disabled outside this app, it is left untouched;
- if the app crashes while indexing is disabled, the next launch shows a
  menu notice and the state is restored on the next managed stop.

**CLI control:**
When running via `swift run` the UserDefaults domain is `CaffeinatePlus`;
from the `.app` bundle it is `com.valtteri.caffeinateplus`.

```sh
# Enable/disable the watchdog (read at app launch)
defaults write CaffeinatePlus watchdogEnabled -bool true

# Kill or throttle
defaults write CaffeinatePlus watchdogAction kill      # or: throttle

# Log retention in days (1-30)
defaults write CaffeinatePlus watchdogLogRetentionDays -int 7

# Watch additional process names (comma-separated, no UI)
defaults write CaffeinatePlus watchdogExtraTargets "someprocess,other"
```

Note: changes written with the `defaults` CLI are seen by a running app
only after something else refreshes its state; toggles from the app's own
menu and Settings window apply immediately.

## Known Work / Future Ideas

- Language settings (localized UI)
- Additional power/performance management features

## License

Apache License 2.0. See `LICENSE`. If you distribute the software, keep the
license and attribution notices intact. Update `NOTICE` with your name and
the current year.

## Project Structure

- `Sources/CaffeinatePlus/CaffeinatePlus.swift` App delegate and status menu
- `Sources/CaffeinatePlus/PowerAssertionController.swift` IOKit power assertion controller
- `Sources/CaffeinatePlus/CaffeinateSettings.swift` Assertion settings model and defaults
- `Sources/CaffeinatePlus/WatchdogController.swift` Host Watchdog monitoring and enforcement
- `Sources/CaffeinatePlus/WatchdogSettings.swift` Watchdog settings model and defaults
- `Sources/CaffeinatePlus/ProcessSampler.swift` libproc CPU sampling
- `Sources/CaffeinatePlus/BackoffTracker.swift` Kill/respawn loop detection
- `Sources/CaffeinatePlus/WatchdogEventLog.swift` Persistent action log
- `Sources/CaffeinatePlus/SettingsView.swift` Settings window UI
- `Tests/CaffeinatePlusTests/` Unit tests (`swift test`)
