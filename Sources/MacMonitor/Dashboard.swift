import SwiftUI

private let blue = Color(red:0.10,green:0.45,blue:0.93)
private let line = Color(nsColor:.separatorColor).opacity(0.65)
private let surface = Color(nsColor:.controlBackgroundColor)

struct Dashboard: View {
    @ObservedObject var monitor: Monitor
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:196)
            Divider()
            VStack(alignment:.leading,spacing:0) {
                header
                if monitor.investigation == nil && monitor.removal == nil && !monitor.showLeftovers {StopFeedback(monitor:monitor)}
                if let issue = monitor.storageError {
                    Label(issue,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal,22).padding(.bottom,10)
                }
                if let sample = monitor.sample, !sample.processAvailable {
                    Label("Process details are unavailable. Check that MacMonitor is running as a standard desktop app.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange).padding(.horizontal,22).padding(.bottom,10)
                }
                if let notice = monitor.latest, monitor.page != .history {
                    HStack {
                        Image(systemName:notice.category.symbol).foregroundStyle(.orange)
                        Text(notice.subject + " · " + notice.title).lineLimit(1)
                        Spacer()
                        Button("Review") { monitor.page = .history }.buttonStyle(.link)
                        Button { monitor.latest = nil } label: { Image(systemName:"xmark") }.buttonStyle(.plain).accessibilityLabel("Dismiss alert")
                    }.padding(10).background(Color.orange.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                        .padding(.horizontal,22).padding(.bottom,10)
                }
                switch monitor.page {
                case .processes: Processes(monitor:monitor)
                case .screen: ScreenActivity(monitor:monitor)
                case .uploads: UploadView()
                case .checks: Checks(monitor:monitor)
                case .history: History(monitor:monitor)
                case .uninstaller: Uninstaller(monitor:monitor)
                case .settings: Preferences(monitor:monitor)
                case .watched: Watchlist(monitor:monitor)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(surface)
        }.frame(minWidth:890,minHeight:575).ignoresSafeArea()
        .sheet(item:$monitor.investigation) { target in
            InvestigationView(monitor:monitor,target:target)
        }
        .sheet(item:$monitor.removal) { request in
            RemovalSheet(monitor:monitor,request:request)
        }
        .sheet(isPresented:$monitor.showLeftovers) {
            LeftoverReview(monitor:monitor)
        }
        .alert("MacMonitor",isPresented: Binding(get:{ monitor.error != nil },set:{ if !$0 { monitor.error = nil } })) {
            Button("OK") { monitor.error = nil }
        } message: { Text(monitor.error ?? "") }
    }
    var sidebar: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:9) {
                Image(systemName:"shield.lefthalf.filled").font(.title).foregroundStyle(.white).frame(width:34,height:34)
                    .background(LinearGradient(colors:[.cyan,blue],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:10))
                Text("MacMonitor").font(.system(size:17,weight:.bold))
            }.padding(.horizontal,8).padding(.bottom,16).padding(.top,45)
            Text("WORKSPACE").font(.system(size:10,weight:.semibold)).tracking(0.9).foregroundStyle(.secondary).padding(.horizontal,10).padding(.bottom,4)
            ForEach(Page.allCases,id:\.self) { page in
                if page == .settings { Spacer() }
                Button { monitor.page = page } label: {
                    HStack(spacing:10) {
                        Image(systemName:page.icon).font(.system(size:15,weight:.medium)).frame(width:19).foregroundStyle(blue)
                        Text(page.rawValue).font(.system(size:13,weight:monitor.page == page ? .semibold : .regular))
                        Spacer()
                        if page == .history && monitor.unread > 0 {
                            Text(String(monitor.unread)).font(.caption.bold()).padding(.horizontal,6).padding(.vertical,2).background(blue,in:Capsule()).foregroundStyle(.white)
                        }
                    }.padding(.horizontal,10).frame(height:35)
                        .background(monitor.page == page ? blue.opacity(0.14) : Color.clear,in:RoundedRectangle(cornerRadius:8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider().padding(.vertical,8)
            HStack {
                Circle().fill(monitor.sample?.processAvailable == true ? Color.green : Color.orange).frame(width:7,height:7)
                Text(monitor.demo ? "Sample data" : (monitor.sample == nil ? "Starting…" : (monitor.sample!.processAvailable ? "Monitoring" : "Limited visibility"))).font(.callout.weight(.medium))
                Spacer()
                if let t = monitor.sample?.time { Text(t,style:.time).font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal,8)
            Text("On this Mac · 7-day history").font(.caption).foregroundStyle(.secondary).padding(.leading,8).padding(.bottom,17)
        }.padding(.horizontal,12).background(.regularMaterial)
    }
    var header: some View {
        HStack {
            Text(monitor.page.rawValue).font(.system(size:25,weight:.bold))
            if monitor.page == .processes, let sample = monitor.sample {
                Text("\(sample.total) running").foregroundStyle(.secondary).font(.callout).padding(.top,5)
            }
            Spacer()
            if monitor.page == .processes && monitor.bundled && monitor.notifications == .notDetermined {
                Button { monitor.allowNotifications() } label: {
                    Label("Enable notifications",systemImage:"bell")
                }.help("Allow private banners for new events")
            }
            if monitor.page == .processes {
                SearchField(value:$monitor.query,hint:"Find an app or process").frame(maxWidth:256)
            }
            if monitor.page == .watched {
                Button { monitor.chooseApp() } label: { Label("Add app",systemImage:"plus") }.buttonStyle(.borderedProminent).disabled(monitor.demo)
            }
        }.padding(.horizontal,22).padding(.top,38).padding(.bottom,17)
    }
}

private struct SearchField: View {
    @Binding var value: String
    let hint: String
    var body: some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(hint,text:$value).textFieldStyle(.plain)
            if !value.isEmpty { Button { value = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }.padding(.horizontal,10).frame(height:30).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
    }
}

private struct Status: View {
    var icon:String
    var label:String
    var value:String
    var tint:Color
    var body: some View {
        HStack(spacing:9) {
            Image(systemName:icon).font(.system(size:16,weight:.medium)).foregroundStyle(tint)
                .frame(width:32,height:32).background(tint.opacity(0.11),in:RoundedRectangle(cornerRadius:9))
            VStack(alignment:.leading,spacing:3) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.system(size:12,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength:0)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct Processes: View {
    @ObservedObject var monitor: Monitor
    @State private var sort = "Priority"
    let modes = ["All","Needs review","macOS"]
    var body: some View {
        if let s = monitor.sample {
            let audio = s.groups.filter { !$0.input.isEmpty }.count
            let review = Set(s.groups.filter(monitor.needsReview).map(\.id))
            HStack(spacing:16) {
                Status(icon:"video",label:"Camera",value:s.camera == nil ? "Unavailable" : s.camera == true ? "In use" : "No use seen",tint:s.camera == true ? .orange : .teal)
                Status(icon:"waveform",label:"Audio input",value:!s.audioAvailable ? "Unavailable" : s.unknownInput ? "Unknown source" : audio == 0 ? "No use seen" : "\(audio) active",tint:audio > 0 || s.unknownInput ? .orange : .teal)
                Button { monitor.page = .screen } label: {
                    Status(icon:"rectangle.dashed.badge.record",label:"Screen capture",value:monitor.screenEnabled ? s.capture.summary : "Check activity ↗",tint:s.capture.active ? .orange : blue)
                }.buttonStyle(.plain).help("Review screen sharing and recording")
                Status(icon:"memorychip",label:"Memory pressure",value:!s.pressureAvailable ? "Unavailable" : s.pressure ? "Elevated" : "Normal",tint:s.pressure ? .orange : .teal)
            }.padding(14).background(Color.primary.opacity(0.032),in:RoundedRectangle(cornerRadius:13))
                .overlay(RoundedRectangle(cornerRadius:13).stroke(line,lineWidth:0.6)).padding(.horizontal,22)
            HStack {
                Picker("Show",selection:$monitor.listMode) {
                    ForEach(modes,id:\.self) { opt in Text(opt == "Needs review" ? "\(opt) · \(review.count)" : opt).tag(opt) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Picker("Sort by",selection:$sort) {
                    ForEach(["Priority","Name","CPU","Memory"],id:\.self) { Text($0) }
                }.fixedSize()
            }.padding(.horizontal,22).padding(.vertical,15)
            HStack(spacing:10) {
                Text("App or process").frame(maxWidth:.infinity,alignment:.leading)
                Text("Activity").frame(width:140,alignment:.leading)
                Text("CPU").frame(width:65,alignment:.trailing).help("100% is one processor core")
                Text("Memory").frame(width:90,alignment:.trailing)
                Color.clear.frame(width:24,height:1)
                Text("Actions").frame(width:74,alignment:.leading)
            }.font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,22).padding(.bottom,9)
            Divider()
            let list = filtered(s,review)
            if list.isEmpty {
                ContentUnavailableView(monitor.query.isEmpty ? "No matching activity" : "No results",systemImage:"magnifyingglass",description:Text("Choose All or change your search."))
            } else {
                ScrollView {
                    LazyVStack(spacing:0,pinnedViews:.sectionHeaders) {
                        ForEach([Kind.app,.system,.other],id:\.self) { kind in
                            let groups = list.filter { $0.kind == kind }
                            if !groups.isEmpty {
                                Section {
                                    ForEach(groups) { group in
                                        VStack(spacing:0) {
                                            ProcessRow(monitor:monitor,group:group,pressure:s.pressure)
                                            Divider().padding(.leading,22)
                                        }
                                    }
                                } header: {
                                    HStack {
                                        Text(kind.rawValue).font(.system(size:12,weight:.semibold))
                                        Text("\(groups.count)").font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                    }.padding(.horizontal,22).frame(height:29).background(Color(nsColor:.windowBackgroundColor))
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("Right-click a row for stop options")
                Spacer()
                Text("100% CPU = 1 core   ·   — unavailable   ·   * partial")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,22).frame(height:31)
        } else { ProgressView("Reading processes…").frame(maxWidth:.infinity,maxHeight:.infinity) }
    }
    func filtered(_ s: Sample,_ review:Set<String>) -> [AppGroup] {
        let needle = monitor.query.trimmingCharacters(in:.whitespacesAndNewlines)
        return s.groups.filter { g in
            if monitor.listMode == "macOS" && g.kind != .system { return false }
            if monitor.listMode == "Needs review" && !review.contains(g.id) { return false }
            return needle.isEmpty || g.name.localizedCaseInsensitiveContains(needle) ||
                g.descriptor.localizedCaseInsensitiveContains(needle) || g.members.contains { $0.name.localizedCaseInsensitiveContains(needle) || String($0.id.pid) == needle }
        }.sorted { a,b in
            if sort == "CPU" && a.cpu != b.cpu { return (a.cpu ?? -1) > (b.cpu ?? -1) }
            if sort == "Memory" && a.memory != b.memory { return (a.memory ?? 0) > (b.memory ?? 0) }
            if sort == "Priority" && review.contains(a.id) != review.contains(b.id) { return review.contains(a.id) }
            let cmp = a.name.localizedStandardCompare(b.name)
            return cmp == .orderedSame ? a.id < b.id : cmp == .orderedAscending
        }
    }
}

private struct AppIcon: View {
    var group:AppGroup
    var body: some View {
        if group.kind == .app && group.id.hasPrefix("/") && Reader.canInspectFile(group.id) {
            Image(nsImage:NSWorkspace.shared.icon(forFile:group.id)).resizable().frame(width:30,height:30)
        } else {
            let system = group.kind == .system
            Image(systemName:system ? "gearshape.2.fill" : group.kind == .app ? "app.fill" : "terminal")
                .font(.system(size:16)).foregroundStyle(system ? blue : .secondary)
                .frame(width:29,height:29).background((system ? blue : Color.gray).opacity(0.1),in:RoundedRectangle(cornerRadius:8))
        }
    }
}

private struct ProcessRow: View {
    @ObservedObject var monitor: Monitor
    let group: AppGroup
    let pressure: Bool
    var expanded: Bool { monitor.expanded.contains(group.id) }
    var state: (String,Color) {
        if group.hasFrames { return ("Screen frames seen",.orange) }
        if !group.screens.isEmpty && group.input.isEmpty { return ("Stream suspended",.secondary) }
        if !group.input.isEmpty { return (group.input.contains(.microphone) ? "Microphone in use" : "Audio input active",.pink) }
        if monitor.warnings.contains(group.id) { return ("High background use",.orange) }
        if group.warning(watches:monitor.watches) != nil { return ("Check identity",.orange) }
        if group.backgroundConcern != nil { return ("Review access",.orange) }
        if group.highUsage(pressure:pressure) { return ("High resource use",.orange) }
        if group.kind == .system { return ("Part of macOS",.secondary) }
        if group.front { return ("Foreground",.teal) }
        if group.helperOnly { return ("Helper running",.secondary) }
        return ("Background",.secondary)
    }
    var body: some View {
        let targets = ProcessTarget.choices(in:group,search:monitor.query)
        HStack(spacing:10) {
            Button {
                if expanded { monitor.expanded.remove(group.id) } else { monitor.expanded.insert(group.id) }
            } label: {
                HStack(spacing:10) {
                    HStack(spacing:9) {
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.bold)).rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(.secondary).frame(width:10)
                        AppIcon(group:group)
                        VStack(alignment:.leading,spacing:2) {
                            HStack(spacing:5) {
                                Text(group.name).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                                if group.members.count>1 { Text("\(group.members.count)").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(group.descriptor).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    HStack(spacing:6) {
                        Circle().fill(state.1).frame(width:6,height:6)
                        Text(state.0).font(.system(size:12,weight:.medium)).lineLimit(1)
                    }.frame(width:140,alignment:.leading).foregroundStyle(state.1)
                    Text(group.cpu.map { $0.percent + (group.partial ? "*" : "") } ?? "—").frame(width:65,alignment:.trailing)
                    Text(group.memory.map { $0.sizeText + (group.partial ? "*" : "") } ?? "—").frame(width:90,alignment:.trailing)
                }.monospacedDigit().frame(height:51).contentShape(Rectangle())
            }.buttonStyle(.plain).help(group.name + " · " + group.descriptor)
            if group.kind == .app {
                let starred = monitor.isWatched(group)
                Button { monitor.toggle(group) } label: {
                    Image(systemName:starred ? "star.fill" : "star").foregroundStyle(starred ? Color.orange : Color.secondary).frame(width:24,height:30)
                }.buttonStyle(.plain).help(starred ? "Remove from watchlist" : "Watch launches").accessibilityLabel(starred ? "Remove from watchlist" : "Watch launches")
            } else { Color.clear.frame(width:24,height:1) }
            StopMenu(targets:targets,monitor:monitor)
        }.padding(.horizontal,22).background(expanded ? blue.opacity(0.09) : Color.clear)
            .contextMenu {
                if !monitor.demo {
                    StopActions(targets:targets,monitor:monitor)
                    if group.kind == .app && AppRemoval.canReview(group.id) {
                        Divider()
                        ReviewRemovalButton(monitor:monitor,path:group.id)
                    }
                }
            }
        if expanded {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Text(group.checking ? "Checking publisher…" : group.signer.label).fontWeight(.medium)
                    if !group.signer.identifier.isEmpty { Text(group.signer.identifier).lineLimit(1).foregroundStyle(.secondary).textSelection(.enabled) }
                    Spacer()
                    Button("Review permissions") { monitor.page = .checks }.buttonStyle(.link)
                    if !monitor.demo && group.kind == .app && AppRemoval.canReview(group.id) {
                        ReviewRemovalButton(monitor:monitor,path:group.id)
                    }
                }
                HStack(spacing:16) {
                    Label(group.identityLevel(monitor.watches),systemImage:"signature")
                    Label(group.privacyLevel,systemImage:"hand.raised")
                }.fontWeight(.medium)
                if let warning = group.warning(watches:monitor.watches) { Label(warning,systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
                if let capability = group.capability { Text(capability + " Features alone cannot establish capture.") }
                ForEach(group.screens,id:\.pid) { report in
                    Label("\(report.name) · \(report.state.rawValue) · \(report.last.formatted(date:.omitted,time:.standard))",systemImage:"display")
                    Button("View screen activity") { monitor.page = .screen }.buttonStyle(.link)
                }
                if group.kind == .other && !group.checking { Text("We couldn’t verify an owning app. A process name alone is not evidence of harm.") }
                if group.kind == .system { Text(Guide.system[group.name] ?? "A macOS component. This service may be shared by several apps.") }
                if group.kind == .app && group.members.contains(where:{ !$0.main }) {
                    Text("Linked by app package and signing identity. Helpers can keep running after the main window closes.")
                }
                if group.input.contains(.input) { Text("Active audio input may be a virtual device. This does not establish that a recording was saved.") }
                ForEach(group.members.sorted { $0.id.pid < $1.id.pid }) { member in
                    let target = ProcessTarget(member,in:group)
                    Divider()
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text(member.name).fontWeight(.medium).textSelection(.enabled)
                            Text("PID \(member.id.pid)  ·  Parent \(member.parent)" + (member.main ? "" : "  ·  Helper") + (member.audio.map { "  ·  " + $0.rawValue } ?? "")).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(member.cpu?.percent ?? "—").monospacedDigit()
                        Text(member.memory?.sizeText ?? "—").monospacedDigit().frame(width:92,alignment:.trailing)
                        InspectButton(monitor:monitor,target:target)
                        StopMenu(target:target,monitor:monitor)
                    }
                    .contentShape(Rectangle())
                    .contextMenu {
                        if !monitor.demo {StopActions(targets:[target],monitor:monitor)}
                    }
                    if !member.path.isEmpty { Text(member.path).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
                }
            }.font(.system(size:12)).padding(.vertical,13).padding(.leading,45).padding(.trailing,24).background(blue.opacity(0.035))
        }
    }
}

struct Panel<Content:View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment:.leading,spacing:10) { content }
            .frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(Color.primary.opacity(0.026),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(line,lineWidth:0.6))
    }
}
private struct ScreenActivity: View {
    @ObservedObject var monitor: Monitor
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                let capture = monitor.sample?.capture ?? CaptureSnapshot()
                let groups = monitor.sample?.groups ?? []
                let candidates = groups.filter { !$0.screens.isEmpty || $0.isAssistant || monitor.isWatched($0) }.sorted { a,b in
                    if a.hasFrames != b.hasFrames { return a.hasFrames }
                    if a.screens.isEmpty != b.screens.isEmpty { return !a.screens.isEmpty }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                Panel {
                    HStack {
                        Label("ScreenCaptureKit signals",systemImage:"display").font(.headline)
                        Text("Experimental").foregroundStyle(.secondary).font(.caption)
                        Spacer()
                        Toggle("Observe",isOn:Binding(get:{monitor.screenEnabled},set:{monitor.setScreen($0,persist:true)}))
                            .toggleStyle(.switch).disabled(monitor.demo)
                    }
                    Text("Checks local macOS diagnostics for new screen streams and frame counts. No screenshots or audio are collected. Alerts appear in Activity.").fixedSize(horizontal:false,vertical:true)
                    if monitor.screenEnabled {
                        HStack {
                            Circle().fill(capture.active || capture.status == "Unavailable" ? Color.orange : blue).frame(width:8,height:8)
                            Text(capture.status == "Off" ? "Starting…" : capture.status == "Listening" ? "Listening · \(capture.summary)" : capture.status).fontWeight(.semibold)
                            Spacer()
                            if let t = monitor.sample?.time { Text(t.formatted(date:.omitted,time:.standard)).monospacedDigit() }
                        }
                        if capture.status == "Unavailable" {
                            Text("macOS diagnostics could not be opened. Use the sharing menu or toggle Observe to retry.").foregroundStyle(.orange)
                        }
                        if capture.unknown {
                            Text("A system report showed screen frames without a reliable process match. Check the macOS sharing menu.").foregroundStyle(.orange)
                        }
                    }
                }
                Text("Capture sources, AI tools and watched apps").font(.headline)
                if candidates.isEmpty {
                    Text("No matching apps in the current process list. Add apps in Watchlist.").foregroundStyle(.secondary)
                }
                ForEach(candidates) { group in
                    Panel {
                        HStack(spacing:12) {
                            AppIcon(group:group)
                            VStack(alignment:.leading,spacing:3) {
                                Text(group.name).font(.headline)
                                Text(group.descriptor).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(!monitor.screenEnabled || capture.status != "Listening" ? "Unchecked" :
                                group.hasFrames ? "Likely source" : group.screens.isEmpty ? "No attributed frames" : "Stream suspended")
                                .fontWeight(.medium).foregroundStyle(group.hasFrames ? Color.orange : .secondary)
                            if group.screens.isEmpty, let member = group.primary ?? group.members.first {
                                InspectButton(monitor:monitor,target:ProcessTarget(member,in:group))
                            }
                            Button("Processes") { monitor.show(group) }
                        }
                        ForEach(group.screens,id:\.pid) { report in
                            Divider()
                            HStack {
                                Text("\(report.name)   ·   PID \(report.pid)").fontWeight(.medium)
                                Spacer()
                                Text(report.last.formatted(date:.omitted,time:.standard)).monospacedDigit()
                                if let member = group.members.first(where:{ $0.id.pid == report.pid }) {
                                    InspectButton(monitor:monitor,target:ProcessTarget(member,in:group))
                                    StopMenu(target:ProcessTarget(member,in:group),monitor:monitor)
                                }
                            }
                            if report.state == .suspended {
                                Text("The stream reported a pause. New frames are unconfirmed.").foregroundStyle(.secondary)
                            } else if report.afterClosing {
                                Text(group.visibility == .exited ? "Frames were reported after the main app exited." :
                                     "Frames were reported while the app had no visible window.").foregroundStyle(.orange)
                            } else {
                                Text("The process requested screen output and macOS reported recent frames for a matching stream.").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Panel {
                    Text("How to interpret these results").font(.headline)
                    Text("Start observing before a screen share. Matching is approximate and relies on macOS log formats. Older streams, one-off screenshots, accessibility reads and missing events can go undetected. No signal is not an all-clear.")
                    Text("A frame count cannot tell which content was seen, saved or sent. Hiding or minimizing a window may look like closing it. Verify any unexpected stream in the macOS sharing menu.").foregroundStyle(.secondary)
                    HStack(spacing:14) {
                        Button("Privacy checks") { monitor.page = .checks }
                        Button("Review history") { monitor.page = .history }
                    }
                }
            }.padding(.horizontal,22).padding(.bottom,24)
        }
    }
}

private struct Permission: Identifiable {
    let name:String
    let icon:String
    let anchor:String
    let detail:String
    var id:String { name }
    static let list = [
        Permission(name:"Screen Recording",icon:"rectangle.dashed.badge.record",anchor:"ScreenCapture",detail:"Check the macOS sharing menu for active streams and stop sharing there. Review Screen & System Audio Recording in Settings. Permission alone cannot confirm recording. Single screenshots and background reads can go undetected."),
        Permission(name:"Camera",icon:"video",anchor:"Camera",detail:"Check the camera indicator and open Control Center for possible app details. This monitor reads device activity and cannot identify the camera user."),
        Permission(name:"Microphone",icon:"mic",anchor:"Microphone",detail:"Review audio input users in Processes. Some sources are virtual devices or helpers. Input activity does not prove that someone saved audio."),
        Permission(name:"Input Monitoring",icon:"keyboard",anchor:"ListenEvent",detail:"Review apps that can observe keyboard, mouse or trackpad input. Check unfamiliar tools even if they have no visible window."),
        Permission(name:"Accessibility",icon:"accessibility",anchor:"Accessibility",detail:"Check which apps can read interface elements or control your Mac. Review System & App Protection Override too if your version shows it."),
        Permission(name:"Automation",icon:"gearshape.2",anchor:"Automation",detail:"Expand each entry to see which other apps it can control. Check especially for unexpected access to browsers and messaging apps."),
        Permission(name:"Full Disk Access",icon:"internaldrive",anchor:"AllFiles",detail:"Review broad or folder-specific access to protected data. MacMonitor does not need Full Disk Access."),
        Permission(name:"Remote Desktop",icon:"display.2",anchor:"RemoteDesktop",detail:"Review remote viewing and control tools. Also check General → Sharing for Screen Sharing and Remote Management. No live remote session detector is enabled.")
    ]
}
private struct Checks: View {
    @ObservedObject var monitor:Monitor
    func status(_ p: Permission) -> String {
        guard let s = monitor.sample else { return "Checking…" }
        if p.anchor == "ScreenCapture" && monitor.screenEnabled { return s.capture.summary }
        if p.anchor == "Camera" { return s.camera == nil ? "Unavailable" : s.camera == true ? "In use · Unknown app" : "No use seen" }
        if p.anchor == "Microphone" {
            if !s.audioAvailable { return "Unavailable" }
            if s.groups.contains(where:{ $0.input.contains(.microphone) }) { return "Microphone in use" }
            return s.unknownInput || s.groups.contains(where:{ !$0.input.isEmpty }) ? "Audio input active" : "No input seen"
        }
        return "Manual review"
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("Check which apps have permission in System Settings → Privacy & Security. A setting shows access, not proof of use. If a link opens the main list, choose the named permission.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                ForEach(Permission.list) { p in
                    Panel {
                        HStack {
                            Image(systemName:p.icon).foregroundStyle(blue).frame(width:22)
                            Text(p.name).font(.headline)
                            Text(status(p)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Settings") { monitor.openSettings("com.apple.preference.security?Privacy_" + p.anchor) }
                        }
                        Text(p.detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.padding(.horizontal,22).padding(.bottom,24)
        }
    }
}
private struct Watchlist: View {
    @ObservedObject var monitor:Monitor
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("Get a launch alert when an observed app starts. Apps already running at startup are listed quietly. Stars in Processes also add or remove apps.").foregroundStyle(.secondary)
                if monitor.watches.isEmpty {
                    ContentUnavailableView("No watched apps",systemImage:"star",description:Text("Choose Add app to watch an installed app, even if it’s closed."))
                }
                ForEach(monitor.watches) { w in
                    let current = monitor.sample?.groups.first(where:{ w.matches($0) })
                    Panel {
                        HStack {
                            Image(systemName:"star.fill").foregroundStyle(.orange)
                            Text(w.name).font(.headline)
                            Spacer()
                            if let g = current {
                                Button(g.helperOnly ? "Show helper" : "Show running app") { monitor.show(g) }
                            } else { Text("Not observed").foregroundStyle(.secondary) }
                            Button("Remove") { monitor.remove(w) }
                        }
                        Text(w.path).textSelection(.enabled).foregroundStyle(.secondary)
                        Text(w.stamp == nil ? "Matched by location only" : "Matched by location or signed identity").font(.caption)
                    }
                }
            }.padding(.horizontal,22).padding(.bottom,22)
        }
    }
}

private struct History: View {
    @ObservedObject var monitor:Monitor
    @State private var text = ""
    @State private var clearing = false
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                SearchField(value:$text,hint:"Search app, event or date")
                Button("Mark all read") { monitor.readAll() }.disabled(monitor.unread == 0)
                Button("Clear…") { clearing = true }.disabled(monitor.events.isEmpty && !monitor.hasUnreadableHistory)
            }.padding(.horizontal,22)
            Text("Stored on this Mac for seven days. Times reflect observed activity.").font(.callout).foregroundStyle(.secondary).padding(.horizontal,22)
            if monitor.hasUnreadableHistory {
                Label("Some saved activity couldn’t be read. The original file is kept for up to seven days. Clear removes it now.",systemImage:"exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).padding(.horizontal,22)
            }
            let items = monitor.events.filter { e in
                text.isEmpty || [e.subject,e.title,e.detail,e.category.rawValue,e.time.formatted(),e.time.formatted(.iso8601)].contains { $0.localizedCaseInsensitiveContains(text) }
            }
            let live = Dictionary(grouping:(monitor.sample?.groups ?? []).filter { $0.kind == .app && $0.signer.trusted },
                                  by:{ $0.signer.stamp })
            if items.isEmpty {
                ContentUnavailableView(text.isEmpty ? "No activity yet" : "No matches",systemImage:"clock",description:Text("Watchlist launches, privacy events and performance warnings appear here."))
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(items) { e in
                            HStack(alignment:.top,spacing:12) {
                                Image(systemName:e.category.symbol).foregroundStyle(e.category == .privacy ? .pink : blue).frame(width:26)
                                VStack(alignment:.leading,spacing:5) {
                                    HStack {
                                        Text(e.subject).font(.headline).lineLimit(1)
                                        if e.unread { Circle().fill(blue).frame(width:6,height:6) }
                                        Spacer()
                                        Text(e.time.formatted(date:.abbreviated,time:.standard)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(e.title).fontWeight(.medium)
                                    Text(e.detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                    if let end = e.end {
                                        let label = e.category == .coverage ? "Resumed" : "Last observed"
                                        Text("\(label) \(end.formatted()) · \(Int(end.timeIntervalSince(e.time))) s").font(.caption).foregroundStyle(.secondary)
                                    }
                                    HStack(spacing:14) {
                                        if let stamp = e.signedApp, let matches = live[stamp], matches.count == 1, let g = matches.first {
                                            Button("Show current process") { monitor.show(g) }.buttonStyle(.link)
                                        }
                                    if e.category != .load && e.category != .coverage {
                                            Button("Privacy checks") { monitor.page = .checks }.buttonStyle(.link)
                                        }
                                    }
                                }
                            }.padding(.vertical,14)
                            Divider()
                        }
                    }.padding(.horizontal,22)
                }
            }
        }.confirmationDialog("Clear the local activity history?",isPresented:$clearing,titleVisibility:.visible) {
            Button("Clear history",role:.destructive) { monitor.clear() }
        } message:{ Text("This removes events from MacMonitor. Your watchlist stays. First-use alerts can appear again.") }
    }
}

private struct Preferences: View {
    @ObservedObject var monitor:Monitor
    @AppStorage("banners") var banners = true
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Panel {
                    Toggle("Open MacMonitor at login",isOn:Binding(get:{monitor.login},set:monitor.setLogin)).disabled(!monitor.bundled)
                    Text("Closing the window keeps monitoring active in the menu bar. Quit MacMonitor to stop. Activity during gaps or sleep can be missed.").foregroundStyle(.secondary)
                    if monitor.loginNeedsApproval { Button("Open Login Items") { monitor.openSettings("com.apple.LoginItems-Settings.extension") } }
                }
                Panel {
                    if monitor.notifications == .authorized {
                        Toggle("Show notification banners",isOn:$banners)
                    } else {
                        HStack {
                            Text("Notifications").font(.headline)
                            Spacer()
                            Button(monitor.notifications == .denied ? "Open notification settings" : "Enable notifications") { monitor.allowNotifications() }.disabled(!monitor.bundled)
                        }
                    }
                    Text("Banners keep app names private. Details stay in Activity even if Focus silences alerts. The menu bar shield shows unread events.").foregroundStyle(.secondary)
                }
                Panel {
                    Text("How alerts work").font(.headline)
                    Text("Privacy alerts are immediate on detection. A new session, a continuing session after a window disappears, or a new concern can trigger a warning. Hiding or minimizing a window may look like closing it.")
                    Text("Performance warnings require 60 seconds of continuous high usage after the last visible window disappears or the main app exits. The thresholds are 80% of one CPU core or at least 1 GB while memory pressure is elevated.")
                    Text("A first-use check looks back seven days. Unavailable measurements are never treated as zero. The monitor samples about every two seconds, so short events may be missed.").foregroundStyle(.secondary)
                }
                Panel {
                    Text("Local privacy").font(.headline)
                    Text("MacMonitor checks device and process metadata. It does not record conversations, screen content or typing. App identity and risk hints are local and cannot certify software as safe.").foregroundStyle(.secondary)
                    Button("Review activity") { monitor.page = .history }
                }
            }.padding(.horizontal,22).padding(.bottom,24)
        }
    }
}
