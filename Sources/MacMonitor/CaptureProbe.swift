import Foundation

/// A prototype for the log format observed on macOS 27.0.1. Never request
/// private logging. Collect no window titles, display contents, or audio.
struct CaptureLine: Decodable {
    let timestamp: String
    let processID: Int32
    let threadID: UInt64
    let processImagePath: String
    let senderImagePath: String
    let eventMessage: String
}

enum CaptureState: String, Equatable {
    case frames = "Recent screen frames"
    case suspended = "Stream suspended"
}

struct CaptureReport: Equatable {
    let pid: Int32
    let name: String
    let state: CaptureState
    let last: Date
    let afterClosing: Bool
}

struct CaptureSnapshot {
    var status: String = "Off"
    var reports: [TaskID:CaptureReport] = [:]
    var unknown = false
    var active: Bool { unknown || reports.values.contains(where: { $0.state == .frames }) }
    var summary: String {
        if unknown { return "Unknown source" }
        if active { return "Frames observed" }
        if !reports.isEmpty { return "Suspended" }
        return status == "Listening" ? "No signal seen" : status
    }
}

struct CaptureTracker {
    struct Stream: Hashable { let pid: Int32; let token:String }
    struct ThreadKey: Hashable { let daemon:Int32; let tid: UInt64 }
    struct Session: Hashable { let daemon:Int32; let token:String }
    struct Start {
        let time: Date
        let path: String
        var suspended = false
    }
    struct Track {
        var start: Date
        var key: Stream?
        var heartbeat: Date?
        var frames: Date?
        var frameTime: Double?
        var previousHealth: Date?
    }
    struct Recent {
        let start: Date
        let path: String
        let pid: Int32
        let time: Date
        let state: CaptureState
        let previousHealth: Date?
    }
    private var output: [Stream: Date] = [:]
    private var starts: [Stream: Start] = [:]
    private var pending: [ThreadKey:(Date,Int32)] = [:]
    private var sessions: [Session:Track] = [:]
    private var closed: [TaskID:(Date,Visibility)] = [:]
    private var lastCheck: Date?
    private(set) var samples = 0
    private(set) var knownSamples = 0
    private(set) var stops = 0
    private(set) var startsSeen = 0
    static let framework = "/System/Library/Frameworks/ScreenCaptureKit.framework/Versions/A/ScreenCaptureKit"
    static let daemon = "/usr/libexec/replayd"
    // These predicates run at the source, before we receive anything. Only
    // allowlisted lifecycle messages are needed, never SCWindow descriptions.
    static let predicate = """
    (senderImagePath == '\(framework)' AND (eventMessage CONTAINS '[SCStream addStreamOutput:' OR eventMessage CONTAINS '[SCStream removeStreamOutput:' OR eventMessage CONTAINS '[SCStream startCaptureWithCompletionHandler:' OR eventMessage CONTAINS '[SCStream stopCaptureWithCompletionHandler:' OR eventMessage CONTAINS '_SCStream_UpdateAndHandleFrameStatus')) OR (processImagePath == '\(daemon)' AND senderImagePath == '\(daemon)' AND (eventMessage CONTAINS 'clientProcessPID=' OR eventMessage CONTAINS 'Health: captureSession=' OR eventMessage CONTAINS '[SCCaptureSession startWithCompletionHandler:' OR eventMessage CONTAINS '[SCCaptureSession stopAndInvalidate' OR eventMessage CONTAINS '[SCCaptureSession dealloc]'))
    """
    private mutating func disconnect(_ key: Stream) {
        for (s,t) in sessions where t.key == key { sessions.removeValue(forKey:s) }
        starts.removeValue(forKey:key)
    }
    private func validToken(_ s: String) -> Bool {
        (3...18).contains(s.count) && s.hasPrefix("0x") && s.dropFirst(2).allSatisfy(\.isHexDigit)
    }
    // A return value is a positive, attributed frame sample for the optional
    // diagnostic audit. A request or a permission check alone cannot produce one.
    @discardableResult
    mutating func consume(_ line:CaptureLine, at time:Date) -> Recent? {
        let m = line.eventMessage
        let pid = line.processID
        guard pid > 0, m.count < 2048 else { return nil }
        func field(_ key:String) -> String? {
            guard let range = m.range(of:" " + key + "=") else { return nil }
            return String(m[range.upperBound...].prefix(while:{ !$0.isWhitespace }))
        }
        if line.senderImagePath == Self.framework {
            if m.contains("_SCStream_UpdateAndHandleFrameStatus") {
                // The callback has a PID but no usable stream identifier.
                if m.contains("status to suspended") {
                    for key in starts.keys where key.pid == pid { starts[key]?.suspended = true }
                }
                return nil
            }
            guard m.contains("-[SCStream "), let raw = m.split(separator:" ").first(where:{ $0.hasPrefix("0x") }),
                  validToken(String(raw)) else { return nil }
            let key = Stream(pid:pid,token:String(raw))
            if m.contains("[SCStream addStreamOutput:"), field("type") == "0" {
                output[key] = time
            } else if m.contains("[SCStream removeStreamOutput:") {
                disconnect(key)
                output[key] = nil
            } else if m.contains("[SCStream stopCaptureWithCompletionHandler:") {
                disconnect(key)
                stops += 1
            } else if m.contains("[SCStream startCaptureWithCompletionHandler:") {
                disconnect(key)
                startsSeen += 1
                if let registered = output[key], time >= registered, time.timeIntervalSince(registered) <= 120 {
                    starts[key] = Start(time:time,path:line.processImagePath)
                }
            }
            return nil
        }
        guard line.senderImagePath == Self.daemon, line.processImagePath == Self.daemon else { return nil }
        let thread = ThreadKey(daemon:pid,tid:line.threadID)
        if m.contains("[SCCaptureSession hasScreenCaptureBackgroundMode:") {
            pending[thread] = nil
            if let value = field("clientProcessPID"), let client = Int32(value), client > 0 {
                pending[thread] = (time,client)
            }
            return nil
        }
        guard let token = field("session") ?? field("captureSession"), validToken(token) else { return nil }
        let session = Session(daemon:pid,token:token)
        if m.contains("[SCCaptureSession startWithCompletionHandler:") {
            var track = Track(start:time)
            // Same daemon thread and explicit client PID, corroborated by that
            // process's own matching screen-output registration and start.
            // Never infer a client from a coincident launch or an app name.
            if let (marked,client) = pending.removeValue(forKey:thread),
               (0...0.35).contains(time.timeIntervalSince(marked)) {
                let candidates = starts.filter { key, start in
                    key.pid == client && (0...2).contains(time.timeIntervalSince(start.time)) &&
                    !sessions.values.contains(where:{ $0.key == key })
                }
                if candidates.count == 1 { track.key = candidates.first?.key }
            }
            sessions[session] = track
        } else if m.contains("[SCCaptureSession stopAndInvalidate") || m.contains("[SCCaptureSession dealloc]") {
            if let key = sessions.removeValue(forKey:session)?.key { starts[key] = nil }
        } else if m.contains("[SCCaptureSession setupHealthMonitor]"), m.contains("Health: captureSession="),
                  let raw = field("screenframeCount"), let count = Int(raw), count >= 0 {
            var track = sessions[session] ?? Track(start:time)
            guard time >= track.start, time > (track.heartbeat ?? .distantPast) else { return nil }
            track.previousHealth = track.heartbeat
            track.heartbeat = time
            let stamp = field("_screenTimeSeconds").flatMap(Double.init)
            let advanced = stamp.map { $0 > (track.frameTime ?? 0) } ?? false
            track.frameTime = stamp
            let fresh = count > 0 && advanced
            track.frames = fresh ? time : nil
            sessions[session] = track
            if fresh { samples += 1 }
            if let key = track.key, var start = starts[key] {
                // A final suspended/blank frame can be counted by replayd.
                if start.suspended && fresh && count > 1 {
                    start.suspended = false
                    starts[key] = start
                }
                if fresh && !start.suspended {
                    knownSamples += 1
                    return Recent(start:start.time,path:start.path,pid:key.pid,time:time,state:.frames,
                                  previousHealth:track.previousHealth)
                }
            }
        }
        return nil
    }

    mutating func snapshot(_ sample:Sample, status:String) -> CaptureSnapshot {
        let now = sample.time
        var result = CaptureSnapshot(status:status)
        let cutoff = now.addingTimeInterval(-9)
        if let lastCheck, now.timeIntervalSince(lastCheck) > 6 || now < lastCheck { closed.removeAll() }
        lastCheck = now
        let tasks = sample.groups.flatMap { g in g.members.map { ($0,g.visibility) } }
        let noWindow = Set(tasks.filter { $0.1.closed }.map { $0.0.id })
        closed = closed.filter { noWindow.contains($0.key) }
        for (task,state) in tasks where state.closed && closed[task.id]?.1 != state {
            closed[task.id] = (now,state)
        }
        pending = pending.filter { $0.value.0 >= cutoff }
        sessions = sessions.filter { ($0.value.heartbeat ?? $0.value.start) >= cutoff }
        let keys = Set(sessions.values.compactMap(\.key))
        starts = starts.filter { $0.value.time >= cutoff || keys.contains($0.key) }
        output = output.filter { now.timeIntervalSince($0.value) < 120 }
        for track in sessions.values {
            // A frame report can arrive on the log queue while the process
            // snapshot is being assembled. Keep it for that same sample.
            guard let beat = track.heartbeat, beat <= now.addingTimeInterval(2), beat >= cutoff else { continue }
            guard let key = track.key, let start = starts[key],
                  let match = tasks.first(where: { $0.0.id.pid == key.pid }),
                  match.0.id.start != 0, Double(match.0.id.start)/1e6 <= start.time.timeIntervalSince1970,
                  !match.0.path.isEmpty, match.0.path == start.path else {
                if track.frames != nil { result.unknown = true }
                continue
            }
            guard track.frames != nil || start.suspended else { continue }
            let member = match.0
            let isClosed = closed[member.id].map { since,_ in
                // Require an entire reporting interval after loss of the window.
                (track.previousHealth ?? start.time) >= since
            } ?? false
            let report = CaptureReport(pid:key.pid,name:member.name,state:start.suspended ? .suspended:.frames,
                                       last:beat,afterClosing:isClosed && !start.suspended)
            if let existing = result.reports[member.id], existing.state == .frames &&
                (report.state == .suspended || existing.afterClosing) { continue }
            result.reports[member.id] = report
        }
        return result
    }
}
