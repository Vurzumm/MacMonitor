import SwiftUI
import AppKit
import UniformTypeIdentifiers

private extension CleanupAdvice {
    var tint: Color {
        switch self {
        case .keep: .blue
        case .review: .orange
        case .cache: .teal
        }
    }
    var icon: String {
        switch self {
        case .keep: "lock.fill"
        case .review: "exclamationmark.triangle"
        case .cache: "arrow.triangle.2.circlepath"
        }
    }
}

private extension LeftoverScan {
    var limits: String? {
        if !processesAvailable { return "Process list unavailable. Scan again before cleanup." }
        var notes = [String]()
        if !indexAvailable { notes.append("Spotlight could not be searched. Files matched by identifier are kept.") }
        if !skipped.isEmpty { notes.append("Some locations were skipped • " + skipped.sorted().joined(separator:", ")) }
        return notes.isEmpty ? nil : notes.joined(separator:"\n")
    }
}

extension LeftoverGroup {
    @MainActor func confirmation(selected: Set<String>) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move \(selected.count) \(selected.count == 1 ? "item" : "items") for \(title) to Trash?"
        let chosen = items.filter { selected.contains($0.id) }
        var detail = ["MacMonitor cannot prove that these items are unused. They may contain saved work or settings used by another app."]
        if chosen.contains(where:{ $0.match == .agent }) {
            detail.append("Moving a login job can change what starts when you sign in. A loaded job may remain active until you sign out.")
        }
        detail.append(chosen.map(\.id).joined(separator:"\n"))
        alert.informativeText = detail.joined(separator:"\n\n")
        let cancel = alert.addButton(withTitle:"Cancel")
        let move = alert.addButton(withTitle:"Move to Trash")
        move.hasDestructiveAction = true
        move.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        return alert
    }
}

struct LeftoverReview: View {
    @ObservedObject var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var scan: LeftoverScan?
    @State private var current: String?
    @State private var query = ""
    @State private var singles = true
    @State private var guidance: CleanupAdvice?
    @State private var selected = Set<String>()
    @State private var revision = 0
    @State private var busy = false
    @State private var problem: String?
    @State private var report: AppRemoval.Report?
    @State private var back = [AppRemoval.Item]()
    private var filtered: [LeftoverGroup] {
        let needle = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return (scan?.groups ?? []).filter { group in
            if let guidance, group.advice.action != guidance { return false }
            if needle.isEmpty {return singles || !group.single}
            return group.title.localizedCaseInsensitiveContains(needle) ||
                group.advice.owner.localizedCaseInsensitiveContains(needle) ||
                group.identifier?.localizedCaseInsensitiveContains(needle) == true ||
                group.items.contains { $0.id.localizedCaseInsensitiveContains(needle) } ||
                group.commands.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
    }
    private func choose(_ group: LeftoverGroup?) {
        current = group?.id
        selected = []
        problem = nil
        report = nil
        back = []
    }
    var body: some View {
        let results = filtered
        let group = results.first { $0.id == current }
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"doc.text.magnifyingglass").font(.title).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:2) {
                    Text("Leftovers").font(.title2.weight(.semibold))
                    if let scan {
                        let running = scan.groups.reduce(0){ $0 + $1.runningAtScan }
                        Text("\(results.count) groups shown  ·  \(running) matching processes at scan  ·  \(scan.timestamp.formatted(date:.omitted,time:.standard))")
                            .foregroundStyle(.secondary).font(.callout)
                    } else { Text("Checking apps, files and background jobs…").foregroundStyle(.secondary) }
                }
                Spacer()
                if let scan {
                    Button("Save report…") { save(scan) }.disabled(busy)
                        .help("Save all groups and recommendations from the last scan")
                }
                Button("Scan again") { revision += 1 }.disabled(busy || scan == nil)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }.padding(16)
            Divider()
            if monitor.demo {
                ContentUnavailableView("Unavailable with sample data",systemImage:"lock")
            } else if let scan {
                HStack(spacing:0) {
                    sidebar(scan,results:results).frame(width:258)
                    Divider()
                    if let group {
                        details(group,scan:scan).id(group.id)
                    } else {
                        ContentUnavailableView("No matches shown",systemImage:"magnifyingglass",
                            description:Text("Try all recommendations or search by program name. Some apps store data outside the scanned folders."))
                    }
                }
                if let limits = scan.limits {
                    Divider()
                    HStack {
                        Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange)
                        Text(limits).font(.caption).lineLimit(2)
                        Spacer()
                    }.padding(10)
                }
            } else {
                ProgressView("Looking for possible leftovers…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .frame(width:826,height:548)
        .interactiveDismissDisabled(busy)
        .onChange(of:query) { choose(filtered.first) }
        .onChange(of:singles) { choose(filtered.first) }
        .onChange(of:guidance) { choose(filtered.first) }
        .task(id:revision) {
            guard !monitor.demo else {return}
            scan = nil
            choose(nil)
            let watches = monitor.watches
            let loaded = await Task.detached(priority:.userInitiated) { LeftoverScanner().scan(watches:watches) }.value
            guard !Task.isCancelled else {return}
            scan = loaded
            choose(filtered.first)
        }
    }

    private func save(_ scan: LeftoverScan) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacMonitor cleanup review.md"
        panel.allowedContentTypes = [UTType(filenameExtension:"md") ?? .plainText]
        panel.message = "Include all groups from this scan, even hidden matches. The report contains program names and file categories."
        guard panel.runModal() == .OK, let url = panel.url else {return}
        do { try scan.markdown.write(to:url,atomically:true,encoding:.utf8) }
        catch { NSAlert(error:error).runModal() }
    }

    private func sidebar(_ scan: LeftoverScan, results: [LeftoverGroup]) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Find program or identifier",text:$query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {query = ""} label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(8).background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
            Picker("Recommendation",selection:$guidance) {
                Text("All recommendations · \(scan.groups.count)").tag(nil as CleanupAdvice?)
                ForEach(CleanupAdvice.allCases,id:\.self) { action in
                    Text("\(action.rawValue) · \(scan.count(action))").tag(Optional(action))
                }
            }.labelsHidden()
            let count = scan.groups.filter(\.single).count
            Toggle("Include single matches (\(count))",isOn:$singles).toggleStyle(.checkbox)
                .font(.callout).disabled(!query.isEmpty)
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(results) { group in
                        Button { choose(group) } label: {
                            HStack(spacing:8) {
                                let hint = group.advice
                                Image(systemName:group.runningAtScan > 0 ? "waveform.path.ecg" : hint.action.icon)
                                    .frame(width:19).foregroundStyle(hint.action.tint)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(hint.owner == "Unknown program" ? group.title : hint.owner).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    Text(group.runningAtScan > 0 ? "\(group.runningAtScan) running at scan" :
                                         "\(hint.action.rawValue) · \(group.items.count) \(group.items.count == 1 ? "item" : "items")")
                                        .font(.caption).foregroundStyle(hint.action.tint)
                                }
                                Spacer(minLength:0)
                            }
                            .padding(9).contentShape(Rectangle())
                            .background(current == group.id ? Color.accentColor.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:8))
                        }.buttonStyle(.plain).help(group.title)
                    }
                }
            }
            Text("A match alone cannot prove an uninstall. Search includes hidden single matches.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(12).disabled(busy).background(Color.primary.opacity(0.025))
    }

    private func path(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            .fixedSize(horizontal:false,vertical:true)
    }
    private func reveal(_ url: URL) -> some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label:{ Image(systemName:"folder") }
            .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(url.lastPathComponent) in Finder")
    }
    private func details(_ group: LeftoverGroup, scan: LeftoverScan) -> some View {
        let running = group.active(in:monitor.sample)
        let hint = group.advice
        let keep = hint.action == .keep
        return VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Text(hint.owner).font(.title3.weight(.semibold)).textSelection(.enabled)
                        Spacer()
                        Label(hint.action.rawValue,systemImage:hint.action.icon)
                            .font(.callout.weight(.semibold)).foregroundStyle(hint.action.tint)
                    }
                    path(group.identifier ?? group.title)
                    VStack(alignment:.leading,spacing:5) {
                        Text(hint.evidence).fontWeight(.medium)
                        Text(hint.reason)
                        if !group.formerPaths.isEmpty || !group.commands.isEmpty { Text(group.reason).font(.callout) }
                    }.fixedSize(horizontal:false,vertical:true).padding(12).frame(maxWidth:.infinity,alignment:.leading)
                        .background(hint.action.tint.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                    ForEach(group.formerPaths.sorted(),id:\.self) { path($0) }
                    if !group.commands.isEmpty {
                        Text("Launch targets").font(.headline)
                        ForEach(group.commands.sorted(),id:\.self) {path($0)}
                    }
                    if !running.isEmpty {
                        Divider()
                        Text("Running now").font(.headline)
                        Text("Check the executable path and save your work before stopping a process. Quit matching processes before moving files.").font(.callout)
                        ForEach(running) { target in
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(target.label).fontWeight(.medium)
                                    path(target.member.path)
                                }
                                Spacer()
                                StopMenu(target:target,monitor:monitor)
                            }
                        }
                    }
                    if let notice = monitor.stopNotice, group.matches(notice.target.member.path) {
                        StopFeedback(monitor:monitor)
                    }
                    if !group.reviewOnly.isEmpty {
                        Divider()
                        ForEach(group.reviewOnly) { hint in
                            HStack {
                                VStack(alignment:.leading) { Text(hint.message); path(hint.url.path) }
                                Spacer()
                                reveal(hint.url)
                            }
                        }
                    }
                    if !group.items.isEmpty {
                        Divider()
                        if let report {
                            receipt(report,group:group)
                        } else {
                            Text(keep ? "Protected files" : "Review files").font(.headline)
                            ForEach(group.items) { item in
                                HStack(spacing:10) {
                                    if keep {Image(systemName:"lock").foregroundStyle(.secondary)}
                                    else {
                                        Toggle(item.label,isOn:Binding(get:{ selected.contains(item.id) },set:{ value in
                                            if value {selected.insert(item.id)} else {selected.remove(item.id)}
                                        })).toggleStyle(.checkbox).labelsHidden()
                                    }
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.label + (item.match == .name ? " · Name match only" : "")).fontWeight(.medium)
                                        Text(hint.impact(item)).font(.callout)
                                        path(item.id)
                                    }
                                    Spacer(minLength:4)
                                    reveal(item.url)
                                }
                            }
                        }
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(busy)
            Divider()
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.top,10)
            }
            HStack {
                if busy { ProgressView().controlSize(.small); Text("Rechecking…") }
                else if report != nil {Text("Scan again to refresh all results.").foregroundStyle(.secondary)}
                else if keep {Text(group.runningAtScan > 0 ? "Quit the matching process and scan again." : "Protected from cleanup in this scan.").foregroundStyle(.secondary)}
                else { Text("\(selected.count) selected").foregroundStyle(.secondary) }
                Spacer()
                if report == nil && !keep {
                    Button("Move to Trash…",role:.destructive) { confirm(group) }
                        .disabled(busy || selected.isEmpty || !running.isEmpty || !scan.processesAvailable || monitor.sample?.processAvailable != true)
                }
            }.padding(14)
        }
    }

    @ViewBuilder private func receipt(_ report: AppRemoval.Report, group: LeftoverGroup) -> some View {
        Text("Moved to Trash · \(report.moved.count) of \(selected.count)").font(.headline)
        if !report.moved.isEmpty {
            Text("You can restore items from Trash in Finder. If a login job returns, check Login Items & Extensions and sign out after saving your work.")
                .font(.callout).foregroundStyle(.secondary)
        }
        ForEach(group.items) { item in
            let returned = back.contains(item)
            let moved = report.moved.contains(item)
            HStack {
                VStack(alignment:.leading) {
                    Text(returned ? "Reappeared" : moved ? "Moved to Trash" : "Left in place").fontWeight(.medium)
                    path(item.id)
                }
                Spacer()
                if returned || !moved {reveal(item.url)}
            }
        }
    }

    private func confirm(_ group: LeftoverGroup) {
        guard !monitor.demo, !busy, !selected.isEmpty, report == nil, group.advice.action != .keep, group.active(in:monitor.sample).isEmpty,
              group.confirmation(selected:selected).runModal() == .alertSecondButtonReturn else {return}
        let choices = selected
        let watches = monitor.watches
        busy = true
        problem = nil
        Task { @MainActor in
            defer {busy = false}
            do {
                let result = try await Task.detached(priority:.userInitiated) {
                    try LeftoverScanner().remove(group,selected:choices,watches:watches)
                }.value
                if !result.moved.isEmpty {try? await Task.sleep(nanoseconds:1_500_000_000)}
                back = await Task.detached { result.reappeared() }.value
                report = result
                problem = result.problem
            } catch { problem = error.localizedDescription }
        }
    }
}
