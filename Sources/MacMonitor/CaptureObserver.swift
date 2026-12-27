import Foundation

/// Serializes live system messages without storing a log file. The only
/// external executable is the system log reader, run as the current user.
final class CaptureObserver: @unchecked Sendable {
    private let lock = NSLock()
    private var tracker = CaptureTracker()
    private var process: Process?
    private var status = "Off"
    private var generation = 0

    static func decoder() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return f
    }

    static func read(_ handle:FileHandle, consume:(CaptureLine,Date)->Void) {
        let decoder = JSONDecoder()
        let date = Self.decoder()
        var buffer = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let end = buffer.firstIndex(of:10) {
                let part = buffer[..<end]
                if part.count <= 32768,
                   let event = try? decoder.decode(CaptureLine.self,from:part),
                   let time = date.date(from:event.timestamp) {
                    consume(event,time)
                }
                buffer.removeSubrange(...end)
            }
            if buffer.count > 32768 { buffer.removeAll() }
        }
        try? handle.close()
    }

    static func reader(_ operation:[String], pipe:Pipe, predicate:String = CaptureTracker.predicate) -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/log")
        task.arguments = operation + ["--style","ndjson","--predicate",predicate]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        return task
    }
    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard process == nil else { return }
        let pipe = Pipe()
        let task = Self.reader(["stream"],pipe:pipe)
        do { try task.run() } catch { status = "Unavailable"; return }
        process = task
        status = "Listening"
        generation += 1
        let run = generation
        DispatchQueue.global(qos:.utility).async { [weak self] in
            Self.read(pipe.fileHandleForReading) { line,time in
                guard let self else { return }
                self.lock.lock()
                defer { self.lock.unlock() }
                if self.generation == run { self.tracker.consume(line,at:time) }
            }
            task.waitUntilExit()
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            if self.generation == run {
                self.status = "Unavailable"
                self.process = nil
                self.tracker = CaptureTracker()
            }
        }
    }
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        if let process, process.isRunning { process.terminate() }
        process = nil
        tracker = CaptureTracker()
        status = "Off"
    }
    deinit { stop() }

    func attach(_ sample:inout Sample) {
        lock.lock()
        defer { lock.unlock() }
        sample.capture = tracker.snapshot(sample,status:status)
        for i in sample.groups.indices {
            sample.groups[i].screens = sample.groups[i].members.compactMap { sample.capture.reports[$0.id] }
        }
    }

    // Optional local diagnostic. Never use a past PID to attach a historical
    // event to a newly running app. Print aggregate capture observations only.
    static func audit(minutes:Int) {
        let pipe = Pipe()
        let task = reader(["show","--last","\(minutes)m"],pipe:pipe)
        var t = CaptureTracker()
        var history = [String:[Date]]()
        do { try task.run() } catch { print("Capture history unavailable");return }
        read(pipe.fileHandleForReading) { line,time in
            if let event = t.consume(line,at:time) {
                let name = (event.path as NSString).lastPathComponent
                history[name,default:[]].append(time)
            }
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { print("Capture history unavailable");return }
        print("Last \(minutes) minutes • stream starts \(t.startsSeen), stops \(t.stops), positive frame reports \(t.samples), associated \(t.knownSamples)")
        for (name,times) in history.sorted(by:{ $0.key < $1.key }) {
            print(name,"· likely source ·",times.count,"frame reports ·",times.first!.formatted(),"to",times.last!.formatted())
        }
        print("Historical observations only. Past window state is unknown.")
    }
    @MainActor static func check(seconds:Int) {
        let reader = Reader()
        let source = CaptureObserver()
        source.start()
        defer { source.stop() }
        var prior = ""
        var timeline = Timeline()
        for i in 0..<seconds {
            var s = reader.read(.current(),observations:Observations(tasks:Probe.tasks(),windows:Probe.visible(),audio:[:],camera:nil))
            source.attach(&s)
            let alerts = timeline.accept(s,watches:[]).filter { $0.category == .privacy }
            let rows = s.groups.filter { !$0.screens.isEmpty || $0.isAssistant }.map { g in
                let evidence = g.screens.map { "\($0.name) · \($0.state.rawValue)" + ($0.afterClosing ? " after window loss" : "") }
                return [g.name,g.visibility.rawValue,evidence.isEmpty ? "no attributed frames" : evidence.joined(separator:", ")].joined(separator:" · ")
            }.sorted()
            let detail = ([s.capture.status + " · " + s.capture.summary] + rows).joined(separator:"\n")
            if detail != prior || !alerts.isEmpty {
                print("Check \(i+1) • \(s.time.formatted(date:.omitted,time:.standard))\n\(detail)")
                for alert in alerts { print("Privacy alert:",alert.subject,alert.title) }
                fflush(stdout)
                prior = detail
            }
            if i + 1 < seconds { RunLoop.current.run(until:Date().addingTimeInterval(1)) }
        }
    }
}
