import Foundation
import Darwin

struct LiveEvent:Identifiable {
    let id = UUID()
    let time:Date
    let title:String
    let detail:String
    var isHTTP = false
    var sent:UInt64 = 0

    static func parse(_ line:CaptureLine,time:Date,member:Member,since:Date) -> LiveEvent? {
        guard line.processID == member.id.pid,line.processImagePath == member.path,
              member.id.start > 0, time >= since, time.timeIntervalSince1970 >= Double(member.id.start)/1e6 else {return nil}
        let text = line.eventMessage
        if line.senderImagePath == CaptureTracker.framework {
            for (pattern,title) in LiveLog.screenMethods where text.contains(pattern) {
                return LiveEvent(time:time,title:title,detail:"ScreenCaptureKit · method logged")
            }
        } else if line.senderImagePath == LiveLog.cfNetwork, let req = RequestSummary(time:time,message:text) {
            return LiveEvent(time:time,title:"HTTP " + String(req.status),
                             detail:"↑ \(req.sent.formatted()) B   ↓ \(req.received.formatted()) B",
                             isHTTP:true,sent:req.sent)
        }
        return nil
    }
}

// The log process receives a single allowlist predicate. Only fixed event
// labels and numbers leave the parsing callback. Never store the raw line.
final class LiveLog: @unchecked Sendable {
    static let cfNetwork = "/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork"
    static let screenMethods = [
        ("[SCStream initWithFilter:","Stream setup"),
        ("[SCStream startCaptureWithCompletionHandler:","Start requested"),
        ("[SCStream stopCaptureWithCompletionHandler:","Stop requested"),
        ("[SCScreenshotManager capture","Screenshot call")
    ]
    static func predicate(for pid:Int32) -> String {
        let screen = screenMethods.map { "eventMessage CONTAINS '\($0.0)'" }.joined(separator:" OR ")
        return """
        processID == \(pid) AND ((senderImagePath == '\(cfNetwork)' AND subsystem == 'com.apple.CFNetwork' AND category == 'Summary' AND eventMessage CONTAINS 'request_bytes=') OR (senderImagePath == '\(CaptureTracker.framework)' AND (\(screen))))
        """
    }
    private let lock = NSLock()
    private var pending = [LiveEvent]()
    private var task:Process?
    private var overflow = false
    private var closed = false

    init(_ member:Member,since:Date) {
        guard member.stillCurrent else {return}
        let pipe = Pipe()
        let reader = CaptureObserver.reader(["stream"],pipe:pipe,predicate:Self.predicate(for:member.id.pid))
        do { try reader.run() } catch {return}
        task = reader
        DispatchQueue.global(qos:.utility).async { [weak self] in
            CaptureObserver.read(pipe.fileHandleForReading) { line,date in
                guard let self,let event = LiveEvent.parse(line,time:date,member:member,since:since) else {return}
                self.lock.withLock {
                    guard !self.closed else {return}
                    if self.pending.count >= 200 {self.overflow = true;return}
                    self.pending.append(event)
                }
            }
            reader.waitUntilExit()
        }
    }
    func drain() -> (events:[LiveEvent],available:Bool,gap:Bool) {
        lock.withLock {
            defer {pending.removeAll(keepingCapacity:true);overflow = false}
            return (pending,task?.isRunning == true && !closed,overflow)
        }
    }
    func stop() {
        lock.withLock {
            if closed {return}
            closed = true
            pending.removeAll()
            if let task,task.isRunning {task.terminate()}
        }
    }
    deinit {stop()}
}

struct SpeedPoint:Identifiable {
    let id = UUID()
    let time:Date
    let up:Double
    let down:Double
}

struct IsolatedState {
    let member:Member
    var traffic = TrafficTracker()
    var recent = [LiveEvent]()
    var speeds = [SpeedPoint]()
    var summaries = 0
    var requestBytes:UInt64 = 0
    var logsAvailable = false
    var gap = false
    var ended = false
    var samples = 0
    var sent:NetworkCounter { traffic.count(for:member.id) }
    var open:[FlowKey] {traffic.endpoints.filter { traffic.last?.sockets[$0] != nil }}
    var local:NetworkCounter {
        var total = NetworkCounter()
        for (key,value) in traffic.totals where key.loopback { total.add(value) }
        return total
    }
    // Defense in depth. The live view never accepts a mixed-scope sample,
    // even if the caller supplied one by mistake.
    @discardableResult
    mutating func update(_ reading:TrafficSample,events:[LiveEvent],frame:Date?) -> [LiveEvent] {
        guard !ended else {return []}
        guard reading.sockets.keys.allSatisfy({$0.id == member.id}),
              reading.owners.keys.allSatisfy({$0 == member.id}) else {
            ended = true
            gap = true
            return []
        }
        samples += 1
        let before = traffic.last
        let cumulative = sent
        let priorIntervals = traffic.intervals
        let previousSince = traffic.since
        traffic.accept(reading,target:member.id,lastFrame:frame)
        var next = events
        if reading.failure { gap = true }
        if let before, !before.failure, !reading.failure {
            let elapsed = reading.observedAt.timeIntervalSince(before.observedAt)
            if traffic.intervals == priorIntervals+1 && elapsed > 0 && elapsed <= 12 {
                let after = sent
                speeds.append(SpeedPoint(time:reading.observedAt,up:Double(after.sent-cumulative.sent)/elapsed,
                                         down:Double(after.received-cumulative.received)/elapsed))
                if speeds.count > 60 {speeds.removeFirst()}
                for (key,count) in reading.sockets {
                    let previous = before.sockets[key]
                    if let previous, count.sent > previous.sent && count.received >= previous.received {
                        next.append(LiveEvent(time:reading.observedAt,title:key.loopback ? "Local send" : "Sent",
                                              detail:"↑ \((count.sent-previous.sent).formatted()) B · \(key.remote)"))
                    } else if previous == nil {
                        next.append(LiveEvent(time:reading.observedAt,title:"New connection",detail:key.remote))
                    }
                }
            } else {
                gap = true
                speeds.removeAll()
            }
        }
        if let previousSince,traffic.since != previousSince {gap = true}
        for event in events where event.isHTTP {
            summaries += 1
            requestBytes = requestBytes &+ event.sent
        }
        next.sort { $0.time > $1.time }
        recent = Array((next + recent).prefix(100))
        return next
    }
}

final class SingleProcessWatch: @unchecked Sendable {
    let member:Member
    private let log:LiveLog
    init(_ member:Member) {
        self.member = member
        log = LiveLog(member,since:Date())
    }
    func stop() {log.stop()}
    deinit {stop()}
    struct Reading {
        let data:TrafficSample
        let events:[LiveEvent]
        let logsAvailable:Bool
        let gap:Bool
    }
    func read() -> Reading? {
        let sample = TrafficSample.read(NetworkScope(only:member))
        let batch = log.drain()
        guard member.stillCurrent else {stop();return nil}
        return Reading(data:sample,events:batch.events,logsAvailable:batch.available,gap:batch.gap)
    }
    static func run(_ member:Member,seconds:Int) {
        let observer = SingleProcessWatch(member)
        defer {observer.stop()}
        var state = IsolatedState(member:member)
        print("Isolated PID",member.id.pid,"·",member.name,"· counters and diagnostic summaries only")
        let until = ProcessInfo.processInfo.systemUptime + Double(seconds)
        while true {
            guard let reading = observer.read() else { print("Process identity unavailable. Stopped.");break }
            let events = state.update(reading.data,events:reading.events,frame:nil)
            guard !state.ended else {print("Unexpected process in sample. Stopped.");break}
            if state.samples == 1 {
                print("Summary listener",reading.logsAvailable ? "running" : "unavailable")
                for key in state.open { print("Existing connection",key.remote) }
            }
            state.logsAvailable = reading.logsAvailable
            if reading.gap {state.gap = true}
            for event in events {print(event.time.formatted(date:.omitted,time:.standard),event.title,event.detail)}
            if reading.data.failure || reading.gap {print("Incomplete observation interval")}
            fflush(stdout)
            let remaining = until - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 {break}
            Thread.sleep(forTimeInterval:min(1,remaining))
        }
        print("Samples",state.samples,"· distinct connections",state.traffic.endpoints.count,"· non-loopback sent",state.sent.sent,
              "· received",state.sent.received,"· loopback sent",state.local.sent)
        print("HTTP summaries",state.summaries,"· reported request bytes",state.requestBytes,
              "· gaps",state.gap,"· listener at last sample",state.logsAvailable ? "running":"unavailable")
    }
}
