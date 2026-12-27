# MacMonitor verification

**Local build 1.8** · Apple silicon (arm64) · macOS 27.0.1 · Xcode 27.3 (27C47)

This build targets macOS 15 and later. Only the system above was used for live verification. The app runs as a regular user process with no privileged helper or security extension. The desktop checks ran outside the development sandbox so macOS could expose the normal desktop process and window lists. No camera, microphone, Screen Recording or Full Disk Access grants were made for these tests.

## Results

| Area | Result and method |
| --- | --- |
| Automated checks | 78 deterministic tests pass on the source of the current package, rebuilt on December 28, 2026 and still numbered 1.8. The 15 integration tests passed on the earlier 1.8 build and have not been repeated since. The two original desktop capture fixtures ran on 1.1 and were left off for the investigation. |
| Ownership and recommendations | Verified all 28 local results in the release Markdown output. The scanner identified an embedded helper, two Spotlight-indexed development runtimes and four signed app groups. The read-only test produced 18 Keep, 7 Review first and 3 Lower risk results. |
| Cleanup protections | Tests covered unknown owners, signed group conventions, sensitive preferences, a newly discovered nested helper and a cache joined by a preference after the first scan. Confirmed a saved report includes single matches without full local paths or preference values. |
| Leftover scan | The read-only local test without watchlist entries reported 7 multi-item groups and 21 single matches. It found no matching processes, launch jobs or missing bundle paths. It skipped the Cookies folder. No existing program or file was removed. These counts represent possibilities at test time and do not establish uninstallation. |
| Leftover cleanup | A disposable worker ran from a simulated user support folder. The scanner located its PID, blocked cleanup during use and allowed a separate Quit. It then moved the folder to the real Trash, found no match after rescanning and detected its return after restoring the same inode. Also tested opening and closing the review sheet in a hidden window. |
| False positives | Synthetic tests covered installed and reinstalled copies, launch jobs aimed at a missing app, a worker in Trash, same-name processes, a changed job, links, stale file identities, shared folders, system-wide jobs and a missing process list. No real login jobs were registered or stopped. |
| Uninstaller | Read-only discovery found 41 apps on the test Mac. A disposable app and mock preference file were moved into macOS Trash, verified by file identity and restored to their original temporary paths. The post-removal check detected their return. No installed programs or existing data were moved. |
| Uninstaller safeguards | Temporary directories and injected signing records covered duplicate installations, disallowed apps, symlinks, malformed identifiers, helper teams, per-Mac preferences, launch jobs, running executables, unrelated folders, changed selections and partial failures. Checked the minimum dashboard and sheet dimensions with sample data. |
| Single-PID scope | Ran two processes from the same test executable. Each held a separate loopback connection and sent three HTTP requests. The chosen client’s socket addresses stayed disjoint from the other client’s. All three of its HTTP summaries appeared. No summaries from the other PID appeared. The test also rejected a changed process start time. |
| Voluntary request copies | Both test clients connected to the same local socket. Three copies were accepted and three rejected. Only two images from the chosen program were decoded. Verified the socket disappeared after disconnect. The first fixture closed its socket too quickly. The corrected fixture ends its write side and waits for the reader to finish. |
| Outgoing image review | A temporary local server verified three generated requests from a URLSession client. The app’s own fixture exported the bodies it had sent. The packaged inspector matched both image copies and ignored the text control. No third-party traffic was recorded. |
| Direction and coverage | Verified that HTTP responses, received WebSocket frames, image MIME claims, filenames and invalid bytes do not produce image evidence. Tested outgoing text and binary WebSocket frames, multipart, URL-encoded forms, missing bodies, redaction, size bounds, exact pixels despite metadata changes and a different image at the same dimensions. |
| Pattern and layout | A synthetic test placed a unique code inside a larger generated image at reduced size and encoded the result as a JPEG. The marker was detected. A different code did not match. Fixed the upload page's preferred width and verified the smallest supported dashboard. |
| Startup | A metadata lookup was stuck in getxattr on the first live launch. The reader now uses modification time without extended attributes and bounds the wait for asynchronous identity checks. A blocked test lookup left four other processes visible. The packaged app reported panel opening, baseline collection and history loading. |
| Unfinished identity checks | Held lookups open with a gate. Genuine macOS services and a helper seen before its main app raised no alert. An impostor was still reported once its check finished. A watched launch was reported after a slow check and an app that was already running stayed quiet. Copies started by the app itself did not repeat the alert. A cold start on real hardware has not been measured. |
| Failed Spotlight search | `mdfind` exits with 0 even when it cannot search. Each query now includes installed apps as a control. Missing control results, a stopped tool and a failed tool all kept every identifier match and blocked cleanup of an earlier review. Spotlight itself was not turned off for this test. |
| Unreadable history | A file with one unfamiliar event and a damaged file were both set aside. Readable events were kept and later events were saved. Clear and the 168-hour limit removed the copy. |
| Network sampling | Sent 4 KiB over a temporary local TCP connection after taking a baseline. Verified that the counter increased and loopback bytes stayed out of the external total. Synthetic tests cover counter resets, intervals without coverage, parent attribution, reused PIDs, IP comparisons and timing. |
| Investigation panel | Checked the SwiftUI view size and verified that launch with a selected demo PID attached the sheet to its window, then dismissed it. Tested the packaged CLI against a live process without creating any screen stream. |
| Quit and Force Quit | Verified SIGTERM and SIGKILL on disposable workers and direct instances of /bin/sleep. Checked rejection of stale start times, changed paths, already exited workers, unverifiable owners, other accounts, self and essential PIDs. Checked that Cancel is the default and the dialog identifies the PID and executable. |
| Helper selection | An exact PID search chose one helper in a temporary app. Force Quit stopped only that helper. The main app then received a normal AppKit quit, recorded its termination callback and exited. A separate layout test with the expanded process list and stop feedback passed at 890 × 575. |
| Screen capture prototype | ScreenCaptureKit captured a single blank tile owned by the test process. Hiding that tile produced a suspended stream. The stop cleared the match. A separate controller and helper test produced one alert after controller exit and then closed the session. |
| Real process lifecycle | A temporary AppKit window appeared, closed, left its main process running, then the main process exited. A real child process remained. The group kept its app name until the helper stopped. |
| Alert evidence | The integration test injected the signing team and microphone status. It verified the initial input alert, continued input after the window closed and continued input after exit. It read the three events back from an isolated local history and checked the end of the input session. |
| Ownership | Exercised bundle containment, matching and conflicting developer teams, unknown owners, a shared name, process ID reuse, relaunch under the same path and identity changes at a watched location. |
| Performance | Simulated heavy CPU for 20, 59, 60 and 180 seconds. Expected cumulative warning counts of 0, 0, 1 and 1 passed. Recovery, new instances, missing values and memory pressure were also checked. |
| Privacy | Replayed first use, repeated foreground use, new background sessions, unknown camera use, unavailable devices, uncertain audio attribution and capability hints. No alert assigned camera activity to a coincident app launch. |
| History | Exercised file write and read, clearing, read status, automatic expiry at 168 hours, first use after expiry, interrupted samples and a quiet monitoring gap across restart. |
| Interface | Used the native demo and live desktop dashboard. Verified the macOS and Needs review filters, searched for WindowServer, expanded it to inspect Apple identity, description and parent PID, cleared the query and restored All. Checked the demo watchlist and helper navigation, privacy checks and settings. |
| Packaging | Release executable built for arm64. The Info.plist, ad hoc signature, ZIP structure and byte comparison of archived and bundled executables passed. |

The real-window test initially failed. macOS returned a process path under `/private/var` while the app bundle used `/var`. Comparing their raw strings could classify the main executable as a helper. The reader now resolves filesystem aliases and the test asserts both the main PID and the surviving helper's identity.

## Screen capture prototype

The original menu experiment observed one additional system item during the stream, without a reliable application identity. The shipping prototype uses only filtered, normally redacted diagnostic events. It ignores window descriptions and never starts its own capture session. Only the separate test fixture uses ScreenCaptureKit to generate synthetic content.

Each match needs a screen output registration, the client stream start, a matching client PID reported by the system service, a session start on that service thread and an advancing frame time with positive screen-frame counts. The live reader checks process start time and executable path. Joining the events relies on observed implementation details and can fail with missing, reordered or concurrent messages. The tracker rejects ambiguous or stale matches, expires quiet reports after nine seconds, and waits for a full reporting interval after loss of window visibility or exit. Normal frame reports were about five seconds apart on this Mac.

The real helper test used a controller window and a child process with a separate floating, solid-color test tile. The controller closed its normal window at five seconds and exited at eight. The helper kept streaming only its own tile for about 21 seconds. An injected test team allowed both ad hoc binaries to exercise the verified-helper path. The process IDs, windows, stream and frame reports were live. No production ownership rule was relaxed. The test fixtures use accessory mode so the helper does not hide the controller when launched.

The monitor cannot distinguish an AI model reading a frame from ordinary app activity, determine whether a frame was transmitted, or reconstruct past window state. Unobserved screenshots, accessibility reads, and alternate APIs remain gaps. Only macOS 27.0.1 has been tested for the diagnostic message formats.

## Reproduce the local upload check

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc Scripts/TestUpload.swift -o .build/TestUpload
.build/TestUpload --fixture
dist/MacMonitor.app/Contents/MacOS/MacMonitor --review-uploads .build/upload-test.har --reference .build/upload-reference.png
```

The fixture sends synthetic data only to a temporary server bound to 127.0.0.1. It generates its own HAR-style test data. A separate Instruments test was cancelled at the HTTP privacy warning. Its table of contents reported zero duration and no HTTP tables. No authenticated app was traced. Real third-party HAR variants, incomplete bodies and different image encoders require separate testing.

Run `Scripts/swift test -Xswiftc -DLIVE_CONTROL_TEST --filter IsolatedTests` for the two-process fixture. It compiles the example in a temporary folder, compares the kernel peer IDs, and checks isolation without requiring Screen Recording, a packet tap or changes to network trust. A single-PID observation can miss short connections, protocols that emit no HTTP diagnostics and traffic forwarded through a different process. The test verifies data voluntarily exported by cooperating processes. It cannot establish what an unrelated third-party app sent.

## Network and process controls

On version 1.2 the packaged investigation command reproduced the helper's stream and HTTP summary times. DNS was checked against public hostnames separately. The matching code was tested using synthetic addresses. Traffic counter tests use only the local loopback interface. No user app was force-quit. The 1.5 tests exercised normal AppKit quit without a save prompt. Actual save prompts, a supervisor restart, clicking through the confirmation dialog and administrator authentication in Activity Monitor still need independent UI validation.

The first stop fixture copied a system executable and could not locate the temporary worker. The final test builds a tiny sleeping worker from source, locates it by its parent and exact path, and verifies the exit signals. The production checks were left in place.

## Measured overhead of the original process monitor

- In the release diagnostic, the second scan saw 540 processes in 458 groups. It counted 18 app groups, 79 linked helpers, 421 macOS processes and 19 other processes. There were 358 CPU measurements. The window, camera, audio and memory pressure queries were available.
- The initial scan took 0.908 seconds and the next took 0.012 seconds. Six additional sampling passes including the alert rules averaged 11.8 ms. This diagnostic, with no dashboard, averaged 0.3% of one CPU core and peaked at 13.1 MB of sampled memory footprint.
- In a separate run with the dashboard open, total process CPU time went from 0.72 s to 0.92 s over 12 seconds, approximately 1.7% of one core. The two resident memory readings were approximately 127 and 121 MiB. These readings include the interface and use a different memory metric from the diagnostic.

These are short observations on one machine. Process counts vary between scans. The number of groups is smaller than the number of processes because related tasks share a row. A readable camera or audio status indicates that the status query worked. It says nothing about recording or the completeness of device coverage.

## Repeat the tests

Run from the repository root. The desktop test briefly displays a labeled window, compiles a disposable local fixture and removes the fixture after both processes stop. It never captures content. No real watchlist or notification changes are needed.

```sh
Scripts/swift test
Scripts/swift test -Xswiftc -DLIVE_CONTROL_TEST
Scripts/swift test -Xswiftc -DLIVE_HELPER_TEST
Scripts/build-tile.sh
Scripts/swift test -Xswiftc -DLIVE_SCREEN_TEST -Xswiftc -DLIVE_HELPER_TEST
dist/MacMonitor.app/Contents/MacOS/MacMonitor --screen-check 30
dist/MacMonitor.app/Contents/MacOS/MacMonitor --screen-audit 15
dist/MacMonitor.app/Contents/MacOS/MacMonitor --diagnose --measure
codesign --verify --strict dist/MacMonitor.app
unzip -tq dist/MacMonitor.zip
```

For a live check, open `dist/MacMonitor.app`, launch Calculator and search for it in **Processes → All**. Quit Calculator and verify that its main process disappears after the next refresh.

## Remaining validation before wider distribution

- **Hardware and attribution.** Test real camera, external microphone, virtual audio input, concurrent apps and denied access on a dedicated test Mac. Compare with Control Center. The device observations in the alert tests were simulated.
- **Screen privacy.** Check settings navigation on each supported OS. Compare an idle permission holder, a sharing session and a single screenshot with the system indicators. The app offers guidance and cannot identify every screen capture, Accessibility read or remote session.
- **Lifecycle and delivery.** Test opt-in notification delivery including Focus, login registration, actual sleep and wake, account switching, minimizing, multiple desktops and permission changes. The automated time and gap tests use controlled timestamps.
- **Compatibility and usability.** Run the same suite on macOS 15 and 26, a separate standard account, different displays, light and dark appearances, VoiceOver and keyboard-only navigation. Compare long-running CPU, memory, power use and detection latency across idle, call and sync workloads.
- **Distribution.** The build has a local ad hoc signature. Developer ID signing, notarization and clean-device installation remain outside this local build.

See the [guide](README.md) for threshold definitions, retention and an explanation of each privacy check.
