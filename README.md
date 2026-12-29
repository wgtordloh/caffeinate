# Mac Usage

A small macOS menu bar app that shows CPU, GPU and RAM usage, and can keep the Mac awake.

The three bars in the menu bar are CPU, GPU and RAM, left to right. Click them for the details and the "Keep awake" switch. A cup appears next to the bars while the switch is on.

## Build and run

Needs macOS 14 or later and Xcode.

```sh
./build.sh
open MacUsage.app
```

Move `MacUsage.app` to `/Applications` to keep it.

## Keep awake

The switch runs `caffeinate -di`, which stops the Mac and its display from sleeping when idle. It ends when you turn the switch off or the app quits. Closing the lid still puts the Mac to sleep.

## What the numbers mean

- **CPU, cores**: total load expressed as fully busy cores. **User** is apps, **System** is macOS itself.
- **Load average**: processes running or waiting to run, over 1, 5 and 15 minutes. Above your core count means work is queueing.
- **GPU, GB**: system memory the GPU is using. **Renderer** draws pixels, **Tiler** prepares geometry.
- **RAM**: **Wired** cannot be moved out of memory, **Compressed** is squeezed to make room, **Swap** has spilled to disk.

## Tests

```sh
swift test
```
