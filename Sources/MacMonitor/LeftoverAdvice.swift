import Foundation
import Security

enum CleanupAdvice: String, CaseIterable {
    case keep = "Keep"
    case review = "Review first"
    case cache = "Lower risk"
}

struct LeftoverAdvice: Equatable {
    let owner: String
    let evidence: String
    let reason: String
    let action: CleanupAdvice

    func impact(_ item: AppRemoval.Item) -> String {
        switch item.label {
        case "Cache": return "May trigger a rebuild or download. A cache can also contain diagnostic data."
        case "Logs": return "Removing logs loses troubleshooting history."
        case "Cookies", "HTTP storage", "Website data": return "May clear sessions, offline data or sign-ins."
        case "Preferences", "Preferences for this Mac": return "May reset settings and local progress."
        case "Saved windows": return "May remove window restoration data."
        case "Login job": return "Changes what can launch at sign-in."
        case "App scripts": return "Scripts can be shared with another app or sign-in service."
        case "Sandbox data", "Application data": return "May hold saved work, profiles or unsynced data."
        default: return "Verify the folder and its contents in Finder first."
        }
    }
}

// Names help people interpret opaque storage identifiers. A catalog entry is
// never evidence of an installed copy or permission to delete a file.
struct LeftoverOwners {
    struct Link {
        let program: String
        let source: String
    }
    var links = [String:Link]()
    var installed = [String:String]()
    var related = [String:String]()
    var indexAvailable = true

    private static let names: [String:String] = [
        "ai.opencode.desktop":"OpenCode Desktop",
        "com.facepunch-studios-ltd.rust":"Rust",
        "com.openai.sky.cuaservice.cli":"Codex Computer Use client",
        "com.thefarmerwasreplaced.thefarmerwasreplaced":"The Farmer Was Replaced",
        "com.wizards.mtga":"Magic: The Gathering Arena",
        "org.m0k.transmission.quicklookextension":"Transmission Quick Look",
        "org.webkit.playwright":"Playwright WebKit",
        "com.discord.discord.shipit":"Discord updater",
        "com.electron.bitburner":"Bitburner",
        "com.epicgames.easyanticheat":"Easy Anti-Cheat",
        "com.google.keystone.agent":"Google Keystone updater",
        "com.microsoft.shared":"Microsoft shared settings",
        "com.openai.tinysky":"OpenAI TinySky",
        "com.plausiblelabs.crashreporter.data":"PLCrashReporter",
        "com.rqbit.dht":"rqbit DHT",
        "com.sentinel.av":"Sentinel",
        "com.sentinel.pe-validation":"Sentinel PE validation",
        "com.vurzumm.inkshell":"InKShell",
        "org.gpgtools.common":"GPG Suite",
        "org.m0k.transmission":"Transmission",
        "org.mozilla.nightly":"Firefox Nightly",
        "org.mozilla.nightlyunofficial":"Firefox Nightly (unofficial)",
        "org.swift.swiftpm":"Swift Package Manager",
        "systemgroup.com.apple.icloud.searchpartyd.sharedsettings":"Find My / iCloud",
        "ubf8t346g9.com.microsoft.entrabroker":"Microsoft Entra sign-in",
        "ubf8t346g9.com.microsoft.oneauth":"Microsoft OneAuth",
        "ubf8t346g9.com.microsoft.teams":"Microsoft Teams",
        "x6lfs5bqkn.com.ledger.live":"Ledger Wallet"
    ]
    private static let games = [
        "com.facepunch-studios-ltd.rust":"Rust",
        "com.thefarmerwasreplaced.thefarmerwasreplaced":"The Farmer Was Replaced",
        "com.electron.bitburner":"Bitburner",
        "com.wizards.mtga":"Magic The Gathering Arena"
    ]
    private static let cacheNotes = [
        "com.epicgames.easyanticheat":"Shared by games that use Easy Anti-Cheat. Close all games first. They may need to download files again.",
        "com.plausiblelabs.crashreporter.data":"Only discard this cache if you no longer need unsent crash diagnostics. It can serve multiple apps.",
        "com.rqbit.dht":"Close all torrent clients first. Removing cached peer discovery state may slow the next start."
    ]

    func advise(_ group: LeftoverGroup, available: Bool = true) -> LeftoverAdvice {
        let advice = assess(group,available:available)
        // A search that did not run cannot rule out an installed copy.
        guard !indexAvailable, group.identifier != nil, advice.action != .keep else { return advice }
        return LeftoverAdvice(owner:advice.owner,evidence:advice.evidence,
                              reason:"Spotlight could not be searched for an installed copy. Scan again before cleanup.",action:.keep)
    }
    private func assess(_ group: LeftoverGroup, available: Bool) -> LeftoverAdvice {
        let id = group.identifier?.lowercased() ?? ""
        let mapped = Self.names[id]
        let name = mapped ?? links[id]?.program ?? (group.identifier == nil ? group.title : "Unknown program")
        let evidence = links[id]?.source ?? related[id] ??
            (mapped != nil ? "Likely owner from the identifier. No installed copy verified." :
                group.formerPaths.isEmpty ? "Ownership is unverified." : "Name inferred from the old app path.")
        func result(_ action: CleanupAdvice, _ reason: String) -> LeftoverAdvice {
            LeftoverAdvice(owner:name,evidence:evidence,reason:reason,action:action)
        }
        if !available { return result(.keep,"Process visibility is unavailable. Scan again before cleanup.") }
        if group.runningAtScan > 0 { return result(.keep,"A matching process was active. Check its path, quit it if appropriate and scan again.") }
        if id.hasPrefix("systemgroup.") || id.hasPrefix("group.") {
            return result(.keep,"System or shared settings. Removing them could affect other apps or iCloud services.")
        }
        if links[id] != nil {
            return result(.keep,"This identifier belongs to an existing app, helper or development runtime. Keep its files.")
        }
        if id.split(separator:".").first?.count == 10 && group.items.contains(where:{$0.label == "App scripts"}) {
            return result(.keep,"Possible developer app group. Sign-in and extension data can be shared across apps.")
        }
        if let note = Self.cacheNotes[id], group.commands.isEmpty, !group.items.isEmpty,
           group.items.allSatisfy({ $0.label == "Cache" && $0.match == .identifier }) {
            return result(.cache,note)
        }
        if group.items.isEmpty { return result(.keep,"No removable user files. Review the exact process or system job separately.") }
        if Self.games[id] != nil {
            return result(.review,"Keep if you might play again. Local game settings or saves may be lost. Confirm cloud sync or make a backup first.")
        }
        switch id {
        case "ai.opencode.desktop":
            return result(.review,"May contain local sessions, workspace state or settings. Export wanted data before removing it.")
        case "org.m0k.transmission", "org.m0k.transmission.quicklookextension":
            return result(.review,"Check for Transmission and its Finder extension. If both are gone and you no longer need their settings, review these paths individually.")
        case "com.sentinel.av", "com.sentinel.pe-validation":
            return result(.keep,"May belong to a security tool or a local development build. Confirm the developer and project before resetting settings.")
        case "com.microsoft.shared", "org.gpgtools.common", "com.openai.tinysky", "com.vurzumm.inkshell":
            return result(.keep,"Shared or helper preferences can still be used by a related program. A missing standalone app does not establish removal.")
        case "org.swift.swiftpm":
            return result(.keep,"May contain cached package repositories needed for offline builds. Clear only if you can fetch the dependencies again.")
        case "org.mozilla.nightlyunofficial", "org.mozilla.nightly", "org.webkit.playwright":
            return result(.keep,"Browser automation tools can install separate runtimes outside Applications. Keep these while you use those tools.")
        case "com.google.keystone.agent", "com.discord.discord.shipit":
            return result(.keep,"An updater can use separate preferences even when its parent app has a different identifier.")
        default:
            return result(.review,"Only remove items after you confirm the owner and have a backup of any local data.")
        }
    }

    // Read application entitlements only after verifying the signer. Never
    // inspect personal settings, session databases or keychain entries.
    private static func groups(_ app: AppRemoval.App) -> [String] {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app.url as CFURL,[],&code) == errSecSuccess,
              let code, SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info) == errSecSuccess,
              let values = info as? [String:Any],
              let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String:Any]
        else {return []}
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    // Spotlight searches only for matching application bundles. Query strings
    // are assembled solely from the scanner's restricted identifier alphabet.
    // mdfind exits with 0 even when it cannot search, so every query includes
    // apps known to be installed. Return nil unless one of them comes back.
    static func indexedBundles(_ ids: [String], installed: [AppRemoval.App], files: AppRemoval,
                               run: ([String]) -> Data? = { output("/usr/bin/mdfind",$0,limit:4) }) -> [URL]? {
        var control = installed.filter { files.validID($0.identifier) }.prefix(24).map { ($0.identifier,$0.url.path) }
        if control.isEmpty { control = [("com.apple.Terminal","/System/Applications/Utilities/Terminal.app")] }
        let expected = Set(control.map(\.1))
        let wanted = ids.filter(files.validID)
        var found = [URL]()
        for start in stride(from:0,to:wanted.count,by:400) {
            let clauses = (wanted.dropFirst(start).prefix(400) + control.map(\.0)).map { "(kMDItemCFBundleIdentifier == \"\($0)\"cd)" }
            guard let data = run(["-0","(" + clauses.joined(separator:" || ") + ") && (kMDItemFSName == \"*.app\"cd)"]) else { return nil }
            let paths = data.split(separator:0).compactMap { String(data:$0,encoding:.utf8) }
            guard paths.contains(where:expected.contains) else { return nil }
            found += paths.filter {
                $0.hasPrefix("/") && !$0.contains("/.Trash/") && !$0.contains("/.Trashes/") &&
                    !$0.hasPrefix("/Volumes/") && !$0.hasPrefix("/Network/")
            }.map { URL(fileURLWithPath:$0) }
        }
        return found
    }
    // Partial output from a tool that failed or ran out of time is discarded.
    static func output(_ tool: String, _ arguments: [String], limit: TimeInterval) -> Data? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:tool)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let timeout = DispatchWorkItem { if task.isRunning {task.terminate()} }
        DispatchQueue.global().asyncAfter(deadline:.now()+limit,execute:timeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        timeout.cancel()
        return task.terminationReason == .exit && task.terminationStatus == 0 ? data : nil
    }

    static func discover(groups: [LeftoverGroup], apps: [AppRemoval.App], files: AppRemoval,
                         search: ([String],[AppRemoval.App]) -> [URL]?) -> Self {
        var owner = Self()
        let ids = Set(groups.compactMap { $0.identifier?.lowercased() })
        guard !ids.isEmpty else { return owner }
        func record(_ url: URL, parent: String? = nil) {
            guard files.unchangedPath(url),
                  let p = files.plist(url.appendingPathComponent("Contents/Info.plist")),
                  let raw = p["CFBundleIdentifier"] as? String, ids.contains(raw.lowercased()),
                  let binary = p["CFBundleExecutable"] as? String, files.simple(binary) else {return}
            let executable = url.appendingPathComponent("Contents/MacOS/" + binary)
            guard files.unchangedPath(executable), FileManager.default.isExecutableFile(atPath:executable.path) else {return}
            let name = url.deletingPathExtension().lastPathComponent
            let source = parent.map { "Exact helper ID in \($0) → \(name)." } ??
                "Exact bundle ID found by Spotlight in \(name).app."
            owner.links[raw.lowercased()] = Link(program:name,source:source)
        }
        if let indexed = search(ids.sorted(),apps) { for url in indexed {record(url)} }
        else { owner.indexAvailable = false }
        // Also check common embedded helper locations that are not registered
        // as standalone applications by Launch Services.
        var bundles = apps.map(\.url)
        let codex = files.home.appendingPathComponent(".codex/computer-use/Codex Computer Use.app")
        if files.unchangedPath(codex) {bundles.append(codex)}
        for url in bundles {
            let name = url.deletingPathExtension().lastPathComponent
            for sub in ["SharedSupport","Library/LoginItems","PlugIns","XPCServices","Frameworks","Helpers","Resources"] {
                let folder = url.appendingPathComponent("Contents/" + sub)
                guard files.unchangedPath(folder),
                      let contents = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else {continue}
                for child in contents where ["app","xpc","appex"].contains(child.pathExtension.lowercased()) {
                    record(child,parent:name)
                }
            }
        }
        for app in apps {
            owner.installed[app.identifier.lowercased()] = app.name
            let signer = files.identity(app.executable.path)
            guard signer.trusted, signer.identifier == app.identifier else {continue}
            for key in Self.groups(app) where ids.contains(key.lowercased()) {
                owner.links[key.lowercased()] = Link(program:app.name,source:"Exact app group listed in the signed entitlements for \(app.name).")
            }
        }
        func exists(_ relative: String) -> Bool { files.unchangedPath(files.home.appendingPathComponent(relative)) }
        for (id,name) in Self.games where ids.contains(id) {
            if exists("Applications/\(name).app/Contents/MacOS/run.sh") {
                owner.related[id] = "Found a launcher for \(name). A shortcut alone cannot verify game installation."
            }
        }
        func sibling(_ key: String, _ bundle: String, _ note: String) {
            if let installed = owner.installed[bundle] {
                owner.related[key] = "\(installed) is installed. " + note
            }
        }
        sibling("com.discord.discord.shipit","com.hnc.discord","ShipIt is a likely updater match.")
        sibling("com.google.keystone.agent","com.google.chrome","Keystone is associated with older Google update tools.")
        if exists("Library/Application Support/Google/GoogleUpdater") {
            owner.related["com.google.keystone.agent"] = "GoogleUpdater is present. Keystone is an older Google updater identifier."
        }
        if ids.contains("systemgroup.com.apple.icloud.searchpartyd.sharedsettings") {
            owner.related["systemgroup.com.apple.icloud.searchpartyd.sharedsettings"] = "Apple system group identifier for shared iCloud settings."
        }
        sibling("com.microsoft.shared","com.microsoft.teams2","The settings may be shared by several Microsoft programs.")
        sibling("org.gpgtools.common","org.gpgtools.gpgkeychain","GPG tools share this preferences domain.")
        sibling("com.openai.tinysky","com.openai.codex","Likely related OpenAI component. The exact consumer is uncertain.")
        if owner.links["org.mozilla.nightly"] != nil {
            owner.related["org.mozilla.nightlyunofficial"] = "A Firefox Nightly runtime is present. The unofficial identifier is a related name."
        }
        if exists("Library/Application Support/Transmission") {
            for id in ["org.m0k.transmission","org.m0k.transmission.quicklookextension"] {
                owner.related[id] = "Transmission support files remain. No main app was verified in this scan."
            }
        }
        if exists("Library/Application Support/KoobShell/bin/inkshell") {
            owner.related["com.vurzumm.inkshell"] = "KoobShell has an inkshell tool. The name suggests a connection, but ownership is uncertain."
        }
        if exists(".local/share/opencode") { owner.related["ai.opencode.desktop"] = "Separate OpenCode data also exists. A CLI and desktop app can coexist." }
        if files.unchangedPath(files.applications.appendingPathComponent("Xcode.app")) {
            owner.related["org.swift.swiftpm"] = "Xcode is present. Swift Package Manager is a developer tool."
        }
        if exists("Library/Caches/com.plausiblelabs.crashreporter.data/com.wizards.mtga") {
            owner.related["com.plausiblelabs.crashreporter.data"] = "A matching MTG Arena folder is inside this crash-report cache."
        }
        return owner
    }
}

extension LeftoverScan {
    func count(_ action: CleanupAdvice) -> Int {
        groups.filter { $0.advice.action == action }.count
    }

    var markdown: String {
        func clean(_ value: String) -> String {
            let unsafe = CharacterSet.controlCharacters.union(.newlines)
            return value.components(separatedBy:unsafe).joined(separator:" ")
                .replacingOccurrences(of:"\\",with:"\\\\")
                .replacingOccurrences(of:"|",with:"\\|")
                .replacingOccurrences(of:"`",with:"'")
                .replacingOccurrences(of:"[",with:"\\[")
                .replacingOccurrences(of:"<",with:"&lt;")
        }
        var lines = ["# MacMonitor cleanup review","",
            "Scanned locally on \(timestamp.formatted(date:.long,time:.shortened)).",
            "", "\(groups.count) groups including \(groups.filter(\.single).count) single matches. " +
            CleanupAdvice.allCases.map { "\($0.rawValue) · \(count($0))" }.joined(separator:"  /  "),
            "", "An identifier can belong to a shared service, an installed helper or a project build. Only remove files after confirming the owner and saving anything you need."]
        if !processesAvailable { lines.append("Process information was unavailable.") }
        if !indexAvailable { lines.append("Spotlight could not be searched. Files matched by identifier are kept.") }
        if !skipped.isEmpty { lines.append("Skipped folders · " + skipped.sorted().map(clean).joined(separator:", ")) }
        for action in [CleanupAdvice.cache,.review,.keep] {
            let matches = groups.filter { $0.advice.action == action }
            guard !matches.isEmpty else {continue}
            lines += ["", "## \(action.rawValue) · \(matches.count)", "",
                "| Program and identifier | File categories | Evidence and recommendation |",
                "| --- | --- | --- |"]
            for group in matches {
                let hint = group.advice
                let categories = group.items.map(\.label) + group.reviewOnly.map(\.message)
                let names = categories.isEmpty ? "Process only" : categories.joined(separator:", ")
                lines.append("| **\(clean(hint.owner))** <br> `\(clean(group.identifier ?? group.title))` | \(clean(names)) | \(clean(hint.evidence)) \(clean(hint.reason)) |")
            }
        }
        return lines.joined(separator:"\n") + "\n"
    }
}
