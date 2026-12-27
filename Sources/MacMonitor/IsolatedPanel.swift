import SwiftUI
import Charts

struct IsolatedPanel:View {
    @ObservedObject var monitor:Monitor
    let member:Member
    @State private var state:IsolatedState
    @State private var running = true
    @State private var session:SingleProcessWatch?
    @State private var feed:ProcessFeed?
    @State private var copies = [ProcessFeed.Result]()
    @State private var preview:UUID?
    @State private var feedMessage:String?
    @State private var dns:DNSComparison?
    @State private var resolving = false

    init(monitor:Monitor,member:Member) {
        self.monitor = monitor
        self.member = member
        _state = State(initialValue:IsolatedState(member:member))
    }
    private func size(_ value:UInt64) -> String {
        value < 10000 ? value.formatted() + " B" : value.sizeText
    }
    private func clock(_ value:Date) -> String {value.formatted(date:.omitted,time:.standard)}
    private var active:Bool { running && !state.ended }
    private var status:String {
        if state.ended {return "Process exited or identity unavailable"}
        if !running {return "Stopped"}
        if state.traffic.last?.failure == true {return "Counters unavailable"}
        if state.samples == 0 {return "Connecting…"}
        return "Live · PID " + String(member.id.pid) + " only"
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Circle().fill(active && state.traffic.last?.failure == false ? Color.teal : .secondary).frame(width:9,height:9)
                Text(status).font(.headline)
                Spacer()
                if let date = state.traffic.last?.observedAt {
                    Text("Last sample " + clock(date)).monospacedDigit().foregroundStyle(.secondary)
                }
                Button(active ? "Stop watching" : "New session") {
                    if active {stop()}
                    else {
                        state = IsolatedState(member:member)
                        dns = nil
                        running = true
                    }
                }.disabled(monitor.demo || state.ended)
            }
            Text("Only this process’s direct connections and diagnostic events appear here. Its parent, helpers and other apps are excluded.")
                .font(.callout).foregroundStyle(.secondary)
            rates
            connections
            events
            exports
        }
        .task(id:running) { if running && !monitor.demo {await observe()} }
        .task(id:feed?.path) { if let feed {await listen(feed)} }
        .onDisappear {stop()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) {_ in stop()}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.willCloseNotification)) { event in
            if let window = event.object as? NSWindow,window === (NSApp.delegate as? AppDelegate)?.window { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) {_ in preview = nil}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) {_ in stop()}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.sessionDidResignActiveNotification)) {_ in stop()}
    }

    private var rates:some View {
        Panel {
            HStack {
                metric("Sent",size(state.sent.sent),.blue)
                metric("Received",size(state.sent.received),.teal)
                metric("HTTP summaries",String(state.summaries),.primary)
                metric("Open connections",String(state.open.count),.primary)
            }
            Chart(state.speeds) { point in
                LineMark(x:.value("Time",point.time),y:.value("Bytes per second",point.up))
                    .foregroundStyle(by:.value("Direction","Sent"))
                LineMark(x:.value("Time",point.time),y:.value("Bytes per second",point.down))
                    .foregroundStyle(by:.value("Direction","Received"))
            }
            .chartForegroundStyleScale(["Sent":Color.blue,"Received":Color.teal])
            .chartXScale(domain:(state.traffic.last?.observedAt ?? Date()).addingTimeInterval(-60)...(state.traffic.last?.observedAt ?? Date()))
            .chartYScale(domain:0...max(1,state.speeds.map {max($0.up,$0.down)}.max() ?? 0))
            .chartLegend(.hidden).chartXAxis(.hidden).frame(height:68)
            .accessibilityLabel("Sent and received bytes per second over the last minute")
            HStack {
                Text("Last minute · bytes per second")
                Spacer()
                if let speed = state.speeds.last {
                    Text("↑ " + size(UInt64(speed.up.rounded())) + "/s").foregroundStyle(.blue)
                    Text("↓ " + size(UInt64(speed.down.rounded())) + "/s").foregroundStyle(.teal)
                } else {Text("Waiting for two samples")}
            }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if state.gap {Text("Some intervals were missing or incomplete.").foregroundStyle(.orange)}
            Text("Totals exclude loopback and bytes already present when a connection first appears. Short transfers can be missed.")
                .foregroundStyle(.secondary).font(.callout)
            if state.local.sent > 0 || state.local.received > 0 {
                Text("Local loopback only    ↑ " + size(state.local.sent) + "   ↓ " + size(state.local.received))
            }
            if state.traffic.near > 0 {
                Text("Sent near a recent frame signal · " + size(state.traffic.near) + ". Timing cannot establish image content.").foregroundStyle(.orange)
            }
        }
    }
    private func metric(_ label:String,_ value:String,_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var connections:some View {
        Panel {
            let flows = state.traffic.endpoints
            HStack {
                Label("Connections",systemImage:"network").font(.headline)
                Spacer()
                Button(resolving ? "Checking…" : "Compare DNS") {
                    resolving = true
                    let current = session
                    Task {
                        let answer = await Task.detached(priority:.utility) { DNSComparison.resolve() }.value
                        if session === current {dns = answer}
                        resolving = false
                    }
                }.disabled(resolving || flows.isEmpty || !active)
            }
            if flows.isEmpty {
                Text(state.traffic.last?.failure == true ? "Unable to read sockets." : "No direct connections observed yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(flows.prefix(30)),id:\.self) { key in
                VStack(alignment:.leading,spacing:3) {
                    let count = state.traffic.totals[key] ?? NetworkCounter()
                    HStack {
                        Text(key.remote).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                        Text(key.loopback ? "Local" : active && state.traffic.last?.sockets[key] != nil ? "Open" : "Earlier").foregroundStyle(.secondary)
                        Spacer()
                        Text("↑ " + size(count.sent) + "   ↓ " + size(count.received)).monospacedDigit()
                    }
                    if let dns, !dns.matches(key).isEmpty {
                        Text("Possible DNS match · " + dns.matches(key).joined(separator:", ")).foregroundStyle(.blue)
                    }
                }
            }
            if flows.count > 30 {Text("Showing 30 of \(flows.count) connections.")}
            Text("Compare DNS looks up \(DNSComparison.names.joined(separator:", ")) on demand. A shared IP cannot verify a destination.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var events:some View {
        Panel {
            HStack {
                Label("Recent activity",systemImage:"waveform.path.ecg").font(.headline)
                Spacer()
                if active && state.samples > 0 && !state.logsAvailable {
                    Text("Diagnostic stream unavailable").foregroundStyle(.orange)
                }
            }
            Text("Apple HTTP summaries, screen method calls and socket changes. HTTP sizes can overlap socket counts. Request bodies stay hidden unless the app shares them below.")
                .font(.callout).foregroundStyle(.secondary)
            if state.summaries > 0 {
                Text("Reported HTTP request bytes · " + size(state.requestBytes)).fontWeight(.medium)
            }
            if state.recent.isEmpty {Text("No matching events observed.").foregroundStyle(.secondary)}
            ForEach(Array(state.recent.prefix(15))) { event in
                HStack(spacing:12) {
                    Text(clock(event.time)).foregroundStyle(.secondary)
                    Text(event.title).fontWeight(.medium)
                    Spacer()
                    Text(event.detail).textSelection(.enabled)
                }.font(.callout).monospacedDigit()
            }
        }
    }

    private var exports:some View {
        Panel {
            HStack {
                Label("Live request copies",systemImage:"arrow.up.doc").font(.headline)
                Text("Opt-in apps only").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(feed == nil ? "Allow copies…" : "Disconnect and clear") {
                    if feed != nil {disconnect()}
                    else {allowFeed()}
                }.disabled(!active || member.uid != getuid() || monitor.demo)
            }
            Text("The selected program must explicitly provide copies of its outgoing data. This feature cannot decrypt a connection. Only use it with a program you trust and control.")
                .foregroundStyle(.secondary)
            if let feed {
                Text("Give this private local socket path to the program’s export feature. Only this PID can send copies.")
                Text(feed.path).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                if copies.isEmpty {Text("Waiting for the program to provide a copy…").foregroundStyle(.secondary)}
            }
            if let feedMessage {Text(feedMessage).foregroundStyle(.orange)}
            ForEach(copies) { item in
                Divider()
                HStack {
                    Text(clock(item.time)).foregroundStyle(.secondary)
                    Text(item.summary).fontWeight(.medium)
                    if item.partial {Text("Partial").foregroundStyle(.orange)}
                    Spacer()
                    Text(size(UInt64(item.bytes)))
                }
                ForEach(item.images) { image in
                    HStack {
                        Text("\(image.format) · \(image.width) × \(image.height)")
                        Spacer()
                        Button(preview == image.id ? "Hide" : "Reveal image") {preview = preview == image.id ? nil:image.id}
                    }
                    if preview == image.id,let pixels = image.preview {
                        Image(decorative:pixels,scale:1).resizable().scaledToFit().frame(maxWidth:480,maxHeight:300)
                    }
                }
            }
            if !copies.isEmpty {Text("App-provided data cannot independently prove delivery or screen origin.").foregroundStyle(.secondary)}
        }
    }
    @MainActor private func observe() async {
        let watch = SingleProcessWatch(member)
        session = watch
        defer {watch.stop()}
        while !Task.isCancelled && active && session === watch {
            let reading = await Task.detached(priority:.utility) { watch.read() }.value
            guard !Task.isCancelled,session === watch,active else {return}
            guard let reading else {state.ended = true;stop();return}
            let report = monitor.sample?.capture.reports[member.id]
            if state.samples == 0 && CommandLine.arguments.contains("--inspect-pid") {
                let progress = reading.data.failure ? "Single-PID sample unavailable\n":"Single-PID baseline sampled\n"
                try? FileHandle.standardOutput.write(contentsOf:Data(progress.utf8))
            }
            state.logsAvailable = reading.logsAvailable
            if reading.gap { state.gap = true }
            state.update(reading.data,events:reading.events,frame:report?.state == .frames ? report?.last:nil)
            if state.ended {stop();return}
            do {try await Task.sleep(nanoseconds:1_000_000_000)} catch {return}
        }
    }
    @MainActor private func allowFeed() {
        let prompt = NSAlert()
        prompt.messageText = "Allow local copies from \(member.name)?"
        prompt.informativeText = "Only PID \(String(member.id.pid)) can provide diagnostic copies. They may contain personal images. MacMonitor keeps up to ten summaries and small previews in memory. Disconnect or leave Live to clear them."
        prompt.addButton(withTitle:"Cancel")
        prompt.addButton(withTitle:"Allow copies")
        guard prompt.runModal() == .alertSecondButtonReturn,active else {return}
        feed = ProcessFeed(member)
        feedMessage = feed == nil ? "Could not start the private channel." : nil
    }
    @MainActor private func listen(_ receiver:ProcessFeed) async {
        while !Task.isCancelled && feed === receiver && active {
            let event = await Task.detached(priority:.utility) { receiver.poll() }.value
            guard feed === receiver,!Task.isCancelled,active else {return}
            switch event {
            case .idle: break
            case .rejected:feedMessage = "Rejected a connection from another process."
            case .invalid:feedMessage = "Skipped an incomplete, oversized or unsupported copy."
            case .unavailable:disconnect();feedMessage = "The private channel closed.";return
            case .received(let item):
                copies = Array(([item]+copies).prefix(10))
                feedMessage = nil
            }
            do {try await Task.sleep(nanoseconds:250_000_000)} catch {return}
        }
    }
    private func disconnect() {
        feed?.stop()
        feed = nil
        copies.removeAll()
        preview = nil
        feedMessage = nil
    }
    private func stop() {
        running = false
        session?.stop()
        session = nil
        disconnect()
    }
}
