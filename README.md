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

## Known Work / Future Ideas

- Language settings (localized UI)
- Additional power/performance management features

## License

Apache License 2.0. See `LICENSE`. If you distribute the software, keep the\n+license and attribution notices intact. Update `NOTICE` with your name and\n+the current year.

## Project Structure

- `Sources/CaffeinatePlus/CaffeinatePlus.swift` App delegate and status menu
- `Sources/CaffeinatePlus/CaffeinateController.swift` Process controller
- `Sources/CaffeinatePlus/CaffeinateSettings.swift` Settings model and defaults
- `Sources/CaffeinatePlus/SettingsView.swift` Settings window UI
