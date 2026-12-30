# Changelog

All notable changes to Mac Usage. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- MIT licence.

## [1.0.0] - 2026-12-30

First release. Needs macOS 15 or later on a Mac with Apple silicon.

### Added

- Menu bar item with bars for CPU, GPU and RAM, and a panel with the numbers behind them: busy cores, user and system load, load average, GPU memory, and app, wired, compressed and swap memory.
- **Keep awake**, for the Mac only or for the Mac and its screen.
- **Stay awake with lid closed**, which asks for an admin password and restores normal sleep when it is turned off, or when the app quits or crashes.
- **Turn off after**: a time limit in hours, minutes and seconds for both awake switches.
- **Open at login**, on by default.
- **Usage report** covering the last hour, 24 hours, 7 days, 30 days or everything recorded: trends, busiest times, use per app, statistics, and CSV export. The history stays on the Mac.

### Known limits

- The app is not notarised by Apple. If you download it with a browser, macOS blocks it the first time: open System Settings > Privacy & Security and choose Open Anyway.
- If the Mac loses power while "Stay awake with lid closed" is on, the setting can survive the restart. The switch then shows on and can be turned off.
- Usage is recorded only while the app runs.
