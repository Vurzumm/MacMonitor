import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ReviewRemovalButton: View {
    let monitor: Monitor
    let path: String

    var body: some View {
        Button("Uninstall…") {
            if !monitor.demo { monitor.removal = RemovalRequest(url:URL(fileURLWithPath:path)) }
        }
        .disabled(monitor.demo)
        .help("Review the app and related files before moving anything to Trash")
    }
}

struct Uninstaller: View {
    @ObservedObject var monitor: Monitor
    @State private var apps = [AppRemoval.App]()
    @State private var query = ""
    @State private var loading = true
    @State private var refresh = 0

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "Review"
        panel.message = "Choose an app to review. No files will be moved yet."
        if panel.runModal() == .OK, let url = panel.url {
            monitor.removal = RemovalRequest(url:url)
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Image(systemName:"trash").font(.title2).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:3) {
                    Text("Remove apps and related files").font(.headline)
                    Text("Review each item first. MacMonitor never empties your Trash.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Scan for leftovers…") { monitor.showLeftovers = true }
                    .disabled(monitor.demo).buttonStyle(.borderedProminent)
                Button("Choose app…") { chooseApp() }.disabled(monitor.demo)
            }
            .padding(14).background(Color.accentColor.opacity(0.065),in:RoundedRectangle(cornerRadius:12))
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search installed apps",text:$query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
                Divider().frame(height:16)
                Button { refresh += 1 } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.plain).disabled(loading || monitor.demo).help("Refresh installed apps")
            }.padding(9).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
            let results = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.identifier.localizedCaseInsensitiveContains(query) }
            if monitor.demo {
                ContentUnavailableView("Unavailable with sample data",systemImage:"lock")
            } else if loading {
                ProgressView("Checking Applications folders…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if results.isEmpty {
                ContentUnavailableView("No matching apps",systemImage:"magnifyingglass",description:Text("Try a different search or choose an app from your home folder."))
            } else {
                HStack {
                    Text("Applications").fontWeight(.semibold)
                    Text("\(results.count)").foregroundStyle(.secondary)
                    Spacer()
                    Text("Includes apps that aren’t running").foregroundStyle(.secondary)
                }.font(.callout)
                ScrollView {
                    LazyVStack(spacing:0) {
                        let running = Set((monitor.sample?.groups ?? []).flatMap(\.members).compactMap { Reader.appPath($0.path) })
                        ForEach(results) { app in
                            HStack(spacing:12) {
                                Image(nsImage:NSWorkspace.shared.icon(forFile:app.id)).resizable().frame(width:34,height:34)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(app.name).fontWeight(.semibold).lineLimit(1)
                                    Text(app.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                if running.contains(app.id) {
                                    Label("Running",systemImage:"circle.fill").font(.caption).foregroundStyle(.teal)
                                }
                                ReviewRemovalButton(monitor:monitor,path:app.id)
                            }.padding(.vertical,10).padding(.trailing,6)
                            Divider()
                        }
                    }
                }
            }
            Text("Lists standalone apps in /Applications and ~/Applications. Use the developer’s uninstaller first if one is available.")
                .foregroundStyle(.secondary).font(.caption)
        }
        .padding(.horizontal,22).padding(.bottom,16)
        .task(id: "\(refresh)-\(monitor.removal == nil)") {
            guard !monitor.demo, monitor.removal == nil else { return }
            loading = true
            let list = await Task.detached(priority:.userInitiated) { AppRemoval().installed() }.value
            guard !Task.isCancelled else { return }
            apps = list
            loading = false
        }
    }
}

struct RemovalSheet: View {
    @ObservedObject var monitor: Monitor
    let request: RemovalRequest
    @Environment(\.dismiss) private var dismiss
    @State private var plan: AppRemoval.Plan?
    @State private var selected = Set<String>()
    @State private var report: AppRemoval.Report?
    @State private var failure: String?
    @State private var revision = 0
    @State private var working = false
    @State private var reappeared = [AppRemoval.Item]()
    @State private var check = 0
    @State private var checking = false

    private var running: [ProcessTarget] {
        guard let plan else { return [] }
        return (monitor.sample?.groups ?? []).flatMap { group in
            group.members.filter { plan.isInUse($0.path,selected:selected) }.map { ProcessTarget($0,in:group) }
        }.sorted { $0.id.pid < $1.id.pid }
    }
    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func folderButton(_ url: URL) -> some View {
        Button { reveal(url) } label: { Image(systemName:"folder") }
            .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(url.lastPathComponent) in Finder")
    }
    private func location(_ url: URL) -> some View {
        Text(url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            .fixedSize(horizontal:false,vertical:true)
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:report == nil ? "trash" : (report?.clean == true ? "checkmark.circle" : "exclamationmark.triangle"))
                    .font(.title).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:4) {
                    Text(report == nil ? "Review uninstall" : "Removal results").font(.title2.weight(.semibold))
                    Text(request.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let plan { Text(plan.signer.label).foregroundStyle(.secondary).font(.callout) }
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if let failure { warning(failure) }
                    if let plan {
                        if let report { results(report,plan:plan) }
                        else { review(plan) }
                    } else if failure == nil {
                        ProgressView("Checking app identity and related files…").padding(.vertical,40)
                            .frame(maxWidth:.infinity)
                    } else {
                        HStack { location(request.url); Spacer(); folderButton(request.url) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
            }.disabled(working)
            Divider()
            HStack {
                if report == nil {
                    if plan != nil || failure != nil {
                        Button("Refresh") { revision += 1 }.disabled(working)
                            .help("Rescan and reset file choices")
                    }
                    if working { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                    if let plan {
                        Button("Move to Trash (\(selected.count))…",role:.destructive) { confirm(plan) }
                            .disabled(working || monitor.demo || !running.isEmpty || monitor.sample?.processAvailable != true)
                    }
                } else {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }.padding(16)
        }.frame(width:706,height:550)
        .interactiveDismissDisabled(working)
        .task(id:revision) {
            guard !monitor.demo else { failure = "Uninstall is disabled in sample mode."; return }
            plan = nil
            failure = nil
            let url = request.url
            do {
                let loaded = try await Task.detached(priority:.userInitiated) { try AppRemoval().review(url) }.value
                guard !Task.isCancelled else {return}
                selected = [loaded.app.id]
                plan = loaded
            } catch { failure = error.localizedDescription }
        }
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment:.top,spacing:8) {
            Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).fixedSize(horizontal:false,vertical:true)
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.orange.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
    }

    @ViewBuilder private func review(_ plan: AppRemoval.Plan) -> some View {
        let active = running
        if monitor.sample?.processAvailable != true {
            warning("Waiting for the process list. MacMonitor needs to check for running helpers.")
        } else if !active.isEmpty {
            warning("Save your work and quit these processes first. Refresh the file list after quitting.")
            ForEach(active) { target in
                HStack {
                    Text(target.label).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    StopMenu(target:target,monitor:monitor)
                }
            }
        }
        if let notice = monitor.stopNotice, plan.isInUse(notice.target.member.path,selected:selected) {
            StopFeedback(monitor:monitor)
        }
        if !plan.hints.isEmpty {
            warning("Check the developer’s uninstaller first. Removing the app here can leave services or extensions registered.")
            hints(plan)
        }
        ForEach(plan.notes,id:\.self) { warning($0) }
        if let bundle = plan.items.first { row(bundle) }
        if !plan.app.identifier.isEmpty {
            Text(plan.app.identifier).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        Divider()
        let exact = plan.items.filter { $0.match == .identifier || $0.match == .agent }
        if !exact.isEmpty {
            HStack {
                Text("Related files · \(exact.count)").font(.headline)
                Spacer()
                let included = plan.exact.isSubset(of:selected)
                Button(included ? "Deselect related files" : "Select related files") {
                    if included { selected.subtract(plan.exact) } else { selected.formUnion(plan.exact) }
                }.buttonStyle(.link)
            }
            Text("These paths match the signed app ID or launch this app. They can contain saved work, accounts and settings. Review them before selecting.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(exact) { item in row(item) }
        } else {
            Text("No additional verified matches found.").foregroundStyle(.secondary)
        }
        let possible = plan.items.filter { $0.match == .name }
        if !possible.isEmpty {
            Divider()
            Text("Name matches only").font(.headline)
            Text("These folders may be shared. Open each in Finder and select it only if you know it belongs exclusively to this app.").foregroundStyle(.secondary)
            ForEach(possible) { item in row(item) }
        }
        Divider()
        Text("Only checked items will move to Trash. Shared containers, other accounts, Keychain entries, subscriptions and system services are outside this cleanup.")
            .foregroundStyle(.secondary).font(.callout)
    }

    private func row(_ item: AppRemoval.Item) -> some View {
        HStack(alignment:.center,spacing:12) {
            Toggle(item.label,isOn:Binding(get:{selected.contains(item.id)},set:{ checked in
                if checked { selected.insert(item.id) } else { selected.remove(item.id) }
            })).toggleStyle(.checkbox).labelsHidden().disabled(item.match == .bundle)
            VStack(alignment:.leading,spacing:3) {
                Text(item.label).fontWeight(.medium)
                location(item.url)
            }
            Spacer()
            folderButton(item.url)
        }
    }
    @ViewBuilder private func hints(_ plan: AppRemoval.Plan) -> some View {
        ForEach(plan.hints) { hint in
            HStack {
                VStack(alignment:.leading) { Text(hint.message); location(hint.url) }
                Spacer()
                folderButton(hint.url)
            }
        }
    }

    @ViewBuilder private func results(_ report: AppRemoval.Report, plan: AppRemoval.Plan) -> some View {
        if let problem = report.problem { warning(problem) }
        Text("Moved to Trash · \(report.moved.count) of \(selected.count)").font(.headline)
        if !report.moved.isEmpty {
            Text("Keep these items in Trash until you’re sure. To restore one, open Trash in Finder and choose Put Back if available, or move it back to its original path below.")
            HStack {
                if checking {
                    ProgressView().controlSize(.small)
                    Text("Checking original paths…")
                } else {
                    Text(reappeared.isEmpty ? "No moved items seen at the original paths." : "Some paths have reappeared. Review them in Finder.")
                    Spacer()
                    Button("Check again") { check += 1 }
                }
            }.task(id:check) {
                checking = true
                if check == 0 { try? await Task.sleep(nanoseconds:1_500_000_000) }
                guard !Task.isCancelled else {return}
                reappeared = await Task.detached { report.reappeared() }.value
                checking = false
            }
            ForEach(report.moved) { item in
                let back = reappeared.contains(item)
                HStack {
                    Image(systemName:back ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(back ? Color.orange : Color.teal)
                    location(item.url)
                    if back { Spacer(); folderButton(item.url) }
                }
            }
        }
        let kept = plan.items.filter { !report.moved.contains($0) }
        if !kept.isEmpty {
            Divider()
            Text("Left in place · \(kept.count)").font(.headline)
            ForEach(kept) { item in
                HStack { location(item.url); Spacer(); folderButton(item.url) }
            }
        }
        if !plan.hints.isEmpty {
            Text("Review services and extensions with the developer").font(.headline)
            hints(plan)
        }
        ForEach(plan.notes,id:\.self) { Text($0).foregroundStyle(.secondary) }
    }

    private func confirm(_ plan: AppRemoval.Plan) {
        guard !monitor.demo, !working, running.isEmpty, report == nil else {return}
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move \(plan.app.url.lastPathComponent) to Trash?"
        let count = selected.count - 1
        var details = [plan.app.id]
        if count > 0 { details.append("Also move \(count) related \(count == 1 ? "item" : "items"), including any saved data inside the selected folders.") }
        if plan.items.contains(where:{ $0.match == .name && selected.contains($0.id) }) {
            details.append("You selected folders matched by name alone. Other apps could depend on them.")
        }
        details.append("Removing the app may affect other users. MacMonitor will leave everything in Trash for you to review.")
        alert.informativeText = details.joined(separator:"\n\n")
        let cancel = alert.addButton(withTitle:"Cancel")
        let confirm = alert.addButton(withTitle:"Move to Trash")
        confirm.hasDestructiveAction = true
        confirm.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        working = true
        failure = nil
        let choice = selected
        Task { @MainActor in
            defer { working = false }
            do {
                report = try await Task.detached(priority:.userInitiated) {
                    try AppRemoval().remove(plan,selected:choice)
                }.value
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
