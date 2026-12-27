import SwiftUI
import UserNotifications
import ServiceManagement
import UniformTypeIdentifiers

enum Page: String, CaseIterable {
    case processes = "Processes", screen = "Screen activity", uploads = "Upload review", checks = "Privacy checks", watched = "Watchlist", history = "Activity", uninstaller = "Uninstaller", settings = "Settings"
    var icon: String {
        switch self {
        case .processes: "waveform.path.ecg.rectangle"
        case .screen: "display"
        case .uploads: "arrow.up.doc"
        case .checks: "hand.raised"
        case .watched: "star"
        case .history: "clock.arrow.circlepath"
        case .uninstaller: "trash"
        case .settings: "gearshape"
        }
    }
}

@MainActor final class Monitor: ObservableObject {
    @Published var page = Page.processes
    @Published var investigation: ProcessTarget?
    @Published var removal: RemovalRequest?
    @Published var showLeftovers = false
    @Published var stopping = Set<TaskID>()
    @Published var stopNotice:StopNotice?
    private var inspectOnLaunch: Int32?
    @Published private(set) var sample: Sample?
    @Published private(set) var events: [Event] = []
    @Published private(set) var watches: [Watch] = []
    @Published private(set) var warnings = Set<String>()
    @Published var storageError: String?
    @Published private(set) var hasUnreadableHistory = false
    @Published var error: String?
    @Published var notifications = UNAuthorizationStatus.notDetermined
    @Published var login = false
    @Published var loginNeedsApproval = false
    @Published var latest: Event?
    @Published var expanded = Set<String>()
    @Published var query = ""
    @Published var listMode = "All"
    private var history: HistoryStore?
    private var timeline = Timeline()
    private var timer: Timer?
    private var reader = Reader()
    private let capture = CaptureObserver()
    @Published private(set) var screenEnabled = false
    private var busy = false
    private var sleeping = false
    private var resetNext = true
    private var generation = 0
    private var dashboardVisible = true
    private var latestSample: Sample?
    private let work = DispatchQueue(label:"macmonitor.snapshot",qos:.utility)
    let demo: Bool
    private let defaults = UserDefaults.standard
    var onChange: (() -> Void)?
    var unread: Int { events.filter(\.unread).count }
    var bundled: Bool { Bundle.main.bundleURL.pathExtension == "app" && !demo }
    var runningAtLogin: SMAppService { .mainApp }

    init(fixture: Sample? = nil, arguments:[String] = CommandLine.arguments, folder: URL? = nil) {
        self.demo = fixture != nil
        if let index = arguments.firstIndex(of:"--inspect-pid"), index + 1 < arguments.count {
            inspectOnLaunch = Int32(arguments[index+1])
        }
        if let fixture { sample = fixture; return }
        if let data = defaults.data(forKey:"watchlist"),
           let saved = try? JSONDecoder().decode([Watch].self,from:data) { watches = saved }
        do {
            let folder = try folder ?? FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
                .appendingPathComponent("MacMonitor",isDirectory:true)
            let store = try HistoryStore(folder:folder)
            history = store
            timeline = Timeline(events: try store.read())
            timeline.expire(at:Date())
            store.purge(at:Date())
            hasUnreadableHistory = store.asideExpires != nil
            publish(save:timeline.revision != 0 || hasUnreadableHistory)
        } catch { storageError = "Could not read the local history. \(error.localizedDescription)"; history = nil }
    }

    func start() {
        guard !demo else { return }
        if CommandLine.arguments.contains("--screen-prototype") {
            page = .screen
            setScreen(true)
        } else if defaults.bool(forKey:"screenEvents") {
            setScreen(true)
        }
        if CommandLine.arguments.contains("--uploads") { page = .uploads }
        if CommandLine.arguments.contains("--processes") { page = .processes }
        if CommandLine.arguments.contains("--uninstaller") { page = .uninstaller }
        if CommandLine.arguments.contains("--leftovers") {
            page = .uninstaller
            showLeftovers = true
        }
        refreshSettings()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            nc.addObserver(self,selector:#selector(pause),name:name,object:nil)
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(self,selector:#selector(resume),name:name,object:nil)
        }
        let t = Timer(timeInterval:2,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 0.15
        RunLoop.main.add(t,forMode:.common)
        timer = t
        tick()
    }
    @objc func pause() {
        generation += 1
        sleeping = true
        capture.stop()
        timeline.interrupt()
        publish(save:true)
    }
    @objc func resume() {
        sleeping = false
        if screenEnabled { capture.start() }
        resetNext = true
        timeline.expire(at:Date())
        publish(save:true)
        tick()
    }
    func stop() {
        timer?.invalidate()
        if !demo { pause() }
    }
    func setScreen(_ enabled: Bool, persist:Bool = false) {
        guard !demo else { return }
        screenEnabled = enabled
        if persist { defaults.set(enabled,forKey:"screenEvents") }
        if enabled { capture.start() } else { capture.stop() }
        if timer != nil { tick() }
    }
    func dashboardVisibility(_ visible: Bool) {
        guard !demo, visible != dashboardVisible else { return }
        dashboardVisible = visible
        if visible { sample = latestSample }
    }
    private func tick() {
        guard !busy, !sleeping else { return }
        busy = true
        let desktop = Desktop.current()
        let version = generation
        let reset = resetNext
        resetNext = false
        let reader = reader
        work.async { [weak self] in
            let next = autoreleasepool { reader.read(desktop,reset:reset) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.generation == version else { return }
                self.ingest(next)
            }
        }
    }
    func ingest(_ raw: Sample) {
        var next = raw
        if screenEnabled { capture.attach(&next) }
        if hasUnreadableHistory {
            history?.purge(at:next.time)
            hasUnreadableHistory = history?.asideExpires != nil
        }
        let revision = timeline.revision
        let alerts = timeline.accept(next,watches:watches)
        latestSample = next
        if dashboardVisible || sample == nil { sample = next }
        if let pid = inspectOnLaunch, next.processAvailable {
            inspectOnLaunch = nil
            if let group = next.groups.first(where:{ $0.members.contains { $0.id.pid == pid } }),
               let member = group.members.first(where:{ $0.id.pid == pid }) {
                investigation = ProcessTarget(member,in:group)
            } else {
                error = "The requested process is no longer visible. Choose a current process to investigate."
            }
        }
        if timeline.loadWarnings != warnings { warnings = timeline.loadWarnings }
        if timeline.revision != revision {
            publish(save:true)
            if let first = alerts.first {
                latest = first
                if bundled && notifications == .authorized && defaults.object(forKey:"banners") as? Bool != false {
                    let content = UNMutableNotificationContent()
                    content.title = "MacMonitor"
                    content.body = alerts.count > 1 ? "\(alerts.count) new events. Open Activity to review." :
                        "\(first.category.rawValue) alert. Open Activity to review."
                    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:first.id.uuidString,content:content,trigger:nil)) { _ in }
                }
            }
        }
        if let e = latest, next.time.timeIntervalSince(e.time) > 25 { latest = nil }
        onChange?()
    }
    private func publish(save: Bool) {
        events = timeline.events
        if save, let history {
            do { try history.write(events); storageError = nil }
            catch { storageError = "Could not update local history. \(error.localizedDescription)" }
        }
        let ids = timeline.takeRemoved().map(\.uuidString)
        if !ids.isEmpty && bundled {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:ids)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:ids)
        }
    }
    func clear() {
        timeline.clear()
        latest = nil
        publish(save:true)
        do { try history?.discardAside(); hasUnreadableHistory = false }
        catch { storageError = "Could not remove the older history file. \(error.localizedDescription)" }
        if bundled {
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        }
        onChange?()
    }
    func readAll() {
        timeline.markRead()
        latest = nil
        publish(save:true)
        onChange?()
    }
    func isWatched(_ group: AppGroup) -> Bool { watches.contains { $0.matches(group) } }
    func toggle(_ group: AppGroup) {
        if isWatched(group) { watches.removeAll { $0.matches(group) } }
        else { watches.append(group.watch) }
        saveWatches()
    }
    func remove(_ w: Watch) {
        watches.removeAll { $0.id == w.id }
        saveWatches()
    }
    func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "Watch"
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url:url),
              let exe = bundle.executablePath else { return }
        let signer = Signer.read(exe)
        let watch = Watch(path:Reader.canonicalPath(url.path),name:url.deletingPathExtension().lastPathComponent,
                          stamp:signer.trusted ? signer.stamp : nil)
        watches.removeAll { $0.path == watch.path || (watch.stamp != nil && $0.stamp == watch.stamp) }
        watches.append(watch)
        saveWatches()
    }
    private func saveWatches() {
        if !demo { defaults.set(try? JSONEncoder().encode(watches),forKey:"watchlist") }
    }
    func show(_ g: AppGroup) {
        query = g.name
        expanded.insert(g.id)
        listMode = "All"
        page = .processes
    }
    func needsReview(_ g: AppGroup) -> Bool {
        warnings.contains(g.id) || !g.screens.isEmpty || !g.input.isEmpty || g.backgroundConcern != nil || g.warning(watches:watches) != nil
    }
    func refreshSettings() {
        guard bundled else { return }
        login = runningAtLogin.status == .enabled
        loginNeedsApproval = runningAtLogin.status == .requiresApproval
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] s in
            DispatchQueue.main.async { self?.notifications = s.authorizationStatus }
        }
    }
    func allowNotifications() {
        guard bundled else { return }
        if notifications == .denied { openSettings("com.apple.Notifications-Settings.extension"); return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.refreshSettings() }
        }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try runningAtLogin.register() } else { try runningAtLogin.unregister() }
        } catch { self.error = error.localizedDescription }
        refreshSettings()
    }
    func openSettings(_ anchor: String = "com.apple.preference.security?Privacy") {
        guard let url = URL(string:"x-apple.systempreferences:" + anchor), NSWorkspace.shared.open(url) else {
            error = "Open System Settings and select Privacy & Security."
            return
        }
    }
}
