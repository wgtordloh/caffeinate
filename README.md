# Caffeinate

A small macOS menu bar app that shows CPU, GPU and RAM usage, and can keep the Mac awake.

The three bars in the menu bar are CPU, GPU and RAM, left to right. Click them for the details and the "Keep awake" switch. A cup appears next to the bars while the switch is on.

## Install

Needs macOS 15 or later on a Mac with Apple silicon. Download the zip from [Releases](https://github.com/wgtordloh/caffeinate/releases), unzip it, and move `Caffeinate.app` to `/Applications`. If you have version 1.0.0, then called Mac Usage, quit and delete it first; your history and settings move over.

The app is not notarised by Apple, so macOS blocks it the first time. Open System Settings > Privacy & Security and choose Open Anyway.

## Build and run

Needs Xcode.

```sh
./build.sh
cp -R Caffeinate.app /Applications/
open /Applications/Caffeinate.app
```

The app opens at login from then on. Turn that off with "Open at login" in the panel.

## Usage report

"Usage report…" in the panel opens a window with everything recorded over the last hour, 24 hours, 7 days, 30 days, or since the start:

- **Overview**: averages, peaks, change from the period before, and charts of CPU, GPU and RAM over time.
- **Patterns**: time spent at each load level, the busiest weekdays and hours, and which app was behind them.
- **Apps**: CPU time, GPU time and memory per app. GPU time is the driver's own estimate, good for comparing apps but not an exact duration. Programs that start and finish within the same minute are missed.
- **Statistics**: average, median, 95th percentile, lowest and peak for every reading.

"Export" saves the minute data or the app totals as CSV.

Usage is recorded only while the app runs; the charts leave a gap for the rest. It stays on this Mac, in `~/Library/Application Support/Caffeinate/history.sqlite`, and holds app names but nothing about what you did in them. Nothing is deleted automatically: expect up to 120 MB a year. To start over, quit the app and delete that folder.

## Keep awake

The switch runs `caffeinate`, which stops the Mac from sleeping when idle. Choose what it covers:

- **Mac only** (`caffeinate -i`): the screen can still turn off.
- **Mac and screen** (`caffeinate -di`): the screen stays on too.

It ends when you turn the switch off or the app quits. Closing the lid still puts the Mac to sleep.

## Turn off after

Sets a time limit in hours, minutes and seconds for both awake switches. The countdown starts when you turn a switch on, and starts again if you change the time or turn on the other switch. All zeros means no limit.

## Stay awake with lid closed

This switch runs `pmset -a disablesleep 1`, a system-wide setting that needs an admin password. Normal sleep comes back, without a second password, when you turn the switch off, the time limit runs out, or the app quits or crashes.

If the Mac loses power while the switch is on, the setting can survive the restart. The switch then shows on, and turning it off asks for your password. Without the app, run `sudo pmset -a disablesleep 0`.

A closed Mac that stays awake can overheat in a bag and will drain its battery.

## What the numbers mean

- **CPU, cores**: total load expressed as fully busy cores. **User** is apps, **System** is macOS itself.
- **Load average**: processes running or waiting to run, over 1, 5 and 15 minutes. Above your core count means work is queueing.
- **GPU, GB**: system memory the GPU is using. **Renderer** draws pixels, **Tiler** prepares geometry.
- **RAM**: **Wired** cannot be moved out of memory, **Compressed** is squeezed to make room, **Swap** has spilled to disk.

## Tests

```sh
swift test
```

## Release

`main` changes only through pull requests that pass CI. List what changed for users under "Unreleased" in `CHANGELOG.md`. To release:

1. In a pull request, rename "Unreleased" to the new version and date, add a new empty "Unreleased" above it, set `CFBundleShortVersionString` in `Info.plist` to that version, and raise `CFBundleVersion` by one.
2. Once it is merged, tag that commit on `main`:

   ```sh
   git tag -a v1.1.1 -m "Caffeinate 1.1.1"
   git push origin v1.1.1
   ```

The release workflow tests and builds that commit, then publishes it with its changelog entry. Release tags cannot be moved or deleted: fix a bad release with a new version.

## Licence

[MIT](LICENSE)
