import Foundation
import Darwin

struct RemovalRequest: Identifiable {
    let url: URL
    var id: String { url.path }
}

// No package scripts, privileged services, or permanent deletion. Only individual
// reviewed paths can reach the Trash operation, never a guessed parent folder.
struct AppRemoval {
    struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let owner: uid_t
        let seconds: Int
        let nanos: Int
        let directory: Bool

        init?(_ url: URL) {
            var s = stat()
            guard lstat(url.path, &s) == 0 else { return nil }
            let kind = s.st_mode & S_IFMT
            guard kind == S_IFDIR || (kind == S_IFREG && s.st_nlink == 1) else { return nil }
            device = s.st_dev
            inode = s.st_ino
            owner = s.st_uid
            seconds = s.st_ctimespec.tv_sec
            nanos = s.st_ctimespec.tv_nsec
            directory = kind == S_IFDIR
        }
    }

    struct App: Equatable, Identifiable {
        let url: URL
        let identifier: String
        let executable: URL
        let stamps: [Stamp]
        var id: String { url.path }
        var name: String { url.deletingPathExtension().lastPathComponent }
        func contains(_ path: String) -> Bool {
            path.hasPrefix(url.path + "/")
        }
    }

    enum Match { case bundle, identifier, agent, name }
    struct Item: Identifiable, Equatable {
        let url: URL
        let label: String
        let match: Match
        let stamp: Stamp
        var id: String { url.path }
    }
    struct Hint: Identifiable {
        let url: URL
        let message: String
        var id: String { url.path }
    }
    struct Plan {
        let app: App
        let signer: Signer
        var items: [Item]
        var notes = [String]()
        var hints = [Hint]()
        var exact: Set<String> { Set(items.filter { $0.match == .identifier || $0.match == .agent }.map(\.id)) }
        func isInUse(_ path: String, selected: Set<String>) -> Bool {
            app.contains(path) || items.contains {
                $0.match != .bundle && $0.stamp.directory && selected.contains($0.id) && path.hasPrefix($0.id + "/")
            }
        }
    }
    struct Report {
        var moved = [Item]()
        var remaining = [Item]()
        var problem: String?
        var clean: Bool { problem == nil && remaining.isEmpty }
        func reappeared() -> [Item] {
            moved.filter { item in
                var s = stat()
                return lstat(item.id,&s) == 0
            }
        }
    }
    struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
    let home: URL
    let applications: URL
    let systemLibrary: URL
    let identity: (String) -> Signer
    var library: URL { home.appendingPathComponent("Library") }
    var roots: [URL] { [applications, home.appendingPathComponent("Applications")] }
    static let dataPatterns = [
        ("Caches","","Cache",true), ("Logs","","Logs",true),
        ("Preferences",".plist","Preferences",false),
        ("Saved Application State",".savedState","Saved windows",true),
        ("Application Support","","Application data",true), ("Containers","","Sandbox data",true),
        ("WebKit","","Website data",true), ("HTTPStorages","","HTTP storage",true),
        ("HTTPStorages",".binarycookies","Cookies",false), ("Cookies",".binarycookies","Cookies",false),
        ("Application Scripts","","App scripts",true)
    ]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         applications: URL = URL(fileURLWithPath:"/Applications"),
         systemLibrary: URL = URL(fileURLWithPath:"/Library"),
         identity: @escaping (String) -> Signer = Signer.read) {
        self.home = URL(fileURLWithPath:Reader.canonicalPath(home.path))
        self.applications = applications
        self.systemLibrary = systemLibrary
        self.identity = identity
    }

    func simple(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count < 240 &&
        name.rangeOfCharacter(from:CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/:"))) == nil
    }
    func validID(_ id: String) -> Bool {
        simple(id) && id.contains(".") && !id.contains("..") && !id.hasSuffix(".") &&
        id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }
    }
    // Reject symlinks in ancestors as well as at the final path. In particular
    // never follow a redirected Library subfolder into Documents.
    func unchangedPath(_ url: URL) -> Bool {
        // Foundation can rewrite /private/var as /var even for an unchanged
        // file. Compare with the kernel spelling for both identity checks.
        guard url.isFileURL, let resolved = realpath(url.path,nil) else { return false }
        defer { free(resolved) }
        return url.path == String(cString:resolved)
    }
    func plist(_ url: URL) -> [String:Any]? {
        guard let stamp = Stamp(url), !stamp.directory, unchangedPath(url),
              let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 4_194_304,
              let bytes = try? Data(contentsOf:url), bytes.count <= 4_194_304 else { return nil }
        return try? PropertyListSerialization.propertyList(from:bytes,options:[],format:nil) as? [String:Any]
    }

    static func canReview(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.lowercased().hasSuffix(".app") &&
            (path.hasPrefix("/Applications/") || (path.hasPrefix(home + "/") && !path.hasPrefix(home + "/Library/"))) &&
            !path.contains("/.") && path != Bundle.main.bundlePath
    }

    func readApp(_ url: URL) -> App? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let base = [applications,home].first(where:{url.path.hasPrefix($0.path + "/")}),
              !url.path.lowercased().hasPrefix(home.path.lowercased() + "/library/"),
              !url.path.hasPrefix("/System/"), url.path != Bundle.main.bundlePath,
              !Bundle.main.bundlePath.hasPrefix(url.path + "/") else { return nil }
        let components = url.path.dropFirst(base.path.count + 1).split(separator:"/").map(String.init)
        guard components.allSatisfy(simple),
              !components.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }),
              let root = Stamp(url), root.directory, unchangedPath(url) else { return nil }
        let info = url.appendingPathComponent("Contents/Info.plist")
        guard let metadata = Stamp(info), let p = plist(info),
              p["CFBundlePackageType"] as? String == "APPL",
              let binary = p["CFBundleExecutable"] as? String, simple(binary) else { return nil }
        let id = (p["CFBundleIdentifier"] as? String) ?? ""
        guard id.lowercased() != "local.macmonitor.desktop", !id.lowercased().hasPrefix("com.apple.") else { return nil }
        let executable = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(binary)
        guard let file = Stamp(executable), !file.directory, unchangedPath(executable),
              FileManager.default.isExecutableFile(atPath:executable.path) else { return nil }
        return App(url:url,identifier:id,executable:executable,stamps:[root,metadata,file])
    }

    func installed(observe: ((URL) -> Void)? = nil) -> [App] {
        var apps = [App]()
        func scan(_ folder: URL, depth: Int) {
            guard let stamp = Stamp(folder), stamp.directory, unchangedPath(folder),
                  let entries = try? FileManager.default.contentsOfDirectory(at:folder,
                        includingPropertiesForKeys:[.isDirectoryKey,.isPackageKey],options:.skipsHiddenFiles) else { return }
            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    observe?(entry)
                    if let app = readApp(entry) { apps.append(app) }
                } else if depth > 0, let flags = try? entry.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey]),
                          flags.isDirectory == true, flags.isPackage != true {
                    scan(entry,depth:depth-1)
                }
            }
        }
        for root in roots { scan(root,depth:2) }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func agentTarget(_ url: URL, app: App) -> Bool {
        guard let p = plist(url) else { return false }
        let command = (p["Program"] as? String) ?? (p["ProgramArguments"] as? [String])?.first
        guard let command, app.contains(command), let stamp = Stamp(URL(fileURLWithPath:command)), !stamp.directory,
              Reader.canonicalPath(command) == command, FileManager.default.isExecutableFile(atPath:command) else { return false }
        return true
    }

    // Restrict helper matches to direct bundled components that share both
    // the developer team and the main app's identifier namespace.
    private func helperIDs(_ app: App, signer: Signer, others: [App]) -> [String] {
        var ids = Set<String>()
        let contents = app.url.appendingPathComponent("Contents")
        for folder in ["Library/LoginItems","Helpers","Frameworks","XPCServices","PlugIns"] {
            let root = contents.appendingPathComponent(folder)
            guard unchangedPath(root),
                  let files = try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else { continue }
            for helper in files.prefix(128) where ["app","xpc","appex"].contains(helper.pathExtension.lowercased()) {
                guard unchangedPath(helper), let info = plist(helper.appendingPathComponent("Contents/Info.plist")),
                      let id = info["CFBundleIdentifier"] as? String, validID(id), id.hasPrefix(app.identifier + "."),
                      !others.contains(where:{ $0.identifier.caseInsensitiveCompare(id) == .orderedSame }),
                      let name = info["CFBundleExecutable"] as? String, simple(name) else { continue }
                let executable = helper.appendingPathComponent("Contents/MacOS/" + name)
                guard unchangedPath(executable), Stamp(executable)?.directory == false else { continue }
                let signature = identity(executable.path)
                if signature.trusted && signature.team == signer.team && signature.identifier == id { ids.insert(id) }
            }
        }
        return ids.sorted()
    }

    func review(_ url: URL) throws -> Plan {
        guard let app = readApp(url) else {
            throw Issue("Choose a standalone app in Applications or your home folder. System apps, MacMonitor, nested helpers, links and incomplete bundles are excluded.")
        }
        let signer = identity(app.executable.path)
        guard !signer.apple else { throw Issue("This app has an Apple system signature. Review it in Finder.") }
        var plan = Plan(app:app,signer:signer,items:[Item(url:url,label:"Application and bundled helpers",match:.bundle,stamp:app.stamps[0])])
        let other = installed().filter { $0.url.path != url.path }
        let id = app.identifier
        let duplicate = !id.isEmpty && other.contains { $0.identifier.caseInsensitiveCompare(id) == .orderedSame }
        let canMatch = validID(id) && signer.trusted && signer.identifier == id && !duplicate
        if duplicate {
            plan.notes.append("Another installed copy has the same identifier. Its shared settings and data are excluded.")
        } else if !canMatch {
            plan.notes.append("The signed app identifier could not be verified. Library matches are excluded to protect other apps’ data.")
        }
        var seen = Set<String>()
        var limited = false
        func include(_ file: URL, _ label: String, _ match: Match, directory: Bool) {
            guard let stamp = Stamp(file) else {
                if errno == EACCES || errno == EPERM { limited = true }
                return
            }
            guard stamp.owner == getuid(), stamp.directory == directory, unchangedPath(file),
                  file.path.hasPrefix(library.path + "/"),
                  seen.insert(file.path.lowercased()).inserted else { return }
            plan.items.append(Item(url:file,label:label,match:match,stamp:stamp))
        }
        if canMatch {
            let identifiers = [id] + helperIDs(app,signer:signer,others:other)
            for identifier in identifiers {
                for (folder,suffix,label,isDirectory) in Self.dataPatterns {
                    include(library.appendingPathComponent(folder + "/" + identifier + suffix),
                            identifier == id ? label : "Helper · " + label,.identifier,directory:isDirectory)
                }
            }
            let host = library.appendingPathComponent("Preferences/ByHost")
            if unchangedPath(host), let prefs = try? FileManager.default.contentsOfDirectory(at:host,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) {
                for pref in prefs where pref.pathExtension == "plist" {
                    let stem = pref.deletingPathExtension()
                    if UUID(uuidString:stem.pathExtension) != nil,
                       identifiers.contains(stem.deletingPathExtension().lastPathComponent) {
                        include(pref,"Preferences for this Mac",.identifier,directory:false)
                    }
                }
            }
            if simple(app.name), app.name.count >= 3, !other.contains(where:{ $0.name.caseInsensitiveCompare(app.name) == .orderedSame }) {
                for folder in ["Application Support","Caches","Logs"] {
                    include(library.appendingPathComponent(folder + "/" + app.name),folder,.name,directory:true)
                }
            }
        }

        // A matching display name or launchd label alone is never enough to
        // associate a job with this app. Its executable must be inside the bundle.
        for dir in [library.appendingPathComponent("LaunchAgents"),
                    systemLibrary.appendingPathComponent("LaunchAgents"),
                    systemLibrary.appendingPathComponent("LaunchDaemons")] {
            guard Stamp(dir)?.directory == true, unchangedPath(dir) else { continue }
            do {
                for file in try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
                        where file.pathExtension == "plist" && agentTarget(file,app:app) {
                    if dir.path.hasPrefix(library.path + "/") {
                        include(file,"Start at login",.agent,directory:false)
                    } else {
                        plan.hints.append(Hint(url:file,message:"System-wide background job"))
                    }
                }
            } catch { limited = true }
        }
        if limited { plan.notes.append("macOS prevented some checks. The file list may be incomplete.") }

        for file in ["Uninstall \(app.name).app","\(app.name) Uninstaller.app","\(app.name) Uninstall.app"] {
            let sibling = url.deletingLastPathComponent().appendingPathComponent(file)
            if Stamp(sibling)?.directory == true && unchangedPath(sibling) {
                plan.hints.append(Hint(url:sibling,message:"Possible developer uninstaller. Verify it in Finder first."))
            }
        }
        let services = url.appendingPathComponent("Contents/Library")
        for folder in ["SystemExtensions","LaunchServices","LaunchDaemons","LaunchAgents","LoginItems"] {
            let path = services.appendingPathComponent(folder)
            if Stamp(path)?.directory == true && unchangedPath(path) {
                plan.hints.append(Hint(url:path,message:"Bundled \(folder) may have registrations outside the app"))
            }
        }
        if let tools = plist(url.appendingPathComponent("Contents/Info.plist"))?["SMPrivilegedExecutables"] as? [String:Any] {
            for tool in tools.keys where simple(tool) {
                let file = systemLibrary.appendingPathComponent("PrivilegedHelperTools").appendingPathComponent(tool)
                if Stamp(file) != nil && unchangedPath(file) {
                    plan.hints.append(Hint(url:file,message:"Possible privileged helper"))
                }
            }
        }
        return plan
    }

    @discardableResult static func trash(_ url: URL) throws -> URL? {
        var destination: NSURL?
        try FileManager.default.trashItem(at:url,resultingItemURL:&destination)
        return destination as URL?
    }

    func remove(_ plan: Plan, selected: Set<String>, tasks: () -> [RawTask]? = Probe.tasks,
                move: (URL) throws -> Void = { try AppRemoval.trash($0) }) throws -> Report {
        guard getuid() != 0 else { throw Issue("Run MacMonitor from a regular user account.") }
        let fresh = try review(plan.app.url)
        guard fresh.app == plan.app, fresh.signer == plan.signer,
              selected.contains(plan.app.id), selected.isSubset(of:Set(plan.items.map(\.id))) else {
            throw Issue("The app or selection changed. Refresh the review before continuing.")
        }
        let chosen = plan.items.filter { selected.contains($0.id) }
        guard chosen.first?.match == .bundle, chosen.allSatisfy({ fresh.items.contains($0) }) else {
            throw Issue("A selected item changed. Refresh the list and check your choices again.")
        }
        guard let processes = tasks() else { throw Issue("The process list is unavailable. Try again after monitoring resumes.") }
        let pending = processes.filter { plan.isInUse($0.path,selected:selected) }
        guard pending.isEmpty else {
            throw Issue("Quit the app and its helpers before uninstalling. Still running • " + pending.map(\.name).joined(separator:", "))
        }
        // Always move the app first. If macOS refuses it, leave all data alone.
        return moveReviewed(chosen,move:move)
    }

    func moveReviewed(_ chosen: [Item], move: (URL) throws -> Void) -> Report {
        var report = Report(remaining:chosen)
        for item in chosen {
            guard Stamp(item.url) == item.stamp && unchangedPath(item.url) else {
                report.problem = "An item changed during removal. Stopped before moving \(item.url.lastPathComponent)."
                break
            }
            do {
                try move(item.url)
                report.moved.append(item)
                report.remaining.removeFirst()
            } catch {
                report.problem = "Couldn’t move \(item.url.lastPathComponent) to Trash. \(error.localizedDescription)"
                break
            }
        }
        return report
    }
}
