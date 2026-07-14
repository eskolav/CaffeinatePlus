# Caffeinate+

Caffeinate+ is a lightweight macOS menu bar app that wraps the built-in
`/usr/bin/caffeinate` tool with a simple UI. It lets you choose which
power-management assertions to apply, set a duration, or wait for a PID.

## Status

- Version: 0.1 (first working version)
- State: feature-complete for the initial scope, but still needs testing

## Features

- Menu bar status icon with Start/Stop/Restart controls
- Settings window with clear descriptions for each caffeinate flag
- Duration and PID-based modes
- **Host Watchdog**: monitors and kills high-CPU background processes
  (Spotlight workers, photoanalysisd, mediaanalysisd) with configurable
  CPU threshold and poll interval. Optionally manages Spotlight indexing
  via `mdutil` (requires admin privileges once per toggle).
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

Caffeinate+ exposes the following caffeinate flags:

- `-d` Prevent display sleep
- `-i` Prevent idle sleep (default caffeinate behavior)
- `-m` Prevent disk sleep
- `-s` Prevent system sleep on AC power
- `-u` Send a user activity pulse
- `-t` Duration in seconds (set in minutes in UI)
- `-w` Wait for a PID to exit

Notes:

- Duration is set in minutes and converted to seconds for `-t`.
- PID mode keeps the assertion active while the specified process runs.

## UI Behavior

- The Settings window is centered and forced to the front when opened.
- The status menu shows the active configuration summary.

## Host Watchdog

The Host Watchdog monitors named macOS background processes and kills them
when their CPU usage exceeds a configurable threshold (default 50%).

**Target processes:**
- Spotlight workers: `mdworker_shared`, `mdworker`
- Photos/Media: `photoanalysisd`, `mediaanalysisd`, `mediaanalysisd-access`

**Spotlight indexing management:**
When enabled, the watchdog disables system-wide Spotlight indexing via
`mdutil -a -i off` (shows a one-time admin password prompt). Indexing is
re-enabled when the watchdog is toggled off or the app quits.

**CLI control:**
The watchdog can be toggled from the command line. When running via
`swift run`, the UserDefaults domain is `CaffeinatePlus`. When running
from the `.app` bundle, it is `com.valtteri.caffeinateplus`.

```sh
# Disable watchdog
defaults write CaffeinatePlus watchdogEnabled -bool false

# Re-enable watchdog
defaults write CaffeinatePlus watchdogEnabled -bool true

# Read current state
defaults read CaffeinatePlus watchdogEnabled
```

The running app picks up UserDefaults changes immediately.

## Known Work / Future Ideas

- Language settings (localized UI)
- Additional power/performance management features

## License

Apache License 2.0. See `LICENSE`. If you distribute the software, keep the
license and attribution notices intact. Update `NOTICE` with your name and
the current year.

## Project Structure

- `Sources/CaffeinatePlus/CaffeinatePlus.swift` App delegate and status menu
- `Sources/CaffeinatePlus/CaffeinateController.swift` Caffeinate process controller
- `Sources/CaffeinatePlus/CaffeinateSettings.swift` Caffeinate settings model and defaults
- `Sources/CaffeinatePlus/WatchdogController.swift` Host Watchdog process monitor
- `Sources/CaffeinatePlus/WatchdogSettings.swift` Watchdog settings model and defaults
- `Sources/CaffeinatePlus/SettingsView.swift` Settings window UI
