# Mac Usage

A small macOS menu bar app that shows CPU, GPU and RAM usage, and can keep the Mac awake.

The three bars in the menu bar are CPU, GPU and RAM, left to right. Click them for the details and the "Keep awake" switch. A cup appears next to the bars while the switch is on.

## Build and run

Needs macOS 14 or later and Xcode.

```sh
./build.sh
cp -R MacUsage.app /Applications/
open /Applications/MacUsage.app
```

The app opens at login from then on. Turn that off with "Open at login" in the panel.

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
