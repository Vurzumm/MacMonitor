import Foundation
import AppKit
import SystemProbe

struct Desktop {
    var front: Int32?
    var names: [Int32: String] = [:]
    var regular: Set<Int32> = []
    @MainActor static func current() -> Desktop {
        let space = NSWorkspace.shared
        var d = Desktop(front: space.frontmostApplication?.processIdentifier)
        for app in space.runningApplications {
            if let name = app.localizedName { d.names[app.processIdentifier] = name }
            if app.activationPolicy == .regular { d.regular.insert(app.processIdentifier) }
        }
        return d
    }
}

// The same grouping and alert rules can consume synthetic or future extension observations.
struct Observations {
    var time = Date()
    var uptime = ProcessInfo.processInfo.systemUptime
    var tasks: [RawTask]?
    var windows: Set<Int32>?
    var audio: [Int32:Resource]?
    var camera: Bool?
    var pressure: Int32 = 0

    static func live() -> Observations {
        let began = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let camera = mm_camera()
        let raw = Probe.audio()
        let signals = raw.map { list in
            Dictionary(list.map { ($0.pid,$0.microphone == 1 ? Resource.microphone : .input) },
                       uniquingKeysWith:{ a,_ in a })
        }
        return Observations(time:began,uptime:uptime,tasks:Probe.tasks(),windows:Probe.visible(),audio:signals,
                            camera:camera == -1 ? nil : camera > 0,pressure:mm_pressure())
    }
}

// Sampling stays serial. File and signing lookups have a bounded wait so
// a blocked filesystem or consent prompt cannot stall the process list.
final class Reader: @unchecked Sendable {
    struct Owner {
        var id: String
        var title: String
        var kind: Kind
        var signer: Signer
        var main: Bool
        var executableSigner: Signer
    }
    private let lookupLock = NSLock()
    private let lookups: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "macmonitor.identity"
        queue.maxConcurrentOperationCount = 5
        queue.qualityOfService = .utility
        return queue
    }()
    private var owners: [TaskID: (String,Owner)] = [:]
    private var pending: [TaskID:String] = [:]
    private var cache: [String: (timespec,Signer)] = [:]
    private var previous: [TaskID:UInt64] = [:]
    private var lastTick: TimeInterval?
    private var priorMain: Set<String> = []
    private var exited: Set<String> = []
    private var shown: Set<String> = []
    private let identity: (String) -> Signer

    init(identity: @escaping (String) -> Signer = Signer.read) { self.identity = identity }

    static func appPath(_ path: String) -> String? {
        guard let r = path.range(of: ".app/Contents/",options:.caseInsensitive) else { return nil }
        return String(path[..<r.lowerBound]) + String(path[r.lowerBound...].prefix(4))
    }
    // Bundle paths can begin with /var while proc_pidpath uses /private/var.
    // Resolve filesystem aliases before deciding the main app has disappeared.
    static func canonicalPath(_ path: String) -> String {
        guard !path.isEmpty, let actual = realpath(path,nil) else { return path }
        defer { free(actual) }
        return String(cString:actual)
    }
    static func canInspectFile(_ path:String) -> Bool {
        if path.isEmpty || path.hasPrefix("/Volumes/") || path.hasPrefix("/Network/") { return false }
        if path.hasPrefix("/Users/") {
            let parts = path.split(separator:"/",maxSplits:2)
            guard parts.count == 3 else { return false }
            let location = parts[2].lowercased()
            for folder in ["documents/","desktop/","downloads/","library/mail/","library/messages/",
                           "library/safari/","library/cloudstorage/","library/mobile documents/",
                           "library/containers/","library/group containers/","pictures/"] {
                if location.hasPrefix(folder) { return false }
            }
        }
        return true
    }
    private func sign(_ path: String) -> Signer {
        guard !path.isEmpty else { return .unknown }
        // attributesOfItem also reads extended attributes. Only the file's
        // modification time is needed to invalidate this cache.
        var info = stat()
        let known = lstat(path,&info) == 0
        let modified = info.st_mtimespec
        if known, let pair = lookupLock.withLock({cache[path]}),
           pair.0.tv_sec == modified.tv_sec, pair.0.tv_nsec == modified.tv_nsec { return pair.1 }
        let value = identity(path)
        if known {
            lookupLock.withLock {
                if cache.count > 3000 { cache.removeAll() }
                cache[path] = (modified,value)
            }
        }
        return value
    }

    static func belongs(helper: Signer, app: Signer) -> Bool {
        (helper.apple && app.apple) || (!app.team.isEmpty && app.team == helper.team)
    }

    private func owner(_ row: RawTask, desktop: Desktop, inspect:Bool) -> Owner {
        let path = row.path
        let signature = inspect ? sign(path) : .unknown
        let name = path.isEmpty ? row.name : (path as NSString).lastPathComponent
        let isOSLocation = ["/System/Library/","/usr/libexec/","/usr/sbin/","/usr/lib/","/usr/bin/","/bin/","/sbin/"].contains { path.hasPrefix($0) }
        let system = (signature.apple && isOSLocation) || row.id.pid == 0
        let singleID = "pid:\(row.id.pid):\(row.id.start)"
        var result = Owner(id:singleID, title:name, kind:system ? .system : .other, signer:signature, main:true, executableSigner:signature)
        if inspect, !system, let root = Self.appPath(path), let bundle = Bundle(path: root),
           let executable = bundle.executablePath {
            let main = path == executable || Self.canonicalPath(path) == Self.canonicalPath(executable)
            let appSigner = main ? signature : sign(executable)
            if main || Self.belongs(helper:signature,app:appSigner) {
                let title = (bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey:"CFBundleName") as? String)
                    ?? URL(fileURLWithPath:root).deletingPathExtension().lastPathComponent
                result = Owner(id:root,title:title,kind:.app,signer:appSigner,main:main,executableSigner:signature)
            }
        }
        if result.kind == .other, desktop.regular.contains(row.id.pid), !path.isEmpty {
            result.id = path
            result.title = desktop.names[row.id.pid] ?? name
            result.kind = .app
        }
        return result
    }

    private func resolve(_ rows:[RawTask], desktop:Desktop) -> [TaskID:(String,Owner)] {
        let group = DispatchGroup()
        let ids = Set(rows.map(\.id))
        let work = lookupLock.withLock {
            owners = owners.filter { ids.contains($0.key) }
            pending = pending.filter { ids.contains($0.key) }
            return rows.filter { row in
                guard owners[row.id]?.0 != row.path, pending[row.id] != row.path,
                      Self.canInspectFile(row.path), pending.count < 2000 else { return false }
                pending[row.id] = row.path
                return true
            }
        }
        for row in work {
            group.enter()
            lookups.addOperation { [weak self] in
                defer { group.leave() }
                guard let self, self.lookupLock.withLock({ self.pending[row.id] == row.path }) else {return}
                let result = self.owner(row,desktop:desktop,inspect:true)
                self.lookupLock.withLock {
                    if self.pending[row.id] == row.path {
                        self.owners[row.id] = (row.path,result)
                        self.pending[row.id] = nil
                    }
                }
            }
        }
        _ = group.wait(timeout:.now() + (lastTick == nil ? 1.6 : 0.2))
        return lookupLock.withLock { owners }
    }

    func read(_ desk: Desktop, reset: Bool = false, observations: Observations = .live()) -> Sample {
        var sample = Sample(time:observations.time,uptime:observations.uptime)
        let clock = sample.uptime
        let gap = clock - (lastTick ?? -100)
        if reset || gap > 6 {
            previous.removeAll()
            shown.removeAll()
            exited.removeAll()
            priorMain.removeAll()
        }
        sample.camera = observations.camera
        let pressure = observations.pressure
        sample.pressureAvailable = pressure != 0
        sample.pressure = pressure > 1
        sample.audioAvailable = observations.audio != nil
        let windows = observations.windows
        sample.windowsAvailable = windows != nil
        let tasks = observations.tasks
        sample.processAvailable = tasks != nil
        var active = observations.audio ?? [:]
        var current = [TaskID:UInt64]()
        let resolved = resolve(tasks ?? [],desktop:desk)
        var groups = [String:AppGroup]()
        var checkingApps = Set<String>()
        for t in tasks ?? [] {
            let who:Owner
            var checking = false
            if let pair = resolved[t.id], pair.0 == t.path { who = pair.1 }
            else {
                who = owner(t,desktop:desk,inspect:false)
                // Files that are never inspected stay unverified. Others are still in the queue.
                checking = Self.canInspectFile(t.path)
                if checking, let root = Self.appPath(t.path) { checkingApps.insert(root) }
            }
            var percent: Double?
            if let cpu = t.cpuNS {
                current[t.id] = cpu
                if let last = previous[t.id], cpu >= last && gap > 0 {
                    percent = Double(cpu-last) / 1e7 / gap
                }
            }
            let m = Member(id:t.id,parent:t.parent,name:t.path.isEmpty ? t.name : (t.path as NSString).lastPathComponent,
                path:t.path,cpu:percent,memory:t.memory,signer:who.executableSigner,main:who.main,
                audio:t.id.pid > 0 && t.id.start > 0 && Double(t.id.start)/1e6 <= observations.time.timeIntervalSince1970
                    ? active.removeValue(forKey:t.id.pid) : nil,uid:t.uid)
            if groups[who.id] == nil {
                groups[who.id] = AppGroup(id:who.id,name:who.title,kind:who.kind,signer:who.signer,
                                         members:[],visibility:.service,front:false)
            }
            groups[who.id]?.members.append(m)
            if checking { groups[who.id]?.checking = true }
            if m.main { groups[who.id]?.signer = who.signer }
            if desk.front == t.id.pid { groups[who.id]?.front = true }
        }
        if !active.isEmpty { sample.unknownInput = true }
        previous = current
        lastTick = clock
        let appIDs = Set(groups.values.filter { $0.kind == .app }.map(\.id))
        let mainIDs = Set(appIDs.filter { groups[$0]?.primary != nil })
        exited = exited.union(priorMain.subtracting(mainIDs)).intersection(appIDs).subtracting(mainIDs)
        priorMain = mainIDs
        shown.formIntersection(appIDs)
        sample.groups = groups.values.map { g in
            guard g.kind == .app else { return g }
            var g = g
            // A helper can resolve before its main app. Wait for both.
            if g.helperOnly && checkingApps.contains(g.id) { g.checking = true }
            let pids = Set(g.members.map(\.id.pid))
            if exited.contains(g.id) { g.visibility = .exited }
            else if let windows {
                if !pids.isDisjoint(with:windows) { g.visibility = .visible; shown.insert(g.id) }
                else if !pids.isDisjoint(with:desk.regular) || shown.contains(g.id) || g.helperOnly {
                    g.visibility = .noWindow
                } else { g.visibility = .service }
            } else { g.visibility = .unknown }
            return g
        }
        return sample
    }
}
