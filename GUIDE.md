# MacMonitor user guide

[Install MacMonitor](README.md#install-macmonitor) to follow the steps below. Optional Terminal examples assume a [source checkout](README.md#build-and-run) and run from the repository root.

- [Get started](#get-started)
- [Uninstall an app and review its files](#uninstall-an-app-and-review-its-files)
- [Clean up after an app is already gone](#clean-up-after-an-app-is-already-gone)
- [Check for screen activity after closing an app](#check-for-screen-activity-after-closing-an-app)
- [Compare screen activity with network traffic](#compare-screen-activity-with-network-traffic)
- [Live copies from a cooperating app](#live-copies-from-a-cooperating-app)
- [Look for a screenshot in exported data](#look-for-a-screenshot-in-exported-data)
- [Stop a process](#stop-a-process)
- [Investigate an unexpected alert](#investigate-an-unexpected-alert)
- [Privacy coverage](#privacy-coverage)
- [When alerts fire](#when-alerts-fire)
- [Data on this Mac](#data-on-this-mac)

## Get started

1. Open **Applications → MacMonitor**. The **Processes** page starts monitoring immediately. Choose **All** and search by app name or process ID.
2. Select **Enable notifications** and approve the macOS prompt if you want system banners. Each banner hides app names. The shield in the menu bar and **Activity** show unread alerts even if Focus silences notifications.
3. Go to **Processes → Needs review**. Expand any row to see the explanation, developer identity, file location and individual processes. Use the star to watch future launches. **Watchlist → Add app** also works when an app is closed.
4. Choose **Privacy checks** to review sensitive access, especially **Screen Recording** and **Accessibility** for an assistant that works with other apps. The buttons open System Settings. If a link lands on the main page, go to **Privacy & Security** and select the named item.
5. Close the window to keep monitoring from the menu bar. Choose **Quit MacMonitor** or press ⌘Q to stop. **Settings → Open MacMonitor at login** is optional.

## Uninstall an app and review its files

1. Open **Uninstaller** to find an installed app, including one that is closed. The list covers `/Applications`, `~/Applications` and up to two levels of subfolders. Use **Choose app…** for another standalone app in your home folder. You can also expand or right-click an eligible app in **Processes** and choose **Uninstall…**.
2. Check the app name, full path and publisher. If the developer supplies an uninstaller, use that first, especially for apps with system extensions, login items or privileged services. MacMonitor highlights possible uninstallers and some related components for review in Finder. It never runs a discovered program. See [Apple’s guide to uninstalling apps](https://support.apple.com/en-us/102610).
3. Save any work. Quit the app and its helpers using **Stop → Quit…**. Click **Refresh** after they exit. Refresh clears previous file choices. If you select a folder with a running executable inside it, quit that process or deselect the folder.
4. Only the app and its bundled components are selected by default. **Select related files** adds identifier matches and matching per-user login jobs. Review the paths and uncheck anything you want to keep. **App data and sandbox folders may contain documents, profiles or unsynced work.** The folder button shows an item in Finder. Folders matched only by name require individual selection because another program may use them.
5. Choose **Move to Trash…** and confirm. MacMonitor checks the app identity, selected paths and running processes again. It moves the app first and stops at the first error. Review the results for anything left in place. **Check again** looks for reappearing items at the original paths. It never moves them automatically.
6. MacMonitor never empties Trash. To undo a move, open Trash in Finder and use **Put Back** where available or return the item to the original path shown in the results. Keep a backup of irreplaceable data.

### What the scan covers

MacMonitor looks in the current account’s Library for caches, logs, preferences including per-Mac settings, saved windows, Application Support, sandbox containers, WebKit and HTTP data, cookies and app scripts. It checks the signed app identifier and matching bundled helper identifiers. A helper must have the same signing team and an identifier under the app’s own identifier. If another installation with the same identifier is found in the scanned folders, MacMonitor omits the shared data matches. For an unverified app it still offers removal of the bundle and checks for user login jobs that point directly into it.

No scan can establish that every trace is gone. Other locations, protected data, copies outside the search folders, apps that register services separately and components shared across apps may need manual review. MacMonitor excludes macOS apps, itself, links, nested app bundles, hidden directories and apps inside the user's Library. It leaves shared group containers, system-wide jobs, Keychain entries, cloud accounts, subscriptions, user files outside the chosen folders and other accounts’ data alone. Moving a login job does not unload a running service. Permissions, the MacMonitor watchlist and privacy history are managed separately. Removing an app from /Applications can affect other users.

## Clean up after an app is already gone

Choose **Uninstaller → Scan for leftovers…**. This local, read-only scan also works for programs removed before MacMonitor was installed. It checks standard per-user Library folders, current processes, watchlist paths and launch jobs. It compares possible owners with the Applications folders, [apps registered with macOS](https://developer.apple.com/documentation/appkit/nsworkspace/urlsforapplications%28withbundleidentifier%3A%29), Spotlight application metadata, common embedded helper directories and identifiers in signed app entitlements. A local name catalog provides hints for known app and service identifiers. A catalog match alone cannot verify ownership. If Spotlight cannot be searched, for example because indexing is off, files matched by identifier are marked **Keep** and the window says so.

Use **All recommendations** to choose a category. Each row shows its evidence and explains the impact of removing each type of file. **Keep** protects linked apps, system groups, shared settings and other sensitive matches from cleanup. After quitting a live process, scan again. **Review first** means files may contain valuable or uncertain data. **Lower risk** is reserved for recognized cache-only groups. Close related software and check for required offline data or crash diagnostics. Apps may need to rebuild or download cache files. See [Apple’s file storage guidance](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/FileSystemOverview/FileSystemOverview.html).

Results stay in memory unless you choose **Save report…**. The Markdown file includes every group from the scan, independent of the current filters. It contains program names, identifiers, file categories, evidence and recommendations. Keep reports private. From Terminal, the executable also supports `--review-leftovers` and `--review-leftovers --markdown` for a read-only scan without watchlist entries.

- **Running at scan** shows how many executable paths matched at the last scan. The details pane shows current matches and PIDs. Save your work and choose **Stop → Quit…** for an individual process. Force Quit can lose work. A similar name alone never links a process to a file.
- **Missing app path** means that the old bundle path is missing or in Trash. An app may have moved. Check the exact paths and verify you no longer need that program.
- **Possible matches** can include plug-ins, shared services and development builds outside Applications. Single matches are visible by default. Uncheck **Include single matches** to focus on larger groups and background activity. Searching by app name or identifier also checks hidden single matches.
- **Login jobs** can restart helpers. A folder button reveals the file in Finder. MacMonitor offers removal of matching user-owned jobs. System-wide jobs are for review only. Moving a job to Trash does not unload a service that macOS already started. If a helper keeps returning, save your work, review **System Settings → General → Login Items & Extensions** and consult the developer’s removal instructions. See [Apple’s launch service guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html).

No files are preselected. Check each path before choosing **Move to Trash…**. Folders can contain saved work. The app rescans before moving anything and blocks cleanup if it detects running matches, a replacement file or a change in the app evidence. Review the results for errors or reappearing paths. **Scan again** refreshes the full list. You can restore items from Trash in Finder.

This scan excludes shared group containers and arbitrary folders with no recognizable app identity. It cannot establish that a file is unused. Missing process paths, protected locations, detached drives and custom startup mechanisms can limit coverage. A skipped location appears at the bottom of the window.

## Check for screen activity after closing an app

Choose **Screen activity → Observe** before starting an app's screen-sharing feature. The setting is optional. The prototype can also be enabled for just the current launch with `--screen-prototype`. Close the other app's last normal window, wait about 15 seconds, then quit it if appropriate. Leave MacMonitor running. Check **Screen activity** and **Activity** for the app name, reporting process and the time of the last evidence.

| Screen activity | Interpretation |
| --- | --- |
| Likely source | A screen output and start request from that process matched a macOS capture session with recent positive frame counts. This association is experimental. |
| Stream suspended | The system reported a pause. A stream can stay open even when new content stops arriving. |
| Frames after app exit | A linked helper remained after the main process disappeared, and a complete later reporting interval showed frames. |
| Unknown source | The system reported frames but the observer couldn't reliably match the current process. This includes some streams started before observation. |
| No attributed frames | No current match. Check the macOS sharing menu if concerned. |

The prototype uses a tightly filtered local `/usr/bin/log stream` as the signed-in user. MacMonitor reads stream lifecycle messages from ScreenCaptureKit and frame counts from Apple's capture service. It does not require Accessibility or Screen Recording approval. Raw messages, paths, stream tokens and frame counts stay out of the event file. There is no private logging or remote service. Turning off Observe stops the live log reader. Diagnostic formats can change or be unavailable. A running listener alone cannot prove coverage.

The detector cannot establish what content was captured, whether a person or AI inspected it, or whether the app saved or sent it. A background tool can read information through other mechanisms. A missing window can also mean the app is hidden, minimized or on another desktop.

## Compare screen activity with network traffic

1. Open **Processes**, search for the executable or PID and expand the app. Select **Investigate** on the precise helper you want to check. You can also start from **Screen activity**. The selected process and parent PID appear at the top.
2. **Live · selected PID** starts automatically with just the chosen process. It samples numeric TCP and UDP connection counters about once per second and listens for that process’s Apple HTTP summary and screen method diagnostics. The graph shows the last minute of measured traffic. **Stop watching** pauses collection and clears supplied copies. The process keeps running. **New session** resets the counters. Changing tabs or closing the panel ends the live session. If the process exits or its identity becomes unavailable, select the current process again. No automatic name-based reconnection occurs.
3. **History** is separate. Choose **15**, **30** or **60 minutes**. **Refresh** rereads the available macOS diagnostics. Expand **When frames were reported** to see clusters of positive frame reports. A gap over 12 seconds starts another group. Start and stop requests can repeat. A window filter describes a requested scope and cannot establish what content the app received.
4. Expand **Recent requests** in History. The app checks Apple HTTP summaries with the same executable, PID and process lifetime. The timestamps are completion times. A request labeled **Near frames** finished within five seconds of a positive frame report. A request can finish after a stop even if it started earlier. Many network clients leave no such summaries.
5. To deliberately include other processes, use **Related processes → Start comparison**. This samples numeric connections about every three seconds for the selected process, identified siblings in the app and any recognized parent app and helpers. Leave the tab to end the comparison. A parent, proxy or system service can transmit data on another process’s behalf. These transfers may be invisible in the selected PID view.
6. Optionally select **Compare DNS**. This sends ordinary forward lookups for `chatgpt.com`, `chat.openai.com` and `api.openai.com` to your configured resolver. Only these fixed names are queried. The app compares addresses on the Mac. Shared addresses, changing DNS answers, VPNs and relays make this a clue only. The app never connects to an observed peer or reads packet bodies.

The live scope controls network observation. MacMonitor’s general task list and any enabled screen alerts continue as usual. Each socket has a separate baseline. First sightings, counter decreases, missing samples and long gaps contribute no delta. A short transfer can yield an HTTP summary with no observed counter increase. Never add HTTP and socket totals together. Loopback is shown separately. Local network peers may still be counted.

Network observations are held in memory for this panel. They are excluded from Activity. A time match, byte count, developer signature or IP match cannot establish the contents or recipient of an upload. A zero count means no increase was measured. The operating system may retain its own logs.

For a single-PID check from Terminal, replace `1234` with a current PID. The first command observes that PID for 60 seconds (1–600 seconds supported). Terminal output can include the target’s remote addresses. The second prints a historical summary and samples direct sockets for about six seconds. Add `--compare-dns` to the second command to request forward lookups and print remote endpoints.

```sh
dist/MacMonitor.app/Contents/MacOS/MacMonitor --live-pid 1234 60
dist/MacMonitor.app/Contents/MacOS/MacMonitor --investigate 1234 60
```

## Live copies from a cooperating app

Encrypted traffic does not expose request bodies to the live counters. **Live request copies → Allow copies…** is an optional local interface for programs you control that can export their own data. A program needs explicit support for this interface. No compatible export has been established for SkyComputerUseService. Starting the channel by itself cannot show that helper’s screenshots.

After confirmation, MacMonitor creates a temporary UNIX domain stream socket inside a private directory. It opens no network port and changes no proxy or certificate settings. A participating program connects from the selected process, sends one sanitized body up to 4 MiB per connection, ends its write side and waits for the receiver to close. No headers, passwords, tokens or personal data should be sent. The receiver checks the kernel-reported connecting PID and user ID before reading, and rechecks executable and start time around receipt. Keep the sender alive. Copies must complete within two seconds.

The panel shows format labels, byte counts and up to three local image previews per copy. The ten most recent summaries and previews are kept in memory. Use **Disconnect and clear** to remove them. A copy is a statement by that program. MacMonitor cannot certify it was delivered, that it originated on the screen, or that the app provided every request.

For a local example, build [TestUpload.swift](Scripts/TestUpload.swift) with Xcode installed. It sends generated images and text to itself on loopback. Open **Processes**, search for its printed PID, choose **Investigate → Allow copies…** and paste the displayed socket path at the fixture prompt. The test app keeps running until you press Return.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc Scripts/TestUpload.swift -o .build/TestUpload
.build/TestUpload --share-copies
```

## Look for a screenshot in exported data

Open **Upload review** directly, or choose **Investigate → Review an export**. This works across programs when you have a readable export. The inspector is separate from the live counters. It never assumes the selected process made the requests in a file.

1. **Check the source.** Look for an app-provided diagnostic export that includes outbound bodies, an authorized test server’s copy of the incoming request or a browser HTTP archive (HAR). Use only a controlled test session without sensitive content. Keep the source file private. Chrome’s Network panel offers **Export HAR (sanitized)**, which omits certain sensitive headers. Bodies and URLs may still contain personal information. A browser export covers the inspected browser session and cannot establish what a separate desktop helper transmitted. [Chrome’s Network reference](https://developer.chrome.com/docs/devtools/network/reference)
2. **Choose evidence to look for.** If you have a known screenshot, choose **Choose reference…** first. Alternatively, select **Create pattern**, leave this page visible and use the app’s ordinary sharing feature on an otherwise blank test screen. This creates a random local QR code. MacMonitor never captures the screen. A capture restricted to another window will omit the pattern.
3. **Load the result.** Select **Open HAR…** for a HAR or **Open request body…** for a single outgoing body. A standalone body has no verifiable destination or sender. The inspector shows the destination hostname, method, timestamp and status if present in the archive. For a WebSocket message, the two numbers identify the archive entry and message. Choose **Reveal image** to see a small local preview. No raw request text, cookies, credentials, URL paths or query strings appear in the report.
4. **Check the evidence.** Identical bytes verify a copy of the reference. A pixel match compares the first decoded images at the same dimensions in 8-bit sRGB. A pattern match means that image contained the current code, even if the image was recompressed. Any of these could come from a file upload. To establish screen capture, use an otherwise unique screen-only pattern and independently verify the test app, time and destination. A recorded response status by itself cannot prove receipt of a particular image. Separate server evidence can help confirm receipt.
5. **Clear the review.** Results, the optional reference and the pattern stay in app memory until you clear or leave the page. The screen activity log never receives them. The original files remain wherever you saved them.

The reader recognizes PNG, JPEG, GIF, WebP and some HEIF or AVIF images that macOS can decode. It checks request data, including common JSON base64, data URLs, HAR parameters, URL-encoded forms, multipart files and explicitly outgoing text and binary frames in compatible archives. It ignores response bodies and received frames. The WebSocket reader follows the [Chromium HAR fields](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/front_end/models/har/Log.ts) and [send direction](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/front_end/core/sdk/NetworkRequest.ts).

At most 32 MiB per file, 12 MiB per decoded body, 5,000 entries, 64 images and 20 megapixels per image are supported. The scanner also limits nesting and total pixels. Omitted data, encrypted fields, compressed or proprietary formats, video and fragmented transfers can be missed. No match cannot exclude transmission. Past network counters cannot reconstruct request bodies.

**Privacy warning.** Avoid recording a personal Mac’s general HTTP traffic to obtain a file. Apple warns its HTTP Traffic instrument can store sensitive content in plaintext in the trace and system logs. During testing on this Mac, even selecting a single test app prompted a warning about system-wide collection. MacMonitor does not start that recorder. [Apple’s HTTP Traffic documentation](https://developer.apple.com/documentation/foundation/analyzing-http-traffic-with-instruments)

To try this with synthetic data, run the following commands after building the app. The fixture sends requests to a temporary local server and writes both files under `.build/`. Expect two matching images across three requests.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc Scripts/TestUpload.swift -o .build/TestUpload
.build/TestUpload --fixture
dist/MacMonitor.app/Contents/MacOS/MacMonitor --review-uploads .build/upload-test.har --reference .build/upload-reference.png
```

## Stop a process

In **Processes**, click **Stop** on a row or right-click it. For apps with helpers, choose one process by its name and PID (process ID). You can also expand the app and use the helper’s own **Stop** menu. Searching for an exact PID targets that process in the matching group. Check the name, parent and path before confirming.

Try **Quit…** first. It requests a normal app quit where available and sends a termination signal to other processes. **Force Quit…** immediately ends the selected process and can lose unsaved work. Both actions require confirmation. **Cancel** is the default. MacMonitor checks for exit after 1.5 seconds. An app may need more time to save or may restart a helper. Force Quit always requires a separate decision. Stopping a process does not revoke its permissions.

MacMonitor can stop verified processes owned by your account, including macOS tools running as you. It warns when stopping a macOS component could interrupt your desktop. MacMonitor rechecks the PID, executable, start time and ownership immediately before acting. **Quit MacMonitor** closes the monitor itself. PIDs 0 and 1 stay protected.

For another account’s process or an unverifiable identity, choose **Copy PID**, then **Review in Activity Monitor…**. Select **View → All Processes** and check the current name and PID before using Stop there. macOS may ask for administrator authentication or deny the request. See [Apple’s Activity Monitor guide](https://support.apple.com/guide/activity-monitor/quit-a-process-actmntr1002/mac).

## Investigate an unexpected alert

Start in **Activity**. Check the time, what was observed and the reason for the alert. **Show current process** appears when one running app matches the saved signing identity. Expand its row and look for the helper marked with active input, or sort by CPU or memory. Search also accepts a helper name or an exact process ID.

For example, a meeting app can quit while an audio helper continues to run. If the helper sits inside the app bundle and its signing identity agrees with the app, MacMonitor keeps it under the app's name. An audio event names the process that reported input. If the signal has no reliable process match, the event says **Unknown app**. Check Control Center for additional details. A coincident app launch alone cannot establish who used a device.

| What you see | How to read it |
| --- | --- |
| Apps and their helpers | The enclosing app and linked helper processes. Apple apps are included here. |
| macOS system processes | Apple system executables in recognized OS locations, plus the kernel. Common services have plain-language descriptions. Shared services appear separately. |
| Other background processes | MacMonitor could not establish an app owner. Expand the row to inspect the available evidence. |
| No visible window | The app is still running. Hiding, minimizing, moving to another desktop and closing a window can look alike. |
| App exited · Helper running | MacMonitor observed the main process disappear while a linked helper remained. |
| Review access | A local rule matched a possible AI, meeting, recording or remote-access tool running in the background. The catalog is small and name matches can be wrong. Check permissions and the sharing menu. |
| Check identity | For example, a watched app's signing identity changed, or an unverified executable mimics a familiar system name. Investigate the location and publisher. |
| High background use | The group met the performance rule for at least 60 continuous seconds. Sort by CPU or memory to find the busy process. |

A signature check helps identify an executable. It cannot certify safety. A review flag can have a benign cause and an unflagged app can still be harmful. MacMonitor includes no antivirus scanner, quarantine or automated remediation.

The process list keeps updating when a file identity check runs slowly. Until then the row says **Checking identity…** and raises no identity or access warning. Publisher details and grouping can change when checks complete. Automatic file inspection skips mounted volumes and selected personal folders such as Desktop, Documents and Downloads. Processes there can still appear with an unverified publisher or without an app grouping.

## Privacy coverage

| Permission | What MacMonitor checks | Additional check |
| --- | --- | --- |
| Camera | Whether a camera device reports activity. The process is unknown. | Check the camera indicator and Control Center. |
| Microphone | Process-level audio input when available. A single built-in input is labeled as microphone use. External or virtual sources can appear as generic audio input. | Compare the process with the app you expect to be using audio. Input does not establish that a recording was saved. |
| Screen Recording | Optional experimental ScreenCaptureKit stream detection, app capability hints and guided review. | Check the macOS sharing menu and Screen & System Audio Recording settings. |
| Input Monitoring | Guided review | Look for unexpected access to keyboard, mouse and trackpad input. |
| Accessibility | Guided review | Check tools that can read interface elements or control other apps. |
| Automation | Guided review | Expand apps to see which other apps they can control. |
| Full Disk Access | Guided review | Review broad access to protected files. MacMonitor itself does not require this permission. |
| Remote Desktop | Guided review | Also inspect General → Sharing for Screen Sharing and Remote Management. |

Single screenshots, background interface reads and recording or sharing sessions can go undetected. The app does not read the system privacy database or list all grants. A permission shows what an app may be able to do. Absence of an alert provides no guarantee that the screen is private.

## When alerts fire

- The monitor samples approximately every two seconds. Privacy alerts fire on detection. Short sessions or launches between samples may be missed. If a device status is unavailable, the dashboard indicates the gap.
- Each observed camera session or unassigned input session alerts immediately. For identified audio input, the first use of a resource within the last seven days and every new background session alert. Repeated foreground sessions enter history quietly. Continuing input can alert again as the last visible window disappears and as the main app exits.
- Watchlist launches alert, even if the identity check finishes later. Apps already running at startup are listed quietly. Extra copies that an app starts itself do not alert. A second instance opened separately does. A new or changed identity or background-access concern can alert independently of the watchlist. Multiple alerts from one sample share a single banner.
- Performance alerts require no visible window or an observed main-app exit. The starting thresholds are **80% of one CPU core** or **1 GiB of measured memory while system memory pressure is elevated**. A sustained episode warns once after 60 seconds. Recovery resets the timer.
- In the table, 100% CPU means one processor core. An em dash indicates an unavailable reading. An asterisk marks a partial group total. macOS can restrict access to some processes.

## Data on this Mac

The activity file lives at `~/Library/Application Support/MacMonitor/activity.json`. It contains event times, app or process names, reasons, observed activity, signed identifiers when available and read state. History excludes screen images, audio, window titles, keystrokes, document contents and executable paths. The app requests backup exclusion and restricts file permissions to the current user. The JSON file has no separate application-level encryption.

Events expire 168 hours after their start. Cleanup runs during sampling and on launch and wake. A stopped monitor cannot delete records until it runs again. If part of the file cannot be read, MacMonitor keeps the events it understands, moves the original to `activity-unreadable.json` in the same folder and continues saving. That copy is removed within the same 168 hours. **Activity → Clear…** removes local events, any such copy and associated notifications. The next observation can trigger another first-use alert. The watchlist, including selected app paths, is stored separately in preferences and remains until removed. No account, cloud service, telemetry or elevated helper is used.
