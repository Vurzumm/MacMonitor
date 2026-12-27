import AppKit
import SwiftUI
import UserNotifications
import SystemProbe

@main struct Entry {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--demo") {
            print("Demo mode has been removed. Launch MacMonitor without arguments to start live monitoring.")
            return
        }
        if CommandLine.arguments.contains("--review-leftovers") {
            let scan = LeftoverScanner().scan()
            if CommandLine.arguments.contains("--markdown") {
                print(scan.markdown,terminator:"")
                return
            }
            for group in scan.groups {
                let hint = group.advice
                print(group.single ? "Single" : "Group", group.title, "·", hint.owner, "·", hint.action.rawValue)
                print(hint.evidence, hint.reason)
                print(group.items.map(\.label).joined(separator:", "))
            }
            print("Skipped folders",scan.skipped.sorted())
            if !scan.indexAvailable { print("Spotlight could not be searched. Files matched by identifier are kept.") }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--live-pid") {
            let args = Array(CommandLine.arguments.dropFirst(index+1))
            guard (1...2).contains(args.count),let pid = Int32(args[0]),
                  let member = Member.current(pid),
                  let seconds = Int(args.count == 2 ? args[1] : "30"), (1...600).contains(seconds) else {
                print("Choose one readable process ID and a duration from 1 to 600 seconds.")
                exit(2)
            }
            SingleProcessWatch.run(member,seconds:seconds)
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--review-uploads") {
            let args = Array(CommandLine.arguments.dropFirst(index+1))
            guard let file = args.first,args.count == 1 || (args.count == 3 && args[1] == "--reference") else {
                print("Usage  --review-uploads <archive.har or request body> [--reference <image>]")
                exit(2)
            }
            do {
                let url = URL(fileURLWithPath:file)
                let ref = try args.count == 3 ? UploadImage.Reference(UploadReview.file(URL(fileURLWithPath:args[2]))) : nil
                let report = try UploadReview(data:UploadReview.file(url),requireArchive:url.pathExtension.lowercased() == "har",reference:ref)
                print(report.archive ? "HTTP archive · outbound data only" : "Standalone file · origin unknown")
                print("Bodies read",report.inspected,"· missing",report.missing,"· skipped",report.skipped,"· limited",report.limited)
                print("Decoded images",report.imageCount,"· reference matches",report.matches)
                for entry in report.entries where !entry.images.isEmpty {
                    print("Record",entry.number,entry.method,entry.host ?? "unknown destination","· status",entry.status.map(String.init) ?? "unknown")
                    for image in entry.images {print(image.format,image.width,"×",image.height,"·",image.match.rawValue)}
                }
                print("An export alone cannot verify the sending process, delivery or screen origin.")
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--investigate") {
            let args = CommandLine.arguments.dropFirst(index+1)
            let sample = Reader().read(.current())
            guard let pid = Int32(args.first ?? ""),pid > 1,
                  let m = sample.groups.flatMap(\.members).first(where:{ $0.id.pid == pid }) else {
                print("Choose a running process ID and an optional number of minutes.")
                return
            }
            let scope = NetworkScope(m,sample:sample)
            let result = Investigation.read(m,minutes:Int(args.dropFirst().first ?? "") ?? 30)
            print("Selected",m.name,"· PID",m.id.pid,"· parent",scope.parent?.name ?? "unknown")
            print("Lookback",result.minutes,"minutes · starts",result.starts,"· stops",result.stops,"· positive frame reports",result.frames.count)
            print("Stream setup logs",result.streamSetups,"· screenshot method logs",result.screenshotCalls)
            print("Latest start",result.latestStart?.description ?? "—","· latest stop",result.latestStop?.description ?? "—")
            print("Latest positive frame report",result.frames.last?.description ?? "—","· partial",result.limited || result.error != nil)
            print("Single-window filters",result.singleWindowFilters,"· selected-window filters",result.selectedWindowFilters,"· other display filters",result.displayFilters)
            print("HTTP summaries",result.requests.count,"· sent",result.sent,"· received",result.received,"· near frames",result.nearby.count)
            for period in result.periods.suffix(40) {
                print("Frame reports",period.count,"·",period.first.formatted(date:.omitted,time:.standard),"–",period.last.formatted(date:.omitted,time:.standard))
            }
            if !result.afterStop.isEmpty {
                print("HTTP summaries after the latest stop request",result.afterStop.count,"· sent",result.afterStop.reduce(UInt64(0)){ $0 &+ $1.sent })
            }
            print("OpenAI domain hints",result.domainHints.sorted(),result.explanation)
            let direct = NetworkScope(m,sample:Sample())
            var traffic = TrafficTracker()
            for i in 0...3 {
                if i > 0 { Thread.sleep(forTimeInterval:2) }
                traffic.accept(TrafficSample.read(direct),target:m.id,lastFrame:nil)
            }
            print("Direct sockets",traffic.endpoints.count,"· measured intervals",traffic.intervals,"· observed outgoing byte increments",traffic.count(for:m.id).sent)
            if traffic.last?.failure == true { print("Live traffic unavailable or process identity changed.") }
            if args.contains("--compare-dns") {
                let dns = DNSComparison.resolve()
                print("Current DNS matches only · shared addresses do not identify the destination or contents")
                for key in traffic.endpoints where !key.loopback {
                    print(key.remote,"·",dns.matches(key),"· observed sent",traffic.totals[key]?.sent ?? 0)
                }
                print("Names resolved",dns.addresses.count,"of",DNSComparison.names.count)
            }
            return
        }
        if CommandLine.arguments.contains("--screen-check") {
            CaptureObserver.check(seconds:min(600,max(1,Int(CommandLine.arguments.last ?? "") ?? 20)))
            return
        }
        if CommandLine.arguments.contains("--screen-audit") {
            CaptureObserver.audit(minutes:min(60,max(1,Int(CommandLine.arguments.last ?? "") ?? 15)))
            return
        }
        if CommandLine.arguments.contains("--diagnose") {
            let reader = Reader()
            let start = Date()
            let first = reader.read(.current())
            let setup = Date().timeIntervalSince(start)
            Thread.sleep(forTimeInterval:1)
            let t = Date()
            let s = reader.read(.current())
            let duration = Date().timeIntervalSince(t)
            print("Read-only coverage · no process names or paths")
            print("Visible processes:", first.total, "→",s.total,"Groups:",s.groups.count)
            for kind in [Kind.app,.system,.other] {
                print(kind.rawValue,s.groups.filter { $0.kind == kind }.count)
            }
            print("Linked helpers:",s.groups.filter { $0.kind == .app }.flatMap(\.members).filter { !$0.main }.count,
                  "CPU measurements:",s.groups.flatMap(\.members).compactMap(\.cpu).count)
            print("Windows available:",s.windowsAvailable,"Camera status available:",s.camera != nil,"Audio status available:",s.audioAvailable,"Memory pressure available:",s.pressureAvailable)
            print(String(format:"Cold read %.3f s · next read %.3f s",setup,duration))
            if CommandLine.arguments.contains("--measure") {
                var timeline = Timeline()
                var costs = [Double]()
                var ownCPU = [Double]()
                var footprint: UInt64 = 0
                let pid = ProcessInfo.processInfo.processIdentifier
                for _ in 0..<6 {
                    Thread.sleep(forTimeInterval:2)
                    let began = Date()
                    let snapshot = autoreleasepool { reader.read(.current()) }
                    timeline.accept(snapshot,watches:[])
                    costs.append(Date().timeIntervalSince(began))
                    if let selfRow = snapshot.groups.lazy.flatMap(\.members).first(where:{ $0.id.pid == pid }) {
                        if let cpu = selfRow.cpu { ownCPU.append(cpu) }
                        footprint = max(footprint, selfRow.memory ?? 0)
                    }
                }
                print(String(format:"Six sampling passes + rules, mean %.1f ms",1000 * costs.reduce(0,+) / Double(costs.count)))
                if !ownCPU.isEmpty {
                    print("Sampler only · mean CPU",(ownCPU.reduce(0,+) / Double(ownCPU.count)).percent,"· peak sampled memory",footprint.sizeText)
                }
            }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let monitor = Monitor()
    var window: NSWindow!
    var item: NSStatusItem!
    var menuLabel = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if monitor.bundled { UNUserNotificationCenter.current().delegate = self }
        let controller = NSHostingController(rootView: Dashboard(monitor:monitor))
        window = NSWindow(contentViewController:controller)
        window.delegate = self
        window.title = "MacMonitor"
        window.titleVisibility = .hidden
        window.styleMask = [.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width:1100,height:740))
        window.contentMinSize = NSSize(width:890,height:575)
        window.center()
        window.setFrameAutosaveName("Dashboard")
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.addItem(menuLabel)
        menu.addItem(.separator())
        menu.addItem(withTitle:"Show MacMonitor",action:#selector(openWindow),keyEquivalent:"").target = self
        menu.addItem(withTitle:"Review activity",action:#selector(activity),keyEquivalent:"").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"Quit MacMonitor",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.menu = menu
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle:"Settings…",action:#selector(settings),keyEquivalent:",").target = self
        appMenu.addItem(withTitle:"Close Window", action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        appMenu.addItem(withTitle:"Quit MacMonitor", action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let appEntry = NSMenuItem(); main.addItem(appEntry); appEntry.submenu = appMenu
        let edit = NSMenu(title:"Edit")
        for (title,cmd,key) in [("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle:title,action:Selector(cmd),keyEquivalent:key)
        }
        let editEntry = NSMenuItem(); main.addItem(editEntry); editEntry.submenu = edit
        NSApp.mainMenu = main
        monitor.onChange = { [weak self] in self?.updateItem() }
        monitor.start()
        updateItem()
        openWindow()
    }
    func updateItem() {
        let n = monitor.unread
        let name = n > 0 ? "exclamationmark.shield.fill" : "shield.lefthalf.filled"
        if item.button?.image?.accessibilityDescription != name {
            item.button?.image = NSImage(systemSymbolName:name,accessibilityDescription:name)
        }
        menuLabel.title = (n > 0 ? "\(n) unread alerts" : "MacMonitor · Monitoring")
        item.button?.toolTip = menuLabel.title
    }
    @objc func openWindow() {
        monitor.dashboardVisibility(true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    // An open window may be occluded by another desktop or accessible via
    // assistive technology. Keep its visible status in sync in either case.
    func windowWillClose(_ notification:Notification) { monitor.dashboardVisibility(false) }
    func windowDidMiniaturize(_ notification:Notification) { monitor.dashboardVisibility(false) }
    func windowDidDeminiaturize(_ notification:Notification) { monitor.dashboardVisibility(true) }
    func windowDidBecomeKey(_ notification:Notification) { monitor.dashboardVisibility(true) }
    @objc func activity() { monitor.page = .history; openWindow() }
    @objc func settings() { monitor.page = .settings; openWindow() }
    func applicationDidBecomeActive(_ notification:Notification) { monitor.refreshSettings() }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool { openWindow(); return true }
    func applicationWillTerminate(_ notification:Notification) { monitor.stop() }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler done:@escaping ()->Void) {
        Task { @MainActor [weak self] in self?.activity() }
        done()
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler done:@escaping (UNNotificationPresentationOptions)->Void) {
        done([.banner,.list])
    }
}
