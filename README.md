# MacMonitor — macOS process monitor, privacy alerts and app uninstaller

By **vurzumm**

**[Download MacMonitor 1.8 for Apple silicon](https://github.com/Animus-exe/MacMonitor/releases/download/v1.8/MacMonitor-1.8-arm64.dmg)** · [Installation guide](#install-macmonitor) · [Release notes and checksum](https://github.com/Animus-exe/MacMonitor/releases/tag/v1.8)

Requires macOS 15 or later. No Xcode or Terminal needed. This build is ad hoc signed and has not been notarized by Apple.

**You quit the meeting app. Why is the microphone still on?**

MacMonitor can alert you when a background helper keeps using audio input after the main app quits. When macOS provides enough information, the alert names both the app you recognize and the process responsible. **One click takes you from the event to the expanded app and its helpers** when there’s a single matching app still running.

You don’t need to know a process name, copy a process ID or run a Terminal command to investigate. MacMonitor keeps the alert, the live process list and per-process network activity in one native Mac app.

**Ready to remove the app?** Right-click it in Processes and choose **Uninstall…** to review its helpers and related files in one place. [Already dragged it to Trash?](#uninstall-mac-apps-and-find-leftover-files) MacMonitor can still look for leftovers.

**macOS 15+** · Menu bar monitoring · Seven days of local history · No account or privileged helper

[Build and run](#build-and-run) · [Start monitoring](#start-monitoring) · [User guide](GUIDE.md) · [Privacy and limits](#privacy-and-limits) · [Test results](TESTING.md)

![MacMonitor showing live macOS system processes, CPU usage, memory and device activity](docs/macmonitor-processes.png)

*The macOS filter shows system processes. Select All to see running apps and their helpers alongside system services.*

## From a privacy alert to the process behind it

The tricky part of investigating background activity is figuring out which helper belongs to which app once the window is gone. MacMonitor checks where the helper lives inside the app package and whether its signing identity matches. That lets it keep a verified helper under the app’s name even after the main process exits.

1. **See what changed.** Open **Activity**. Look for separate alerts as audio input continues after the last visible window disappears and again after the main app exits. Check which helper reported the input.
2. **Jump to the live app.** Choose **Show current process**. MacMonitor searches for the app and expands its row automatically. The button appears only when one running group matches the event’s saved signing identity.
3. **Check the helper.** Choose **Investigate** beside its name to see its network traffic separately from the rest of the app. To request a normal quit for just that helper, choose **Stop → Quit…** and confirm.

If the helper has already stopped, the event stays in [local history](GUIDE.md#data-on-this-mac). You can still review what happened without trying to reproduce it.

## Uninstall Mac apps and find leftover files

Dragging an app to Trash takes a second. Figuring out what it left behind can take much longer. You dig through `~/Library/Caches`, `~/Library/Preferences` and `~/Library/Application Support`, only to find folders named after a developer or a helper you’ve never heard of. **Is that folder disposable cache, a profile you want to keep, or something another app still uses?**

MacMonitor brings those decisions into one review window.

- **[Still installed?](GUIDE.md#uninstall-an-app-and-review-its-files)** Open **Uninstaller**, select the app and see which helpers are running. Review related files and login items alongside the app. Only the app and its bundled components are selected by default.
- **[Already deleted it?](GUIDE.md#clean-up-after-an-app-is-already-gone)** Choose **Scan for leftovers…** even if you removed the app before installing MacMonitor. Each result explains the match and why MacMonitor recommends **Keep**, **Review first** or **Lower risk**. Nothing is preselected.

Choose what to move to Trash and confirm. MacMonitor rechecks running processes before moving files and never empties Trash. If the developer provides an uninstaller, use it first, especially for apps with system extensions.

## Three shortcuts for everyday checks

| You want to… | Start here |
| --- | --- |
| Find what deserves attention in a long process list | **Processes → Needs review** brings together active input, screen signals, identity warnings and sustained background load. Expand a row to see why it appeared. |
| Catch an app that keeps coming back | **Star the app** once. MacMonitor watches for future launches while it runs, even with its own window closed. |
| Check what changed after screen sharing ended | Turn on **Screen activity → Observe** before sharing. In **Investigate → History**, review frame reports alongside recent request times. Detection is experimental. Timing alone cannot establish what was sent. |

## What can I check on my Mac?

| Question | Where to look |
| --- | --- |
| Why is an app still running after I quit it? | Expand the app in [Processes](GUIDE.md#investigate-an-unexpected-alert) to see helper names, process IDs, paths and signing details. |
| Which app is using my microphone? | Check [Activity](GUIDE.md#privacy-coverage) for audio input and the reporting process when macOS identifies it. |
| What's using CPU or memory in the background? | Sort by CPU or memory and check [sustained usage alerts](GUIDE.md#when-alerts-fire). |
| Did screen sharing continue after a call? | Enable [Screen activity](GUIDE.md#check-for-screen-activity-after-closing-an-app) before the call to look for continuing frame reports. This feature is experimental. |
| Is a specific process sending data? | Use [Investigate](GUIDE.md#compare-screen-activity-with-network-traffic) to compare its network counters with the timing of screen activity. |
| How do I watch an app that’s already closed? | Use [Watchlist → Add app](GUIDE.md#get-started) to select it without launching it. |
| What files did an uninstalled app leave behind? | [Scan for leftovers](GUIDE.md#clean-up-after-an-app-is-already-gone) and review the evidence for each match before moving anything to Trash. |

## Install MacMonitor

**Check your Mac.** Open **Apple menu → About This Mac**. Look for an Apple M-series chip and macOS 15 or later. This download does not support Intel Macs.

1. **[Download the disk image](https://github.com/Animus-exe/MacMonitor/releases/download/v1.8/MacMonitor-1.8-arm64.dmg)** and double-click `MacMonitor-1.8-arm64.dmg` in Downloads.
2. **Drag MacMonitor onto Applications** in the window that opens. If you’re updating, quit the old copy first and choose **Replace** when prompted.
3. **Eject MacMonitor** in the Finder sidebar. Open **Applications → MacMonitor**. The process list starts updating automatically.

### If macOS cannot verify the developer

This release has no Developer ID signature or Apple notarization. Only proceed if you trust the source and are confident the download is intact. If macOS reports malware or says the app is damaged, stop and do not override the warning.

If you saw an unverified developer warning, dismiss it and open **System Settings → Privacy & Security**. Scroll to **Security**, find the message for **MacMonitor**, choose **Open Anyway** if available and confirm. [Apple’s guide to safely opening apps](https://support.apple.com/en-us/102445) explains the warning and risks.

Closing the window keeps MacMonitor running in the menu bar. Press **⌘Q** while MacMonitor is active to quit.

## Start monitoring

MacMonitor starts reading running processes as soon as it opens. The dashboard refreshes about every two seconds.

1. In **Processes → All**, search for an app you have open. Expand its row to see the main process and any linked helpers.
2. Close the app’s last window. Check whether the main process is still running. If you quit the app, look for any helpers that remain.
3. Star the app to watch for future launches. Open **Activity** to review alerts and choose **Enable notifications** if you want macOS banners.
4. To keep monitoring after you sign in again, turn on **Settings → Open MacMonitor at login**.

[Read the full setup guide](GUIDE.md#get-started).

## Privacy and limits

MacMonitor samples processes about every two seconds. It can miss short sessions. It never starts a screen or audio recording and cannot change another app's permissions.

- **Local history** records event times, app names, reasons and available identifiers for up to seven days of activity. Expired records are removed when the monitor runs. The file has no separate encryption. [See the storage location and clearing instructions](GUIDE.md#data-on-this-mac).
- **Camera activity** indicates that a camera is active. MacMonitor cannot identify the app using it. For microphone activity, process attribution depends on the available audio device information.
- **Screen and network timing** can help narrow an investigation. Matching timestamps cannot prove that an app uploaded a screenshot. Network counters stay out of activity history. The optional **Compare DNS** action sends lookups to your configured resolver.
- **App removal** requires confirmation. [Review related files](GUIDE.md#uninstall-an-app-and-review-its-files) carefully. Support folders can contain documents and unsynced work.

## Frequently asked questions

### How does MacMonitor fit alongside Activity Monitor?

MacMonitor groups helpers under their apps and tracks changes over time, including the moment an app exits while a helper remains. For a closer look at an individual process, use **Review in Activity Monitor…** when available. [See how process controls work](GUIDE.md#stop-a-process).

### Does MacMonitor need Full Disk Access or Screen Recording permission?

Neither is required for the process dashboard or experimental screen observer. macOS can restrict which processes, files and diagnostic messages are visible. **Privacy checks** opens the relevant System Settings pages for manual review. [See the permission coverage table](GUIDE.md#privacy-coverage).

### Can I see what an app uploaded?

Live monitoring measures traffic without decrypting it. If you have an [exported request archive](GUIDE.md#look-for-a-screenshot-in-exported-data) or a [cooperating test app](GUIDE.md#live-copies-from-a-cooperating-app), you can inspect supplied image data locally. Treat real archives as sensitive, since they may contain credentials.

### Does a warning mean an app is malware?

A warning gives you a reason to investigate. A legitimate sync service can keep running after its window closes. Check the executable path, publisher and observed activity before deciding what to do. MacMonitor does not scan for malware or automatically stop processes.

## Build and run

Build from source on a Mac running **macOS 15 or later** with **Xcode and Swift 6**. The build scripts expect Xcode at `/Applications/Xcode.app`. Testing so far has been on Apple silicon.

From a fresh checkout of `MacMonitor`, run these commands in the repository root. Quit any running copy of MacMonitor before rebuilding.

```sh
Scripts/package.sh
open dist/MacMonitor.app
```

The script builds the release executable, generates the icon, verifies the ad hoc signature and creates `dist/MacMonitor.zip`. The ZIP has no Developer ID signature or Apple notarization.

## Development and testing

Open [Package.swift](Package.swift) in Xcode or run the default tests from the repository root.

```sh
Scripts/swift test
```

For a read-only benchmark, run `dist/MacMonitor.app/Contents/MacOS/MacMonitor --diagnose --measure`. It prints aggregate counts and timing without writing activity history.

The [macOS workflow](.github/workflows/macos.yml) runs the default tests, builds the app and verifies the ZIP. Live integration checks are opt-in. [TESTING.md](TESTING.md) documents the test environment, reproduction steps and remaining validation.

| Source | Responsibility |
| --- | --- |
| [SystemProbe](Sources/SystemProbe/SystemProbe.m) | Native macOS process and device observations |
| [Reader](Sources/MacMonitor/Reader.swift) | Process identity and app grouping |
| [Timeline](Sources/MacMonitor/Timeline.swift) | Alert rules and history retention |
| [Dashboard](Sources/MacMonitor/Dashboard.swift) | SwiftUI dashboard and privacy controls |

When reporting a bug, include your macOS version, Mac architecture, steps to reproduce and what you expected to see. Leave personal paths, activity files, cleanup reports and network archives out of public issues.
