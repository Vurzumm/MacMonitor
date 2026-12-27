import Foundation

enum EventType: String, Codable {
    case privacy = "Privacy", attention = "Review", launch = "Watchlist", load = "Performance", coverage = "Monitoring"
    var symbol: String {
        switch self {
        case .privacy: "hand.raised.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .launch: "star.fill"
        case .load: "cpu"
        case .coverage: "clock"
        }
    }
}

struct Event: Identifiable, Codable, Equatable {
    var id = UUID()
    let time: Date
    var end: Date?
    var category: EventType
    var subject: String
    var title: String
    var detail: String
    var key: String?
    var signedApp: String?
    var alert = true
    var unread = true

    init(_ time: Date, _ category: EventType, _ subject: String, _ title: String, _ detail: String,
         key: String? = nil, alert: Bool = true) {
        self.time = time
        self.category = category
        self.subject = subject
        self.title = title
        self.detail = detail
        self.key = key
        self.alert = alert
        unread = alert
    }
}

struct Timeline {
    static let lifetime: TimeInterval = 7*24*60*60
    private(set) var events: [Event]
    private var sessions = [String: UUID]()
    private var previous = [String: AppGroup]()
    private var since = [String: Double]()
    private var frameWarnings = [TaskID:Visibility]()
    // Processes still being identified, and whether each started under observation.
    private var arrivals = [TaskID:Bool]()
    private(set) var loadWarnings = Set<String>()
    private var lastSample: (Double,Date)?
    private(set) var revision = 0
    private(set) var removed: [UUID] = []

    init(events: [Event] = []) { self.events = events }
    mutating func expire(at date: Date) {
        let cutoff = date.addingTimeInterval(-Self.lifetime)
        let old = Set(events.lazy.filter { $0.time <= cutoff }.map(\.id))
        guard !old.isEmpty else { return }
        events.removeAll { old.contains($0.id) }
        sessions = sessions.filter { !old.contains($0.value) }
        removed.append(contentsOf: old)
        revision += 1
    }
    mutating func takeRemoved() -> [UUID] {
        defer { removed.removeAll() }
        return removed
    }
    mutating func clear() {
        frameWarnings.removeAll()
        removed.append(contentsOf: events.map(\.id))
        sessions.removeAll()
        events.removeAll()
        revision += 1
    }
    mutating func markRead() {
        for i in events.indices where events[i].unread { events[i].unread = false }
        revision += 1
    }
    mutating func interrupt() {
        frameWarnings.removeAll()
        if let last = lastSample {
            finish(except: [], at: last.1)
            if !events.isEmpty {
                events.insert(Event(last.1,.coverage,"MacMonitor","Gap in monitoring",
                    "Monitoring paused after this check. Activity during the gap is unknown.",alert:false),at:0)
                revision += 1
            }
        }
        previous.removeAll()
        arrivals.removeAll()
        since.removeAll()
        loadWarnings.removeAll()
        lastSample = nil
    }
    private mutating func finish(except alive: Set<String>, at now: Date) {
        for (session,id) in sessions where !alive.contains(session) {
            if let i = events.firstIndex(where: { $0.id == id }) {
                events[i].end = max(events[i].time, now)
                revision += 1
            }
            sessions[session] = nil
        }
    }

    @discardableResult
    mutating func accept(_ sample: Sample, watches: [Watch]) -> [Event] {
        let now = sample.time
        expire(at:now)
        let tick = sample.uptime
        if let last = lastSample, tick-last.0 > 6 || abs(now.timeIntervalSince(last.1) - (tick-last.0)) > 5 {
            interrupt()
            expire(at:now)
        }
        if let gap = events.first, gap.category == .coverage, gap.end == nil {
            events[0].end = max(now,gap.time)
            revision += 1
        }
        let baseline = lastSample == nil
        var output = [Event]()
        var live = Set<String>()
        var busy = Set<String>()
        var known = Set(events.compactMap(\.key))
        var currentFrameWarnings = [TaskID:Visibility]()
        var currentArrivals = [TaskID:Bool]()
        let priorTime = lastSample?.1.timeIntervalSince1970
        let earlier = arrivals
        // Judge a launch by when the process first appeared, even if its
        // identity only became known several samples later.
        func arrived(_ id: TaskID) -> Bool {
            if let seen = earlier[id] { return seen }
            guard let priorTime, id.start != 0 else { return false }
            return Double(id.start)/1e6 >= priorTime - 0.25
        }
        if sample.capture.unknown {
            let key = "unknown-screen"
            live.insert(key)
            if sessions[key] == nil {
                let event = Event(now,.privacy,"Unknown app","Screen frames reported",
                    "macOS reported frames for a screen stream. The prototype could not link it to a process. Check the sharing menu.")
                sessions[key] = event.id
                output.append(event)
            }
        }

        if sample.camera == true || sample.unknownInput {
            for (on,kind) in [(sample.camera == true,Resource.camera), (sample.unknownInput,Resource.input)] where on {
                let key = "unknown-" + kind.rawValue
                live.insert(key)
                if sessions[key] == nil {
                    let e = Event(now,.privacy,"Unknown app",kind.rawValue + " in use",
                        "The source could not be verified. Check Control Center." + (baseline ? " Already active at first check." : ""))
                    sessions[key] = e.id
                    output.append(e)
                }
            }
        }
        for group in sample.groups {
            let id = group.id
            let firstOutput = output.count
            defer {
                if group.kind == .app && group.signer.trusted && !group.signer.identifier.isEmpty {
                    for i in firstOutput..<output.count { output[i].signedApp = group.signer.stamp }
                }
            }
            let old = previous[id]
            if group.checking {
                for member in group.members { currentArrivals[member.id] = arrived(member.id) }
            }
            // A new instance at the same path must not inherit an alert timer or input session.
            if let old, !group.members.contains(where: { m in old.members.contains { $0.id == m.id } }) {
                since[id] = nil
                loadWarnings.remove(id)
                for input in old.input {
                    if let eventID = sessions.removeValue(forKey:id + "|" + input.rawValue),
                       let i = events.firstIndex(where:{ $0.id == eventID }) {
                        events[i].end = max(events[i].time,lastSample?.1 ?? now)
                        revision += 1
                    }
                }
            }
            let detached = group.visibility.closed && old?.visibility.closed != true
            let exited = group.visibility == .exited && old?.visibility != .exited
            let watched = group.kind == .app && watches.contains { $0.matches(group) }
            for member in group.members {
                guard let report = sample.capture.reports[member.id], report.state == .frames else { continue }
                let key = "screen|\(member.id.pid)|\(member.id.start)"
                let historyKey = "access|" + group.evidenceKey + "|Screen"
                live.insert(key)
                let post = report.afterClosing && group.visibility.closed
                let context = !post ? "Recent activity. Check the sharing menu for current status." :
                    (group.visibility == .exited ? "The main app exited and a linked helper remained." :
                     "The app had no visible window throughout the latest reporting interval.")
                let title = !post ? "Screen frames reported" :
                    (group.visibility == .exited ? "Screen frames after app exit" : "Screen frames without a visible window")
                let info = "Likely source: \(member.name). \(context) ScreenCaptureKit activity matched system frame counts. Content, recording and transmission are unknown."
                if post { currentFrameWarnings[member.id] = group.visibility }
                if sessions[key] == nil {
                    let first = known.insert(historyKey).inserted
                    let event = Event(now,.privacy,group.name,title,info,key:historyKey,
                                      alert:first || !group.front || group.visibility.closed)
                    sessions[key] = event.id
                    output.append(event)
                } else if post && frameWarnings[member.id] != group.visibility {
                    output.append(Event(now,.privacy,group.name,title,info))
                }
            }
            if watched {
                // An app can run its main executable several times. A copy
                // started by the app itself is not another launch.
                let mains = group.members.filter(\.main)
                let running = Set((old?.members ?? []).filter(\.main).map(\.id))
                let family = Set(group.members.map(\.id.pid))
                let fresh = mains.filter { !running.contains($0.id) }
                let continuing = fresh.count < mains.count
                let outside = fresh.filter { !family.contains($0.parent) }
                let started = outside.isEmpty && !continuing ? fresh : outside
                let launched = started.contains { arrived($0.id) }
                if launched || (!continuing && !started.isEmpty) {
                    output.append(Event(now,.launch,group.name,launched ? "Watched app launched" : "Already running",
                                      "Review permissions if this was unexpected. Check Screen activity for evidence.",alert:launched))
                }
            }

            if let reason = group.warning(watches:watches) {
                let key = "identity|" + group.evidenceKey + "|" + reason
                if known.insert(key).inserted {
                    output.append(Event(now,.attention,group.name,"Check app identity",reason,key:key))
                }
            }
            if let reason = group.backgroundConcern {
                let key = "background|" + group.evidenceKey + "|" + reason
                if known.insert(key).inserted {
                    output.append(Event(now,.attention,group.name,"Review background access",reason,key:key))
                }
            }
            for input in group.input {
                let session = id + "|" + input.rawValue
                let historyKey = "access|" + group.evidenceKey + "|" + input.rawValue
                live.insert(session)
                let label = input.rawValue
                let context = group.visibility == .exited ? "The main app exited. A linked helper still has active input." :
                    (group.visibility == .noWindow ? "No visible window. Input remains active." :
                     (group.front ? "Foreground activity." : "Background activity."))
                let sources = Set(group.members.filter { $0.audio == input }.map(\.name)).sorted()
                let evidence = group.kind == .other ? " Owning app unknown." :
                    (sources.isEmpty ? "" : " Input reported by " + sources.joined(separator:", ") + ".")
                let info = context + evidence
                if sessions[session] == nil {
                    let first = known.insert(historyKey).inserted
                    let event = Event(now,.privacy,group.name,label + " in use",
                            info + (baseline ? " Active at first check. Start time unknown." : "") +
                            (input == .input ? " This could be a virtual device." : ""),
                            key:historyKey,alert:first || !group.front || group.visibility.closed)
                    output.append(event)
                    sessions[session] = event.id
                } else if detached || exited {
                    output.append(Event(now,.privacy,group.name,label + " still active",info))
                }
            }

            if group.visibility.closed && group.highUsage(pressure:sample.pressure) {
                busy.insert(id)
                let start = since[id] ?? tick
                since[id] = start
                let elapsed = tick-start
                if elapsed >= 60 && loadWarnings.insert(id).inserted {
                    let cpu = (group.cpu ?? 0) >= 80
                    let lead = group.members.max { a,b in
                        cpu ? (a.cpu ?? 0) < (b.cpu ?? 0) : (a.memory ?? 0) < (b.memory ?? 0)
                    }?.name ?? group.name
                    let reason = cpu ? "\(group.cpu?.percent ?? "—") CPU" :
                        "\(group.memory?.sizeText ?? "—") while memory is under pressure"
                    output.append(Event(now,.load,group.name,"High background use",
                        "\(group.visibility.rawValue). High use for \(Int(elapsed)) seconds. Now at \(reason). Busiest process: \(lead)."))
                }
            }
        }
        frameWarnings = currentFrameWarnings
        arrivals = currentArrivals
        since = since.filter { busy.contains($0.key) }
        loadWarnings.formIntersection(busy)
        finish(except:live,at:lastSample?.1 ?? now)
        if !output.isEmpty {
            events.insert(contentsOf:output,at:0)
            revision += 1
        }
        previous = Dictionary(uniqueKeysWithValues: sample.groups.map { ($0.id,$0) })
        lastSample = sample.processAvailable ? (tick,now) : nil
        return output.filter(\.alert)
    }
}

/// One atomic local file for events. No database sidecars or diagnostic event dumps.
final class HistoryStore {
    let url: URL
    /// The original of a history file this version could not fully read. It
    /// follows the same retention limit as the events inside it.
    let aside: URL
    private(set) var asideExpires: Date?

    // Decodes to nil instead of failing the whole file.
    private struct Readable: Decodable {
        let event: Event?
        init(from decoder: Decoder) { event = try? Event(from:decoder) }
    }
    init(folder: URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,
                                               attributes:[.posixPermissions:0o700])
        url = folder.appendingPathComponent("activity.json")
        aside = folder.appendingPathComponent("activity-unreadable.json")
        checkAside()
    }
    private func checkAside() {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath:aside.path) else { asideExpires = nil; return }
        let written = min(attributes[.modificationDate] as? Date ?? Date(),Date())
        asideExpires = written.addingTimeInterval(Timeline.lifetime)
    }
    func discardAside() throws {
        if FileManager.default.fileExists(atPath:aside.path) { try FileManager.default.removeItem(at:aside) }
        asideExpires = nil
    }
    func purge(at date: Date) {
        if let asideExpires, date >= asideExpires { try? discardAside() }
    }
    func read() throws -> [Event] {
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        let data = try? Data(contentsOf:url)
        if let data, let events = try? JSONDecoder().decode([Event].self,from:data) { return events }
        // One unfamiliar event must not stop every later save. Keep what this
        // version understands and move the original out of the way.
        try discardAside()
        try FileManager.default.moveItem(at:url,to:aside)
        checkAside()
        return data.flatMap { try? JSONDecoder().decode([Readable].self,from:$0) }?.compactMap(\.event) ?? []
    }
    func write(_ events: [Event]) throws {
        if events.isEmpty {
            if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
            return
        }
        try JSONEncoder().encode(events).write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600], ofItemAtPath:url.path)
        var path = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try path.setResourceValues(values)
    }
}
