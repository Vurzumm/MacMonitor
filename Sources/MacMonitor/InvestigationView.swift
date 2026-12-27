import SwiftUI

struct InspectButton: View {
    let monitor: Monitor
    let target: ProcessTarget

    var body: some View {
        Button("Investigate") { monitor.investigation = target }
            .disabled(monitor.demo || target.id.pid <= 1 || target.id.start == 0 || target.member.path.isEmpty)
            .help("Compare screen activity and network traffic for \(target.member.name)")
    }
}

struct InvestigationView: View {
    @ObservedObject var monitor: Monitor
    let target: ProcessTarget
    @Environment(\.dismiss) private var dismiss
    @State private var history: Investigation?
    @State private var minutes = 60
    @State private var revision = 0
    @State private var traffic = TrafficTracker()
    @State private var names = [TaskID:String]()
    @State private var comparison: DNSComparison?
    @State private var resolving = false
    @State private var ended = false
    private enum Mode:String,CaseIterable {
        case isolated = "Live · selected PID", history = "History", related = "Related processes"
    }
    @State private var mode = Mode.isolated
    @State private var includeRelated = false

    private var frame: CaptureReport? { monitor.sample?.capture.reports[target.id] }
    private var parent: String {
        guard let s = monitor.sample, let m = NetworkScope(target.member,sample:s).parent else {
            return "Parent " + String(target.member.parent)
        }
        return "Parent " + m.name + " (" + String(m.id.pid) + ")"
    }
    private func progress(_ status: String) {
        if CommandLine.arguments.contains("--inspect-pid") {
            try? FileHandle.standardOutput.write(contentsOf:Data(("Investigation · " + status + "\n").utf8))
        }
    }
    private func clock(_ time: Date?) -> String {
        time?.formatted(date:.omitted,time:.standard) ?? "—"
    }
    private func bytes(_ value: UInt64) -> String { value.formatted() + " B" }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"network").font(.title).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:3) {
                    Text(target.member.name).font(.title2.weight(.semibold)).textSelection(.enabled)
                    Text("\(target.owner)   ·   PID \(String(target.id.pid))   ·   \(parent)")
                        .lineLimit(2).foregroundStyle(.secondary)
                }
                Spacer()
                StopMenu(target:target,monitor:monitor)
                    .disabled(!target.isPresent(in:monitor.sample))
                Button("Show process") {
                    if let group = monitor.sample?.groups.first(where:{ $0.members.contains { $0.id == target.id } }) {
                        monitor.show(group)
                    }
                    dismiss()
                }.disabled(ended)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(20)
            StopFeedback(monitor:monitor)
            Picker("Scope",selection:$mode) {
                ForEach(Mode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal,20).padding(.bottom,12)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if mode == .isolated {
                        IsolatedPanel(monitor:monitor,member:target.member)
                    } else if mode == .related {
                        Text("Comparison adds the selected app’s other processes and any identified parent app and its helpers. Leave this tab to end comparison and clear its counters.")
                        if includeRelated {
                            live
                        } else {
                            Button("Start comparison") {includeRelated = true}.disabled(monitor.demo || ended)
                        }
                    } else {
                        historyPanel
                    }
                    Divider()
                    HStack(spacing:12) {
                        Image(systemName:"lock.fill").foregroundStyle(.secondary)
                        Text("Traffic counters can’t identify screenshots. Check an app’s exported requests for image content.")
                            .fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Button("Review an export") {
                            monitor.page = .uploads
                            dismiss()
                        }
                    }
                    Text("Network details stay in memory. Leaving Live clears the session. No packets or screens are recorded.").foregroundStyle(.secondary)
                }.padding(20).fixedSize(horizontal:false,vertical:true)
            }.id(mode).background(Color(nsColor:.controlBackgroundColor))
        }
        .frame(width:750,height:562)
        .onChange(of:mode) {
            includeRelated = false
            traffic = TrafficTracker()
            names.removeAll()
            comparison = nil
        }
        .task(id:mode == .related && includeRelated) {
            if mode == .related && includeRelated {await sampleLive()}
        }
        .task(id:"\(mode)/\(minutes)/\(revision)") {
            history = nil
            guard mode == .history else {return}
            let m = target.member, range = minutes
            if monitor.demo { history = Investigation(m,minutes:range); return }
            let value = await Task.detached(priority:.utility) { Investigation.read(m,minutes:range) }.value
            if !Task.isCancelled { history = value }
        }
    }

    @ViewBuilder private var historyPanel:some View {
        HStack {
            Label("Screen and network history",systemImage:"clock").font(.headline)
            Spacer()
            Picker("Look back",selection:$minutes) {
                ForEach([15,30,60],id:\.self) { Text("\($0) min") }
            }.pickerStyle(.segmented).labelsHidden().frame(width:215)
            Button("Refresh",systemImage:"arrow.clockwise") { revision += 1 }
                .disabled(history == nil)
        }
        if let h = history {
            if let error = h.error { Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
            if h.limited { Text("Only the first 10,000 reports of each type are included.").foregroundStyle(.orange) }
            results(h)
        } else {
            HStack { ProgressView().controlSize(.small); Text("Reading available macOS diagnostics…") }
                .foregroundStyle(.secondary)
        }
    }

    @MainActor private func sampleLive() async {
        guard !monitor.demo else {return}
        progress("Panel opened")
        while !Task.isCancelled && includeRelated && mode == .related {
            if let s = monitor.sample, s.processAvailable {
                guard s.groups.contains(where:{ $0.members.contains { $0.id == target.id && $0.path == target.member.path } }) else {
                    ended = true
                    return
                }
                let scope = NetworkScope(target.member,sample:s)
                let value = await Task.detached(priority:.utility) { TrafficSample.read(scope) }.value
                if Task.isCancelled || !includeRelated || mode != .related { return }
                if traffic.last == nil { progress(value.failure ? "Counters unavailable" : "Baseline sampled") }
                traffic.accept(value,target:target.id,lastFrame:frame?.state == .frames ? frame?.last : nil)
                for member in scope.members { names[member.id] = member.name }
                if names.count > 2200 {
                    let active = Set(traffic.observed.map(\.id))
                    names = names.filter { active.contains($0.key) }
                }
            }
            do { try await Task.sleep(nanoseconds:3_000_000_000) } catch { return }
        }
    }

    private func stat(_ name: String, _ value: String) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private func results(_ h:Investigation) -> some View {
        Panel {
            HStack {
                stat("Stream start requests",String(h.starts))
                stat("Stop requests",String(h.stops))
                stat("Positive frame reports",String(h.frames.count))
            }
            Text("Last start \(clock(h.latestStart))   ·   Last stop \(clock(h.latestStop))   ·   Last frames \(clock(h.frames.last))")
                .monospacedDigit()
            if !h.periods.isEmpty {
                DisclosureGroup("When frames were reported") {
                    Text("Reports more than 12 seconds apart appear in separate groups. A gap can also mean missing data.").foregroundStyle(.secondary)
                    ForEach(Array(h.periods.suffix(40).reversed())) { period in
                        HStack {
                            Text("\(clock(period.first)) – \(clock(period.last))")
                            Spacer()
                            Text("\(period.count) reports").foregroundStyle(.secondary)
                        }.monospacedDigit()
                    }
                }
            }
            if h.singleWindowFilters + h.selectedWindowFilters + h.displayFilters > 0 {
                Text("Capture filters   ·   \(h.singleWindowFilters) single window   ·   \(h.selectedWindowFilters) selected windows   ·   \(h.displayFilters) other display").foregroundStyle(.secondary)
            }
            if h.streamSetups > 0 && h.starts == 0 && h.frames.isEmpty {
                Text("macOS logged \(h.streamSetups) stream setup events without a matching start or frame report. Setup alone cannot establish capture.").foregroundStyle(.secondary)
            }
            if h.screenshotCalls > 0 {
                Text("Screenshot method logs   ·   \(h.screenshotCalls)   ·   These can include failed calls.").foregroundStyle(.orange)
            }
            Text("Requests can repeat. A frame report indicates screen activity. It cannot show what was saved or sent. Missing records leave gaps.").foregroundStyle(.secondary)
        }
        Panel {
            HStack {
                stat("HTTP request summaries",String(h.requests.count))
                stat("Reported request bytes",bytes(h.sent))
                stat("Within 5 seconds of frames",String(h.nearby.count))
            }
            Text(h.explanation).foregroundStyle(.secondary)
            if !h.afterStop.isEmpty {
                Text("\(h.afterStop.count) requests completed after the latest stop request. Their contents are unknown.")
            }
            if !h.domainHints.isEmpty { Text(h.domainHints.sorted().joined(separator:"  ·  ")).textSelection(.enabled) }
            if !h.requests.isEmpty {
                DisclosureGroup("Recent requests · up to 30") {
                    Text("Times show request completion. Timing alone cannot establish that a request contained screen data.").foregroundStyle(.secondary)
                    ForEach(Array(h.requests.suffix(30).reversed())) { r in
                        HStack {
                            Text(clock(r.time))
                            Text("HTTP " + String(r.status)).foregroundStyle(.secondary)
                            Spacer()
                            if r.nearFrames { Text("Near frames").foregroundStyle(.orange) }
                            Text("↑ " + bytes(r.sent)).frame(width:118,alignment:.trailing)
                            Text("↓ " + bytes(r.received)).frame(width:118,alignment:.trailing)
                        }.monospacedDigit().textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var live: some View {
        Panel {
            HStack {
                Label(ended ? "Last network sample" : "Live network traffic",systemImage:"arrow.up.arrow.down").font(.headline)
                Spacer()
                Text("\(clock(traffic.since)) – \(clock(traffic.last?.observedAt))").foregroundStyle(.secondary).monospacedDigit()
            }
            let direct = traffic.count(for:target.id)
            let peers = traffic.count(for:target.id,related:true)
            let flows = traffic.endpoints
            let own = flows.filter { $0.id == target.id }
            let other = flows.filter { $0.id != target.id }
            if traffic.last?.failure == true || monitor.sample?.processAvailable != true {
                Label("Counters unavailable or incomplete.",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            } else if traffic.intervals == 0 && !ended {
                Text("Establishing a baseline…").foregroundStyle(.secondary)
            }
            HStack {
                stat("Sent by process",bytes(direct.sent))
                stat("Received by process",bytes(direct.received))
                stat("Sent by related processes",bytes(peers.sent))
            }
            if monitor.screenEnabled && monitor.sample?.capture.status == "Listening" {
                Text("Sent during sampling intervals with a recent frame signal   ·   " + bytes(traffic.near))
            } else {
                Text("Live screen signals unavailable. Check Observe in Screen activity.").foregroundStyle(.secondary)
            }
            Text("Counts begin after the first reading of each connection. Brief connections can be missed. Local loopback is excluded. Related apps and helpers are counted separately.").foregroundStyle(.secondary)
            if own.isEmpty {
                Text("No direct connections seen in these samples.").foregroundStyle(.secondary)
            } else {
                endpoints(own)
            }
            if !other.isEmpty {
                DisclosureGroup("Related connections (\(other.count))") { endpoints(other) }
            }
            Divider()
            HStack {
                Button(resolving ? "Checking…" : "Compare DNS") {
                    resolving = true
                    Task {
                        comparison = await Task.detached(priority:.utility) { DNSComparison.resolve() }.value
                        resolving = false
                    }
                }.disabled(resolving || flows.isEmpty)
                Text("Looks up \(DNSComparison.names.joined(separator:", ")) via your DNS resolver. Shared IPs can match unrelated sites.").font(.callout).foregroundStyle(.secondary)
            }
            if let comparison {
                let matched = Set(own.flatMap { comparison.matches($0) }).sorted()
                Text("DNS at \(clock(comparison.time))  ·  \(comparison.addresses.count) of \(DNSComparison.names.count) resolved  ·  " +
                     (matched.isEmpty ? "No direct address match" : "Possible match for " + matched.joined(separator:", ")))
                    .fontWeight(.medium).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func endpoints(_ flows:[FlowKey]) -> some View {
        ForEach(Array(flows.prefix(40)),id:\.self) { key in
            let isOpen = !ended && traffic.last?.sockets[key] != nil
            VStack(alignment:.leading,spacing:3) {
                HStack {
                    Text(key.remote).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                    Text(key.loopback ? "Local" : isOpen ? "Open" : "Earlier").foregroundStyle(.secondary)
                    Spacer()
                    Text("↑ " + bytes(traffic.totals[key]?.sent ?? 0)).monospacedDigit()
                    Text("↓ " + bytes(traffic.totals[key]?.received ?? 0)).monospacedDigit()
                }
                if key.id != target.id { Text("\(names[key.id] ?? "Related process") · PID \(String(key.id.pid))").foregroundStyle(.secondary) }
                if isOpen, let total = traffic.last?.sockets[key] {
                    Text("Connection counters including earlier traffic   ↑ \(bytes(total.sent))   ↓ \(bytes(total.received))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let comparison {
                    let matches = comparison.matches(key)
                    if !matches.isEmpty { Text("Possible DNS match · " + matches.joined(separator:", ")).foregroundStyle(.tint) }
                }
            }
        }
        if flows.count > 40 { Text("Showing 40 of \(flows.count) connections.").foregroundStyle(.secondary) }
    }
}
