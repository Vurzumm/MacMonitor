import AppKit
import SwiftUI
import SystemProbe

struct ProcessTarget: Identifiable {
    let member: Member
    let kind: Kind
    let owner: String
    var id: TaskID { member.id }
    init(_ member:Member, in group:AppGroup) {
        self.member = member
        kind = group.kind
        owner = group.name
    }
    var isMonitor: Bool { id.pid == getpid() }
    func isPresent(in sample: Sample?) -> Bool {
        sample?.groups.contains { group in
            group.members.contains { $0.id == id && $0.path == member.path && $0.uid == member.uid }
        } ?? false
    }
    var label: String { "\(member.name) · PID \(id.pid)" }
    var restriction: String? {
        if id.pid <= 1 {return "This process is essential to macOS."}
        if isMonitor {return "Use Quit MacMonitor to close the monitor and its readers."}
        if getuid() == 0 {return "Run MacMonitor from your regular user account."}
        if let uid = member.uid, uid != getuid() {
            return uid == 0 ? "This process runs as the system administrator." : "This process belongs to another account."
        }
        guard member.uid != nil, id.start != 0, member.path.hasPrefix("/") else {
            return "MacMonitor could not verify the account, executable and process start time."
        }
        return nil
    }
    var extraWarning:String? {
        if member.parent == getpid() {return "MacMonitor started this worker. Stopping it may interrupt monitoring."}
        if kind == .system || member.path.hasPrefix("/System/Library/") {
            return "This is a macOS component. Stopping it may interrupt your desktop session or other apps."
        }
        return nil
    }

    // Never substitute the main app for a helper that matched a PID search.
    static func choices(in group:AppGroup,search:String) -> [ProcessTarget] {
        let needle = search.trimmingCharacters(in:.whitespacesAndNewlines)
        var rows = group.members
        if let pid = Int32(needle),let exact = rows.first(where:{ $0.id.pid == pid }) {
            rows = [exact]
        } else if !needle.isEmpty && !group.name.localizedCaseInsensitiveContains(needle) {
            let matched = rows.filter { $0.name.localizedCaseInsensitiveContains(needle) }
            if !matched.isEmpty {rows = matched}
        }
        return rows.sorted { a,b in
            if a.main != b.main {return a.main}
            return a.id.pid < b.id.pid
        }.map {ProcessTarget($0,in:group)}
    }
    enum Operation:String { case stop = "Quit", force = "Force Quit" }
    enum Failure: LocalizedError {
        case denied(String), changed, failed(Int32)
        var errorDescription: String? {
            switch self {
            case .denied(let reason): return reason
            case .changed: return "This process exited or changed identity. Select a current process."
            case .failed(let code) where code == EPERM || code == EACCES:
                return "macOS denied this request. Activity Monitor may require administrator approval."
            case .failed(let code): return String(cString:strerror(code))
            }
        }
    }
    @MainActor func send(_ action:Operation) throws {
        if let reason = restriction { throw Failure.denied(reason) }
        let gui = action == .stop && member.main && kind == .app ? NSRunningApplication(processIdentifier:id.pid) : nil
        let signal = gui != nil ? 0 : action == .force ? SIGKILL : SIGTERM
        let result = mm_target(id.pid,id.start,member.path,signal)
        if result == ESRCH || result == ESTALE { throw Failure.changed }
        if result != 0 { throw Failure.failed(result) }
        if let gui, !gui.terminate() { throw Failure.denied("The app declined Quit. Check for unsaved work before trying Force Quit.") }
    }

    @MainActor func confirmation(_ action:Operation) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = action == .force || extraWarning != nil ? .critical : .warning
        alert.messageText = "\(action.rawValue) \(member.name)?"
        let impact = action == .force ? "This immediately ends the selected process. Unsaved work can be lost." :
            "This requests a normal exit. A background process may stop without saving."
        let detail = [extraWarning,impact,"Other apps may depend on this process. A supervisor may restart it."].compactMap{$0}.joined(separator:" ")
        alert.informativeText = "\(owner) · PID \(id.pid) · Parent \(member.parent)\n\(member.path)\n\n\(detail)"
        let cancel = alert.addButton(withTitle:"Cancel")
        let confirm = alert.addButton(withTitle:action.rawValue)
        confirm.hasDestructiveAction = true
        confirm.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        return alert
    }
}

struct StopNotice {
    let target:ProcessTarget
    let message:String
    var retry = false
    var denied = false
}

extension Monitor {
    func openActivityMonitor() {
        let url = URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app")
        guard Bundle(url:url)?.bundleIdentifier == "com.apple.ActivityMonitor", NSWorkspace.shared.open(url) else {
            error = "Open Activity Monitor from Applications → Utilities."
            return
        }
    }
    func reviewRestricted(_ target:ProcessTarget) {
        guard !demo, let reason = target.restriction else {return}
        let alert = NSAlert()
        alert.messageText = target.label
        let canReview = target.id.pid > 1
        alert.informativeText = reason + (canReview ?
            "\n\nIn Activity Monitor, choose View → All Processes. Check the name and PID before using Stop. macOS may require an administrator or refuse the request." : "")
        alert.addButton(withTitle:"Close")
        if canReview {alert.addButton(withTitle:"Open Activity Monitor")}
        if alert.runModal() == .alertSecondButtonReturn {openActivityMonitor()}
    }
    func confirmStop(_ target: ProcessTarget, _ action: ProcessTarget.Operation) {
        guard !demo, !stopping.contains(target.id), target.restriction == nil else { return }
        guard target.confirmation(action).runModal() == .alertSecondButtonReturn else { return }
        do {
            try target.send(action)
            stopping.insert(target.id)
            stopNotice = StopNotice(target:target,message:"Checking whether the process exited…")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds:1_500_000_000)
                guard let self else { return }
                let tasks = await Task.detached { Probe.tasks() }.value
                self.stopping.remove(target.id)
                guard self.stopNotice?.target.id == target.id else {return}
                self.stopNotice = target.result(after:action,tasks:tasks)
            }
        } catch ProcessTarget.Failure.failed(let code) where code == EACCES || code == EPERM {
            stopNotice = StopNotice(target:target,message:ProcessTarget.Failure.failed(code).localizedDescription,denied:true)
        } catch { stopNotice = StopNotice(target:target,message:error.localizedDescription) }
    }
}

extension ProcessTarget {
    func result(after action:Operation,tasks:[RawTask]?) -> StopNotice {
        guard let tasks else {return StopNotice(target:self,message:"Request sent. Exit could not be verified.")}
        if tasks.contains(where:{ $0.id == id }) {
            return StopNotice(target:self,message:"Still running. Check for a save prompt or other unsaved work.",retry:action == .stop)
        }
        let other = tasks.contains { $0.path == member.path && $0.uid == member.uid && $0.id.start > id.start }
        return StopNotice(target:self,message:other ? "Exited. A newer instance is running." : "Process exited.")
    }
}

struct StopFeedback:View {
    @ObservedObject var monitor:Monitor
    var body:some View {
        if let notice = monitor.stopNotice, monitor.investigation == nil || monitor.investigation?.id == notice.target.id {
            HStack {
                Image(systemName:"info.circle").foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:2) {
                    Text(notice.target.label).fontWeight(.medium).lineLimit(1)
                    Text(notice.message).foregroundStyle(.secondary).lineLimit(3).help(notice.message)
                }.frame(minWidth:295,alignment:.leading)
                Spacer()
                if notice.retry && notice.target.isPresent(in:monitor.sample) {
                    Button("Force Quit…",role:.destructive) {monitor.confirmStop(notice.target,.force)}
                }
                if notice.denied {Button("Activity Monitor…") {monitor.openActivityMonitor()}}
                Button {monitor.stopNotice = nil} label: {Image(systemName:"xmark")}
                    .buttonStyle(.plain).accessibilityLabel("Dismiss process update")
            }.padding(10).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
                .padding(.horizontal,20).padding(.bottom,10)
        }
    }
}

struct StopActions: View {
    let targets:[ProcessTarget]
    let monitor:Monitor
    @ViewBuilder private func actions(_ target:ProcessTarget) -> some View {
        if target.isMonitor {
            Button("Quit MacMonitor") {NSApp.terminate(nil)}
        } else if let reason = target.restriction {
            Text(reason)
            Button(target.id.pid <= 1 ? "Why is this protected?" : "Review in Activity Monitor…") {monitor.reviewRestricted(target)}
        } else {
            Button("Quit…") { monitor.confirmStop(target,.stop) }
                .disabled(monitor.stopping.contains(target.id))
            Button("Force Quit…",role:.destructive) { monitor.confirmStop(target,.force) }
                .disabled(monitor.stopping.contains(target.id))
        }
        Divider()
        Button("Copy PID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(target.id.pid),forType:.string)
        }
    }
    var body: some View {
        if targets.count == 1,let target = targets.first {
            Text(target.label)
            actions(target)
        } else {
            Text("Choose one process")
            ForEach(targets) { target in
                Menu(target.label + (target.member.main ? " · Main" : "")) {actions(target)}
            }
        }
    }
}

struct StopMenu: View {
    let targets:[ProcessTarget]
    @ObservedObject var monitor:Monitor
    init(target:ProcessTarget,monitor:Monitor) {self.init(targets:[target],monitor:monitor)}
    init(targets:[ProcessTarget],monitor:Monitor) {self.targets = targets;self.monitor = monitor}
    var body: some View {
        Menu { StopActions(targets:targets,monitor:monitor) } label: {
            Label("Stop",systemImage:targets.count == 1 && targets.first?.restriction != nil ? "lock" : "stop.circle")
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton).frame(width:74)
        .disabled(monitor.demo || targets.isEmpty)
        .help(targets.count == 1 ? targets[0].restriction ?? "Quit or force quit " + targets[0].label : "Choose a process to stop")
    }
}
