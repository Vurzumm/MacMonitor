import AppKit
import Darwin

struct LeftoverGroup: Identifiable {
    let id: String
    var title: String
    var identifier: String?
    var items = [AppRemoval.Item]()
    var reviewOnly = [AppRemoval.Hint]()
    var formerPaths = Set<String>()
    var commands = Set<String>()
    var runningAtScan = 0
    var assessment: LeftoverAdvice?
    var advice: LeftoverAdvice { assessment ?? LeftoverOwners().advise(self) }

    var single: Bool {
        formerPaths.isEmpty && commands.isEmpty && runningAtScan == 0 && items.count == 1
    }
    var reason: String {
        if !formerPaths.isEmpty {
            return "An old app path is missing or in Trash. Check whether the app moved or was reinstalled elsewhere."
        }
        if !commands.isEmpty || runningAtScan > 0 {
            return "No installed app matched this background job or support folder. The executable may be an independent tool."
        }
        return "No installed app matched this identifier. A plug-in, shared service or app on another drive may still use these files."
    }
    func matches(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        return commands.contains(path) || formerPaths.contains { path.hasPrefix($0 + "/") } ||
            items.contains { $0.stamp.directory && path.hasPrefix($0.id + "/") }
    }
    func active(in sample: Sample?) -> [ProcessTarget] {
        (sample?.groups ?? []).flatMap { group in
            group.members.filter { matches($0.path) }.map { ProcessTarget($0,in:group) }
        }.sorted { $0.id.pid < $1.id.pid }
    }
}

struct LeftoverScan {
    var groups: [LeftoverGroup]
    var skipped: Set<String>
    var processesAvailable: Bool
    var indexAvailable = true
    var timestamp = Date()
}

// This is a read-only inventory. A missing application record is a clue, never
// proof of uninstallation. No filename or label alone identifies a process.
struct LeftoverScanner {
    let files: AppRemoval
    let tasks: () -> [RawTask]?
    let registered: (String) -> [URL]
    let search: ([String],[AppRemoval.App]) -> [URL]?

    init(files: AppRemoval = AppRemoval(), tasks: @escaping () -> [RawTask]? = Probe.tasks,
         registered: @escaping (String) -> [URL] = { NSWorkspace.shared.urlsForApplications(withBundleIdentifier:$0) },
         search: (([String],[AppRemoval.App]) -> [URL]?)? = nil) {
        self.files = files
        self.tasks = tasks
        self.registered = registered
        // Spotlight only describes the real Applications folder.
        self.search = search ?? { ids,apps in
            files.applications.path == "/Applications" ? LeftoverOwners.indexedBundles(ids,installed:apps,files:files) : []
        }
    }

    private func plausible(_ identifier: String) -> Bool {
        let key = identifier.lowercased()
        let parts = key.split(separator:".")
        guard files.validID(key), parts.count >= 3, parts.first?.first?.isLetter == true,
              !["com.apple.","org.apple.","apple.","group.","system.","local.macmonitor."].contains(where:key.hasPrefix),
              UUID(uuidString:String(parts.last ?? "")) == nil else { return false }
        return true
    }
    private func absent(_ path: String) -> Bool {
        var s = stat()
        return lstat(path,&s) != 0 && errno == ENOENT
    }
    private func trashed(_ path: String) -> Bool {
        path.hasPrefix(files.home.path + "/.Trash/") || path.contains("/.Trashes/")
    }
    private func formerApp(_ path: String) -> URL? {
        let url = URL(fileURLWithPath:path)
        guard path == url.path, url.pathExtension.lowercased() == "app",
              !path.contains("//"), !path.contains("/../"), !path.contains("/./"),
              files.simple(url.lastPathComponent),
              url.lastPathComponent.lowercased() != "macmonitor.app" else { return nil }
        if path.hasPrefix(files.home.path + "/.Trash/") { return url }
        guard files.roots.contains(where:{ path.hasPrefix($0.path + "/") }),
              !url.deletingLastPathComponent().path.lowercased().contains(".app/"),
              files.unchangedPath(url.deletingLastPathComponent()), absent(path) else { return nil }
        return url
    }

    private func supportName(_ path: String) -> String? {
        let prefix = files.library.path + "/Application Support/"
        guard path.hasPrefix(prefix), !path.contains("/../"), !path.contains("/./"),
              !path.contains("//"), !path.lowercased().contains(".app/contents/") else {return nil}
        let parts = path.dropFirst(prefix.count).split(separator:"/")
        guard parts.count >= 2, let first = parts.first, files.simple(String(first)) else { return nil }
        return String(first)
    }

    func scan(watches: [Watch] = []) -> LeftoverScan {
        let live = tasks()
        let processes = live ?? []
        var skipped = Set<String>()
        var knownIDs = Set<String>()
        var knownNames: Set<String> = ["macmonitor"]
        var installedPaths = Set<String>()
        func protect(_ url: URL) {
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            knownNames.insert(name)
            guard installedPaths.insert(url.path).inserted, Reader.canInspectFile(url.path),
                  let info = files.plist(url.appendingPathComponent("Contents/Info.plist")) else {return}
            if let id = info["CFBundleIdentifier"] as? String, !id.isEmpty { knownIDs.insert(id.lowercased()) }
            for key in ["CFBundleName","CFBundleDisplayName"] {
                if let title = info[key] as? String { knownNames.insert(title.lowercased()) }
            }
        }
        let apps = files.installed(observe:protect)
        for app in apps where !app.identifier.isEmpty { knownIDs.insert(app.identifier.lowercased()) }
        var former = Set<String>()
        for task in processes {
            guard let root = Reader.appPath(task.path) else { continue }
            if formerApp(root) != nil { former.insert(root) }
            else if !trashed(root) && !absent(root) { protect(URL(fileURLWithPath:root)) }
        }
        var lookups = [String:Bool]()
        func protected(_ id: String) -> Bool {
            let key = id.lowercased()
            if let known = lookups[key] { return known }
            let found = knownIDs.contains { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }
                || registered(id).contains { !trashed($0.path) && !absent($0.path) }
            lookups[key] = found
            return found
        }
        func entries(_ dir: URL) -> [URL] {
            guard !absent(dir.path) else { return [] }
            guard files.unchangedPath(dir), AppRemoval.Stamp(dir)?.directory == true,
                  let urls = try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            else { skipped.insert(dir.lastPathComponent); return [] }
            return urls
        }
        var result = [String:LeftoverGroup]()
        var names = [String:String]()
        var blocked = Set<String>()
        func pathGroup(_ root: URL, id: String? = nil) -> String? {
            let name = root.deletingPathExtension().lastPathComponent
            let key = name.lowercased()
            guard name.count >= 3, !knownNames.contains(key), !blocked.contains(key) else {return nil}
            if let id, protected(id) { blocked.insert(key); return nil }
            let group = names[key] ?? id?.lowercased() ?? ("name:" + key)
            names[key] = group
            if result[group] == nil { result[group] = LeftoverGroup(id:group,title:name,identifier:id) }
            result[group]?.formerPaths.insert(root.path)
            return group
        }
        for watch in watches {
            guard let root = formerApp(watch.path), let stamp = watch.stamp,
                  let id = stamp.split(separator:"/").last.map(String.init), plausible(id), !stamp.hasPrefix("Apple/") else {continue}
            _ = pathGroup(root,id:id)
        }
        for root in former.sorted() { _ = pathGroup(URL(fileURLWithPath:root)) }

        // Associate launch jobs by literal executable path only. Never expand
        // shell text, inspect argument payloads, or run a discovered program.
        let jobs = [files.library.appendingPathComponent("LaunchAgents"),
                    files.systemLibrary.appendingPathComponent("LaunchAgents"),
                    files.systemLibrary.appendingPathComponent("LaunchDaemons")]
        var supportJobs = [(String,URL,String,String?)]()
        var protectedFolders = Set<String>()
        func addJob(_ url: URL, command: String, group: String) {
            guard let stamp = AppRemoval.Stamp(url), !stamp.directory, files.unchangedPath(url) else { return }
            result[group]?.commands.insert(command)
            if stamp.owner == getuid(), url.deletingLastPathComponent().path == jobs[0].path {
                result[group]?.items.append(.init(url:url,label:"Login job",match:.agent,stamp:stamp))
            } else {
                result[group]?.reviewOnly.append(.init(url:url,message:"System or other account’s login job • review only"))
            }
        }
        for dir in jobs {
            for url in entries(dir) where url.pathExtension == "plist" {
                guard files.simple(url.lastPathComponent), !url.lastPathComponent.lowercased().hasPrefix("com.apple."),
                      let job = files.plist(url),
                      let command = (job["Program"] as? String) ?? (job["ProgramArguments"] as? [String])?.first,
                      command.hasPrefix("/"), !command.contains("/../"), !command.contains("/./"),
                      !command.contains("//"), !command.contains("\0") else { continue }
                let related = (job["AssociatedBundleIdentifiers"] as? [String]) ??
                    (job["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
                let name = supportName(command)
                // A service shared with an installed app must be kept. A
                // label alone never grants ownership of a support folder.
                if related.count > 1 || related.contains(where:{ !plausible($0) || protected($0) }) {
                    if let name { protectedFolders.insert(name.lowercased()) }
                    continue
                }
                if let root = Reader.appPath(command), let missing = formerApp(root), let key = pathGroup(missing,id:related.first) {
                    addJob(url,command:command,group:key)
                } else if let name {
                    supportJobs.append((name,url,command,related.first))
                } else if let id = related.first, dir.path.hasPrefix(files.systemLibrary.path + "/"),
                          command.hasPrefix(files.systemLibrary.path + "/PrivilegedHelperTools/") ||
                          command.hasPrefix(files.systemLibrary.path + "/Application Support/") {
                    let key = id.lowercased()
                    if result[key] == nil { result[key] = LeftoverGroup(id:key,title:id,identifier:id) }
                    addJob(url,command:command,group:key)
                }
            }
        }

        // Keep ordinary name-only folders out of a blind scan. Only offer one
        // where a missing app path supplies the exact name.
        var folders = [String:[URL]]()
        var indexed = Set<String>()
        func addData(_ url: URL, _ name: String, _ label: String, _ directory: Bool, _ allowName: Bool) {
            guard !indexed.contains(url.path), files.simple(name),
                  let stamp = AppRemoval.Stamp(url), stamp.directory == directory,
                  stamp.owner == getuid(), files.unchangedPath(url) else {return}
            let lower = name.lowercased()
            guard !knownNames.contains(lower), !protectedFolders.contains(lower) else { return }
            let key: String
            let match: AppRemoval.Match
            if plausible(name) {
                guard !protected(name) else { return }
                key = lower
                match = .identifier
                if result[key] == nil { result[key] = LeftoverGroup(id:key,title:name,identifier:name) }
            } else if allowName, let known = names[lower], !blocked.contains(lower) {
                key = known
                match = .name
            } else { return }
            indexed.insert(url.path)
            result[key]?.items.append(.init(url:url,label:label,match:match,stamp:stamp))
        }
        for (folder,suffix,label,directory) in AppRemoval.dataPatterns {
            if folders[folder] == nil { folders[folder] = entries(files.library.appendingPathComponent(folder)) }
            for url in folders[folder] ?? [] {
                let name = url.lastPathComponent
                guard name.hasSuffix(suffix) else { continue }
                addData(url,String(name.dropLast(suffix.count)),label,directory,["Application Support","Caches","Logs"].contains(folder))
            }
        }
        for url in entries(files.library.appendingPathComponent("Preferences/ByHost")) where url.pathExtension == "plist" {
            let stem = url.deletingPathExtension()
            guard UUID(uuidString:stem.pathExtension) != nil else {continue}
            addData(url,stem.deletingPathExtension().lastPathComponent,"Preferences for this Mac",false,false)
        }
        for (name,url,command,owner) in supportJobs {
            let lower = name.lowercased()
            guard !protectedFolders.contains(lower), !knownNames.contains(lower), !blocked.contains(lower),
                  !plausible(name) || !protected(name) else {continue}
            let key = names[lower] ?? lower
            if result[key]?.items.contains(where:{ $0.stamp.directory && command.hasPrefix($0.id + "/") }) == true {
                addJob(url,command:command,group:key)
            } else if owner != nil || absent(command) {
                // Only the exact job is a removal candidate. Never infer that
                // a vendor's whole support directory belongs to a single job.
                let jobKey = owner?.lowercased() ?? "job:" + url.path
                if result[jobKey] == nil {
                    result[jobKey] = LeftoverGroup(id:jobKey,title:owner ?? name,identifier:owner)
                }
                addJob(url,command:command,group:jobKey)
            }
        }
        var groups = [LeftoverGroup]()
        let paths = processes.map(\.path).filter {
            $0.hasPrefix(files.library.path + "/") || $0.hasPrefix(files.systemLibrary.path + "/") || Reader.appPath($0) != nil
        }
        for var group in result.values {
            group.runningAtScan = paths.filter(group.matches).count
            if group.items.isEmpty && group.reviewOnly.isEmpty && group.runningAtScan == 0 {continue}
            group.items.sort { a,b in
                if a.match == .agent && b.match != .agent {return true}
                if b.match == .agent && a.match != .agent {return false}
                return a.id.localizedStandardCompare(b.id) == .orderedAscending
            }
            groups.append(group)
        }
        groups.sort {
            func rank(_ group: LeftoverGroup) -> Int {
                if group.runningAtScan > 0 {return 0}
                if !group.formerPaths.isEmpty {return 1}
                if !group.commands.isEmpty {return 2}
                return group.single ? 4 : 3
            }
            let a = rank($0), b = rank($1)
            return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a < b
        }
        let owners = LeftoverOwners.discover(groups:groups,apps:apps,files:files,search:search)
        for index in groups.indices {
            let advice = owners.advise(groups[index],available:live != nil)
            groups[index].assessment = advice
        }
        return LeftoverScan(groups:groups,skipped:skipped,processesAvailable:live != nil,indexAvailable:owners.indexAvailable)
    }

    func remove(_ group: LeftoverGroup, selected: Set<String>, watches: [Watch] = [],
                move: (URL) throws -> Void = { try AppRemoval.trash($0) }) throws -> AppRemoval.Report {
        guard getuid() != 0, !selected.isEmpty, selected.isSubset(of:Set(group.items.map(\.id))) else {
            throw AppRemoval.Issue("Choose individual files from one scan result in a regular user account.")
        }
        let current = scan(watches:watches)
        let chosen = group.items.filter { selected.contains($0.id) }
        guard current.processesAvailable,
              let fresh = current.groups.first(where:{ $0.id == group.id }),
              fresh.formerPaths == group.formerPaths, fresh.commands == group.commands,
              chosen.allSatisfy({ fresh.items.contains($0) }), let running = tasks() else {
            throw AppRemoval.Issue("The app, files or available evidence changed. Scan again before removing anything.")
        }
        guard !running.contains(where:{ fresh.matches($0.path) }) else {
            throw AppRemoval.Issue("A matching process is still running. Check the PID and quit it before cleanup.")
        }
        guard fresh.advice.action != .keep else {
            throw AppRemoval.Issue("Keep these items. " + fresh.advice.reason)
        }
        guard fresh.advice.action == group.advice.action || group.runningAtScan > 0 else {
            throw AppRemoval.Issue("The cleanup guidance changed. Scan again and review the new evidence.")
        }
        return files.moveReviewed(chosen,move:move)
    }
}
