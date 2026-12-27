import Foundation

struct RequestSummary: Identifiable {
    let id = UUID()
    let time: Date
    let sent: UInt64
    let received: UInt64
    let status: Int
    var nearFrames = false

    init?(time:Date, message:String) {
        guard message.contains(" summary for "), message.count < 4096 else { return nil }
        func value(_ key:String) -> UInt64? {
            guard let r = message.range(of:"\\b" + key + "=[0-9]+\\b",options:.regularExpression) else { return nil }
            return UInt64(message[r].dropFirst(key.count+1))
        }
        guard let up = value("request_bytes"), let down = value("response_bytes"),
              let code = value("response_status"), code <= 599 else { return nil }
        self.time = time
        sent = up
        received = down
        status = Int(code)
    }
}

struct Investigation {
    struct FramePeriod: Identifiable {
        let first: Date
        var last: Date
        var count: Int
        var id: Date { first }
    }
    let member: Member
    var minutes: Int
    var starts = 0
    var streamSetups = 0
    var screenshotCalls = 0
    var stops = 0
    var singleWindowFilters = 0
    var selectedWindowFilters = 0
    var displayFilters = 0
    var latestStart: Date?
    var latestStop: Date?
    var frames = [Date]()
    private(set) var periods = [FramePeriod]()
    var requests = [RequestSummary]()
    var domainHints = Set<String>()
    var limited = false
    var error: String?
    private var tracker = CaptureTracker()

    init(_ m:Member, minutes:Int) {
        member = m
        self.minutes = min(max(minutes,1),60)
    }
    var sent: UInt64 { requests.reduce(0){ $0 &+ $1.sent } }
    var received: UInt64 { requests.reduce(0){ $0 &+ $1.received } }
    var nearby: [RequestSummary] { requests.filter(\.nearFrames) }
    var afterStop: [RequestSummary] {
        guard let stop = latestStop, stop >= (latestStart ?? .distantPast),
              stop >= (frames.last ?? .distantPast) else { return [] }
        return requests.filter { $0.time > stop }
    }
    var explanation: String {
        if let error { return error }
        if !domainHints.isEmpty { return "OpenAI-related names appeared in this process’s network diagnostics. They cannot be tied to the contents of a request." }
        if requests.isEmpty { return "No matching HTTP summaries were visible. Other network libraries can send data without producing these records." }
        return "No OpenAI hostname was visible in the selected network records. Destinations may be hidden. The request contents are unknown."
    }
    // Accept only whole DNS names under these suffixes. Never infer an
    // organization from a shared IP address, PID owner or timing alone.
    static func domain(in message:String) -> Set<String> {
        let suffixes = ["openai.com","chatgpt.com","oaiusercontent.com","oaistatic.com"]
        var result = Set<String>()
        for part in message.lowercased().split(whereSeparator:{ $0.isWhitespace || "[](),<>:".contains($0) }) {
            if part.count > 253 || part.contains("/") || part.contains("@") { continue }
            let name = part.hasSuffix(".") ? String(part.dropLast()) : String(part)
            if !name.hasPrefix("."), !name.contains(".."),
               let root = suffixes.first(where:{ name == $0 || name.hasSuffix("." + $0) }),
               name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }) {
                result.insert(root)
            }
        }
        return result
    }
    mutating func accept(_ line:CaptureLine, at time:Date) {
        guard member.id.start != 0, Double(member.id.start)/1e6 <= time.timeIntervalSince1970 else { return }
        let own = line.processID == member.id.pid && line.processImagePath == member.path
        guard own || line.processImagePath == CaptureTracker.daemon else { return }
        let m = line.eventMessage
        if own && line.senderImagePath.hasPrefix("/System/Library/Frameworks/") &&
            (line.senderImagePath.hasSuffix("/CFNetwork") || line.senderImagePath.hasSuffix("/Network")) {
            if let request = RequestSummary(time:time,message:m) {
                if requests.count < 10000 { requests.append(request) } else { limited = true }
            }
            domainHints.formUnion(Self.domain(in:m))
            return
        }
        if own && line.senderImagePath == CaptureTracker.framework {
            if m.contains("[SCStream initWithFilter:") { streamSetups += 1 }
            if m.contains("[SCScreenshotManager capture") { screenshotCalls += 1 }
            if m.contains("[SCStream startCaptureWithCompletionHandler:") { starts += 1; latestStart = time }
            if m.contains("[SCStream stopCaptureWithCompletionHandler:") { stops += 1; latestStop = time }
            if m.contains("[SCContentFilter initWithDesktopIndependentWindow:") { singleWindowFilters += 1 }
            else if m.contains("[SCContentFilter initWithDisplay:includingWindows:") { selectedWindowFilters += 1 }
            else if m.contains("[SCContentFilter initWithDisplay:") { displayFilters += 1 }
        }
        if let report = tracker.consume(line,at:time), report.pid == member.id.pid,
           report.path == member.path {
            if frames.count < 10000 { frames.append(report.time) } else { limited = true }
        }
    }
    mutating func correlate() {
        // The timestamps are report/completion times. There is no causal
        // link implied by this symmetric five-second proximity check.
        frames.sort()
        periods.removeAll()
        for date in frames {
            if let i = periods.indices.last, date.timeIntervalSince(periods[i].last) <= 12 {
                periods[i].last = date
                periods[i].count += 1
            } else {
                periods.append(FramePeriod(first:date,last:date,count:1))
            }
        }
        requests.sort { $0.time < $1.time }
        var j = 0
        for i in requests.indices {
            let t = requests[i].time
            while j < frames.count && t.timeIntervalSince(frames[j]) > 5 { j += 1 }
            requests[i].nearFrames = j < frames.count && abs(t.timeIntervalSince(frames[j])) <= 5
        }
    }
    static func read(_ member:Member, minutes:Int) -> Investigation {
        var result = Investigation(member,minutes:minutes)
        guard member.id.pid > 1, member.id.start > 0, !member.path.isEmpty else {
            result.error = "Cannot verify this process identity."
            return result
        }
        let pid = member.id.pid
        // Fixed metadata selectors. Do not include URLs, window lists, HTTP
        // headers, command lines, private data or application document logs.
        let predicate = """
        ((processID == \(pid) OR processImagePath == '\(CaptureTracker.daemon)') AND (\(CaptureTracker.predicate))) OR
        (processID == \(pid) AND ((senderImagePath == '\(CaptureTracker.framework)' AND (eventMessage CONTAINS '[SCContentFilter initWith' OR eventMessage CONTAINS '[SCStream initWithFilter:' OR eventMessage CONTAINS '[SCScreenshotManager capture')) OR
        (subsystem == 'com.apple.CFNetwork' AND category == 'Summary' AND eventMessage CONTAINS 'request_bytes=') OR
        (subsystem == 'com.apple.network' AND category == 'connection' AND (eventMessage CONTAINS[c] 'openai.com' OR eventMessage CONTAINS[c] 'chatgpt.com' OR eventMessage CONTAINS[c] 'oaiusercontent.com' OR eventMessage CONTAINS[c] 'oaistatic.com'))))
        """
        let pipe = Pipe()
        let task = CaptureObserver.reader(["show","--last","\(result.minutes)m"],pipe:pipe,predicate:predicate)
        do { try task.run() } catch { result.error = "Could not start the system log reader.";return result }
        CaptureObserver.read(pipe.fileHandleForReading) { line,time in result.accept(line,at:time) }
        task.waitUntilExit()
        if task.terminationStatus != 0 { result.error = "macOS did not return a complete diagnostic report." }
        result.correlate()
        return result
    }
}
