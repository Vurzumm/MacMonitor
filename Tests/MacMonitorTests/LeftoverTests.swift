import XCTest
import SwiftUI
@testable import MacMonitor

final class LeftoverTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var home: URL { root.appendingPathComponent("Home") }
    private var apps: URL { root.appendingPathComponent("Applications") }
    private var system: URL { root.appendingPathComponent("Library") }
    private var library: URL { home.appendingPathComponent("Library") }
    private let id = "org.example.RemovedApp"
    private var support: URL { library.appendingPathComponent("Application Support/" + id) }
    private var prefs: URL { library.appendingPathComponent("Preferences/" + id + ".plist") }
    private var agent: URL { library.appendingPathComponent("LaunchAgents/org.example.start.plist") }
    private var old: URL { apps.appendingPathComponent("Removed Studio.app") }
    private var files: AppRemoval { AppRemoval(home:home,applications:apps,systemLibrary:system) }

    private func engine(_ tasks: [RawTask]? = [], installed: [URL] = [], indexed: [URL]? = []) -> LeftoverScanner {
        LeftoverScanner(files:files,tasks:{tasks},registered:{ _ in installed },search:{ _,_ in indexed })
    }
    private func mkdir(_ url: URL) throws {try fm.createDirectory(at:url,withIntermediateDirectories:true)}
    private func plist(_ url: URL,_ properties:[String:Any] = [:]) throws {
        try mkdir(url.deletingLastPathComponent())
        try PropertyListSerialization.data(fromPropertyList:properties,format:.xml,options:0).write(to:url)
    }
    private func process(_ path: String) -> RawTask {
        RawTask(id:TaskID(pid:444,start:23),parent:1,name:"Worker",path:path,cpuNS:nil,memory:nil,uid:getuid())
    }
    override func setUpWithError() throws {
        root = URL(fileURLWithPath:Reader.canonicalPath(fm.temporaryDirectory.path)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        try mkdir(library)
        try mkdir(apps)
        try mkdir(system)
    }
    override func tearDownWithError() throws {
        if let root { try fm.removeItem(at:root) }
    }

    func testLegacyDataGroupedByExactIDWithSinglesSeparate() throws {
        try plist(prefs)
        try mkdir(support)
        try mkdir(library.appendingPathComponent("Saved Application State/" + id + ".savedState"))
        try plist(library.appendingPathComponent("Preferences/ByHost/\(id).\(UUID().uuidString).plist"))
        try mkdir(library.appendingPathComponent("Caches/" + id + "Beta"))
        try mkdir(library.appendingPathComponent("Group Containers/" + id))
        try mkdir(library.appendingPathComponent("Caches/com.apple.safari"))
        try mkdir(library.appendingPathComponent("Caches/local.macmonitor.desktop"))
        try mkdir(library.appendingPathComponent("Application Support/Unrelated Folder"))
        let scan = engine().scan()
        XCTAssertEqual(scan.groups.count,2)
        let group = try XCTUnwrap(scan.groups.first)
        XCTAssertEqual(group.id,id.lowercased())
        XCTAssertEqual(group.items.count,4)
        XCTAssertFalse(group.single)
        XCTAssertTrue(scan.groups.last?.single == true)
        var called = [String]()
        let report = try engine().remove(group,selected:[prefs.path]) { called.append($0.path) }
        XCTAssertTrue(report.clean)
        XCTAssertEqual(called,[prefs.path])
        XCTAssertThrowsError(try engine().remove(group,selected:[root.path]) { _ in XCTFail() })
        XCTAssertThrowsError(try engine().remove(group,selected:[]) { _ in XCTFail() })
    }

    func testOnlyDirectMissingAppTargetsGivePathEvidence() throws {
        let exe = old.path + "/Contents/MacOS/Worker"
        let named = library.appendingPathComponent("Caches/Removed Studio")
        try mkdir(named)
        try mkdir(library.appendingPathComponent("Caches/Removed Studio Pro"))
        try plist(agent,["ProgramArguments":[exe,"--argument"]])
        let systemJob = system.appendingPathComponent("LaunchDaemons/old.plist")
        try plist(systemJob,["Program":exe])
        try plist(library.appendingPathComponent("LaunchAgents/shell.plist"),["Program":"/bin/sh","ProgramArguments":[exe]])
        try plist(library.appendingPathComponent("LaunchAgents/external.plist"),["Program":"/Volumes/Missing/Deleted.app/Contents/MacOS/Main"])
        let group = try XCTUnwrap(engine().scan().groups.first)
        XCTAssertEqual(group.formerPaths,[old.path])
        XCTAssertEqual(Set(group.items.map(\.id)),[named.path,agent.path])
        XCTAssertEqual(group.reviewOnly.map(\.id),[systemJob.path])
        XCTAssertThrowsError(try engine().remove(group,selected:[systemJob.path]) { _ in XCTFail() })
        try mkdir(old)
        XCTAssertTrue(engine().scan().groups.isEmpty)
        XCTAssertThrowsError(try engine().remove(group,selected:[agent.path]) { _ in XCTFail() })
    }

    func testWatchedSignedAppSupportsOldPathAndIdentity() throws {
        let named = library.appendingPathComponent("Application Support/Removed Studio")
        try mkdir(named)
        try plist(prefs)
        let watch = Watch(path:old.path,name:"Removed Studio",stamp:"TEAM/" + id)
        let group = try XCTUnwrap(engine().scan(watches:[watch]).groups.first)
        XCTAssertEqual(group.identifier,id)
        XCTAssertEqual(group.title,"Removed Studio")
        XCTAssertEqual(group.formerPaths,[old.path])
        XCTAssertEqual(Set(group.items.map(\.id)),[named.path,prefs.path])
        XCTAssertThrowsError(try engine().remove(group,selected:[named.path],watches:[]) { _ in XCTFail() })
    }

    func testInstalledRegisteredAndReinstalledCopiesPreventCleanup() throws {
        try plist(prefs)
        try mkdir(library.appendingPathComponent("Caches/" + id + ".Helper"))
        let group = try XCTUnwrap(engine().scan().groups.first { $0.id == id.lowercased() })
        let moved = home.appendingPathComponent("Elsewhere/Another Name.app")
        try mkdir(moved)
        XCTAssertTrue(engine(installed:[moved]).scan().groups.isEmpty)
        XCTAssertThrowsError(try engine(installed:[moved]).remove(group,selected:[prefs.path]) { _ in XCTFail() })
        try plist(apps.appendingPathComponent("Renamed.app/Contents/Info.plist"),["CFBundleIdentifier":id.uppercased()])
        XCTAssertTrue(engine().scan().groups.isEmpty)
        XCTAssertThrowsError(try engine().remove(group,selected:[prefs.path]) { _ in XCTFail() })
    }

    func testMissingOrTrashedRunningAppAndPIDAttribution() throws {
        let matching = process(old.path + "/Contents/Helpers/Worker")
        let inTrash = process(home.path + "/.Trash/Other.app/Contents/MacOS/Worker")
        let unrelated = process("/bin/Worker")
        let scan = engine([matching,inTrash,unrelated]).scan()
        XCTAssertEqual(scan.groups.count,2)
        let group = try XCTUnwrap(scan.groups.first { $0.title == "Removed Studio" })
        XCTAssertEqual(group.runningAtScan,1)
        XCTAssertTrue(group.matches(matching.path))
        XCTAssertFalse(group.matches(unrelated.path))
        XCTAssertFalse(group.matches(old.path + "-copy/Contents/Helpers/Worker"))
    }

    func testAgentAndSupportProcessBlockDeletionUntilQuit() throws {
        let exe = support.appendingPathComponent("Worker")
        try mkdir(support)
        try plist(agent,["Program":exe.path])
        let stale = try XCTUnwrap(engine().scan().groups.first)
        let active = engine([process(exe.path)])
        let group = try XCTUnwrap(active.scan().groups.first)
        XCTAssertEqual(group.runningAtScan,1)
        XCTAssertEqual(group.commands,[exe.path])
        XCTAssertEqual(group.items.first?.id,agent.path)
        XCTAssertThrowsError(try active.remove(stale,selected:[support.path]) { _ in XCTFail() })
        XCTAssertThrowsError(try engine(nil).remove(stale,selected:[agent.path]) { _ in XCTFail() })
        var called = [String]()
        let report = try engine().remove(group,selected:[agent.path,support.path]) { called.append($0.path) }
        XCTAssertTrue(report.clean)
        XCTAssertEqual(called,[agent.path,support.path])
    }

    func testJobAssociationDoesNotClaimSharedVendorFolders() throws {
        let vendor = library.appendingPathComponent("Application Support/Example Vendor")
        try mkdir(vendor)
        let exe = vendor.path + "/Worker"
        try plist(agent,["Program":exe,"AssociatedBundleIdentifiers":[id]])
        let group = try XCTUnwrap(engine([process(exe)]).scan().groups.first)
        XCTAssertEqual(group.items.map(\.id),[agent.path])
        XCTAssertEqual(group.runningAtScan,1)
        let installed = apps.appendingPathComponent("Installed.app")
        try mkdir(installed)
        XCTAssertTrue(engine(installed:[installed]).scan().groups.isEmpty)
        try plist(agent,["Program":exe,"AssociatedBundleIdentifiers":[id,"org.example.Sibling"]])
        XCTAssertTrue(engine().scan().groups.isEmpty)
    }

    func testPrivilegedJobIsVisibleButNeverMovable() throws {
        let tool = system.path + "/PrivilegedHelperTools/org.example.RemovedApp"
        let job = system.appendingPathComponent("LaunchDaemons/worker.plist")
        try plist(job,["Program":tool,"AssociatedBundleIdentifiers":id])
        let scanner = engine([process(tool)])
        let group = try XCTUnwrap(scanner.scan().groups.first)
        XCTAssertEqual(group.runningAtScan,1)
        XCTAssertEqual(group.reviewOnly.map(\.id),[job.path])
        XCTAssertTrue(group.items.isEmpty)
        XCTAssertThrowsError(try scanner.remove(group,selected:[job.path]) { _ in XCTFail() })
    }

    func testSymlinksReplacementsAndChangedJobsAreRejected() throws {
        try mkdir(support)
        try plist(prefs)
        let initial = try XCTUnwrap(engine().scan().groups.first)
        try fm.moveItem(at:prefs,to:root.appendingPathComponent("old.plist"))
        try plist(prefs)
        XCTAssertThrowsError(try engine().remove(initial,selected:[prefs.path]) { _ in XCTFail() })
        try fm.moveItem(at:support,to:root.appendingPathComponent("original"))
        try fm.createSymbolicLink(at:support,withDestinationURL:root)
        try fm.createSymbolicLink(at:library.appendingPathComponent("Caches"),withDestinationURL:root)
        let scan = engine().scan()
        XCTAssertTrue(scan.skipped.contains("Caches"))
        XCTAssertFalse(scan.groups.flatMap(\.items).contains { $0.id == support.path })
        XCTAssertThrowsError(try engine().remove(initial,selected:[support.path]) { _ in XCTFail() })
        try plist(agent,["Program":old.path + "/Contents/MacOS/Worker"])
        let login = try XCTUnwrap(engine().scan().groups.first { $0.commands.count > 0 })
        try plist(agent,["Program":"/bin/sleep"])
        XCTAssertThrowsError(try engine().remove(login,selected:[agent.path]) { _ in XCTFail() })
    }

    func testOnlyKnownCacheOnlyGroupsHaveLowerRisk() throws {
        let cacheID = "com.epicgames.easyanticheat"
        let cache = library.appendingPathComponent("Caches/" + cacheID)
        try mkdir(cache)
        try mkdir(library.appendingPathComponent("Caches/" + id))
        let first = engine().scan()
        let cacheOnly = try XCTUnwrap(first.groups.first { $0.identifier == cacheID })
        XCTAssertEqual(cacheOnly.advice.action,.cache)
        XCTAssertEqual(cacheOnly.advice.owner,"Easy Anti-Cheat")
        XCTAssertEqual(first.groups.first { $0.identifier == id }?.advice.action,.review)
        try plist(library.appendingPathComponent("Preferences/" + cacheID + ".plist"))
        XCTAssertEqual(engine().scan().groups.first { $0.identifier == cacheID }?.advice.action,.review)
        XCTAssertThrowsError(try engine().remove(cacheOnly,selected:[cache.path]) { _ in XCTFail() })
    }

    func testProtectedDomainsCannotReachTrash() throws {
        let domains = ["systemgroup.com.apple.icloud.searchpartyd.sharedsettings","com.microsoft.shared",
                       "com.sentinel.av","org.gpgtools.common","org.swift.swiftpm"]
        for domain in domains {try plist(library.appendingPathComponent("Preferences/" + domain + ".plist"))}
        try mkdir(library.appendingPathComponent("Application Scripts/ABCDEF1234.com.example.extension"))
        let scan = engine().scan()
        XCTAssertEqual(scan.count(.keep),domains.count + 1)
        for group in scan.groups {
            XCTAssertThrowsError(try engine().remove(group,selected:Set(group.items.map(\.id))) { _ in XCTFail() })
        }
    }

    func testNestedHelperChangesAdviceBeforeMove() throws {
        try plist(prefs)
        let before = try XCTUnwrap(engine().scan().groups.first)
        XCTAssertEqual(before.advice.action,.review)
        let bundle = apps.appendingPathComponent("Parent.app")
        let helper = bundle.appendingPathComponent("Contents/SharedSupport/Embedded.app")
        for (app,identifier) in [(bundle,"org.example.Other"),(helper,id)] {
            try plist(app.appendingPathComponent("Contents/Info.plist"),
                      ["CFBundleIdentifier":identifier,"CFBundleExecutable":"fixture","CFBundlePackageType":"APPL"])
            let exe = app.appendingPathComponent("Contents/MacOS/fixture")
            try mkdir(exe.deletingLastPathComponent())
            try Data("Fixture".utf8).write(to:exe)
            try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:exe.path)
        }
        let after = try XCTUnwrap(engine().scan().groups.first)
        XCTAssertEqual(after.advice.action,.keep)
        XCTAssertEqual(after.advice.owner,"Embedded")
        XCTAssertTrue(after.advice.evidence.contains("Parent"))
        XCTAssertThrowsError(try engine().remove(before,selected:[prefs.path]) { _ in XCTFail() })
    }

    func testFailedSpotlightSearchNeverWeakensAdvice() throws {
        let cacheID = "com.epicgames.easyanticheat"
        let cache = library.appendingPathComponent("Caches/" + cacheID)
        try mkdir(cache)
        try plist(prefs)
        try plist(library.appendingPathComponent("Preferences/com.microsoft.shared.plist"))
        let healthy = engine().scan()
        XCTAssertTrue(healthy.indexAvailable)
        XCTAssertEqual([CleanupAdvice.keep,.review,.cache].map(healthy.count),[1,1,1])
        XCTAssertFalse(healthy.markdown.contains("Spotlight could not be searched"))

        let failed = engine(indexed:nil).scan()
        XCTAssertFalse(failed.indexAvailable)
        XCTAssertEqual(failed.count(.keep),3)
        XCTAssertTrue(failed.markdown.contains("Spotlight could not be searched"))
        // A specific reason to keep something is not replaced by the general one.
        XCTAssertTrue(failed.groups.first { $0.identifier == "com.microsoft.shared" }?.advice.reason.hasPrefix("Shared") == true)
        // A search that fails between the review and the move also stops cleanup.
        for (identifier,path) in [(cacheID,cache.path),(id,prefs.path)] {
            let group = try XCTUnwrap(healthy.groups.first { $0.identifier == identifier })
            XCTAssertThrowsError(try engine(indexed:nil).remove(group,selected:[path]) { _ in XCTFail() })
        }
    }

    func testSpotlightAnswerMustIncludeAnInstalledApp() throws {
        let known = apps.appendingPathComponent("Known.app")
        try plist(known.appendingPathComponent("Contents/Info.plist"),
                  ["CFBundleIdentifier":"org.example.Known","CFBundleExecutable":"fixture","CFBundlePackageType":"APPL"])
        let exe = known.appendingPathComponent("Contents/MacOS/fixture")
        try mkdir(exe.deletingLastPathComponent())
        try Data("Fixture".utf8).write(to:exe)
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:exe.path)
        let installed = files.installed()
        XCTAssertEqual(installed.map(\.identifier),["org.example.Known"])
        func search(_ ids: [String], _ answer: @escaping ([String]) -> [String]?) -> [URL]? {
            LeftoverOwners.indexedBundles(ids,installed:installed,files:files) { arguments in
                XCTAssertTrue(arguments.last?.contains("org.example.Known") == true)
                return answer(arguments).map { Data($0.joined(separator:"\0").utf8) }
            }
        }
        XCTAssertNil(search([id]) { _ in nil })
        // mdfind exits normally with no output when it cannot search.
        XCTAssertNil(search([id]) { _ in [] })
        XCTAssertNil(search([id]) { _ in ["/Elsewhere/Known.app"] })
        XCTAssertEqual(search([id]) { _ in [known.path] }?.map(\.path),[known.path])
        let copy = "/Users/example/Projects/Removed.app"
        XCTAssertEqual(search([id]) { _ in [known.path,copy,"/Volumes/Backup/Removed.app"] }?.map(\.path),[known.path,copy])
        // Long lists are split, and every part has to succeed.
        let many = (0..<900).map { "org.example.item\($0)" }
        var calls = 0
        XCTAssertNotNil(search(many) { _ in calls += 1; return [known.path] })
        XCTAssertEqual(calls,3)
        XCTAssertNil(search(many) { $0.last?.contains("\"org.example.item899\"") == true ? nil : [known.path] })
    }

    func testStoppedOrFailedToolReturnsNoPartialOutput() {
        XCTAssertEqual(LeftoverOwners.output("/bin/echo",["-n","ok"],limit:4),Data("ok".utf8))
        XCTAssertNil(LeftoverOwners.output("/usr/bin/false",[],limit:4))
        XCTAssertNil(LeftoverOwners.output("/no/such/tool",[],limit:4))
        let began = Date()
        XCTAssertNil(LeftoverOwners.output("/bin/sh",["-c","echo partial; exec sleep 8"],limit:0.2))
        XCTAssertLessThan(Date().timeIntervalSince(began),4)
    }

    func testReportIncludesEveryGroupButNoLocalPathsOrContents() throws {
        try plist(prefs,["private":"Sensitive fixture contents"])
        try mkdir(support)
        try mkdir(library.appendingPathComponent("Caches/com.rqbit.dht"))
        try mkdir(library.appendingPathComponent("Caches/org.swift.swiftpm"))
        let scan = engine().scan()
        XCTAssertEqual(scan.groups.count,3)
        XCTAssertEqual(scan.count(.cache),1)
        XCTAssertEqual(scan.count(.keep),1)
        XCTAssertEqual(scan.count(.review),1)
        let report = scan.markdown
        XCTAssertEqual(report.components(separatedBy:"| **").count-1,scan.groups.count)
        XCTAssertTrue(report.contains("Unknown program"))
        XCTAssertTrue(report.contains("rqbit DHT"))
        XCTAssertFalse(report.contains("Sensitive fixture contents"))
        XCTAssertFalse(report.contains(root.path))
    }

    #if LIVE_CONTROL_TEST
    @MainActor func testLeftoverSheetPresentation() async throws {
        let monitor = Monitor(fixture:PreviewData.example)
        monitor.page = .uninstaller
        let controller = NSHostingController(rootView:Dashboard(monitor:monitor))
        let window = NSWindow(contentViewController:controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width:1100,height:740))
        window.alphaValue = 0
        window.orderFront(nil)
        defer {window.close()}
        monitor.showLeftovers = true
        for _ in 0..<30 where window.attachedSheet == nil { try await Task.sleep(nanoseconds:50_000_000) }
        XCTAssertNotNil(window.attachedSheet)
        monitor.showLeftovers = false
        try await Task.sleep(nanoseconds:500_000_000)
        XCTAssertNil(window.attachedSheet)
    }
    @MainActor func testLeftoverWorkerQuitTrashAndRestore() async throws {
        let label = "org.macmonitor.Fixture" + UUID().uuidString
        let folder = library.appendingPathComponent("Application Support/" + label)
        try mkdir(folder)
        let executable = folder.appendingPathComponent("LeftoverWorker")
        let source = root.appendingPathComponent("fixture.c")
        try "#include <unistd.h>\nint main(void) {sleep(15);return 0;}\n".write(to:source,atomically:true,encoding:.utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
        compiler.arguments = ["clang",source.path,"-o",executable.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {return XCTFail("Could not compile fixture")}
        let app = Process()
        app.executableURL = executable
        try app.run()
        defer { if app.isRunning {app.terminate()}; app.waitUntilExit() }
        let scanner = LeftoverScanner(files:files,registered:{_ in []})
        let group = try XCTUnwrap(scanner.scan().groups.first)
        XCTAssertEqual(group.runningAtScan,1)
        XCTAssertEqual(group.items.map(\.id),[folder.path])
        let alert = group.confirmation(selected:[folder.path])
        XCTAssertEqual(alert.buttons.first?.keyEquivalent,"\r")
        XCTAssertEqual(alert.buttons.last?.hasDestructiveAction,true)
        XCTAssertTrue(alert.informativeText.contains(folder.path))
        XCTAssertThrowsError(try scanner.remove(group,selected:[folder.path]) { _ in XCTFail() })
        let member = try XCTUnwrap(Member.current(app.processIdentifier))
        let parent = AppGroup(id:label,name:"Disposable",kind:.other,signer:.unknown,
                              members:[member],visibility:.service,front:false)
        let target = try XCTUnwrap(group.active(in:Sample(groups:[parent])).first)
        guard target.id.pid == app.processIdentifier, target.member.path == executable.path,
              target.member.parent == getpid() else {return XCTFail("Wrong helper")}
        try target.send(.stop)
        for _ in 0..<40 where app.isRunning {try await Task.sleep(nanoseconds:50_000_000)}
        guard !app.isRunning else {return XCTFail("Helper still running")}
        XCTAssertEqual(app.terminationStatus,SIGTERM)
        var destination: URL?
        let stamp = try XCTUnwrap(AppRemoval.Stamp(folder))
        let result = try scanner.remove(group,selected:[folder.path]) { item in
            guard item.path == folder.path else {throw AppRemoval.Issue("Unexpected item")}
            destination = try AppRemoval.trash(item)
        }
        XCTAssertTrue(result.clean,result.problem ?? "")
        let moved = try XCTUnwrap(destination)
        guard moved.lastPathComponent == label, AppRemoval.Stamp(moved)?.inode == stamp.inode else {
            return XCTFail("Unverified fixture in Trash")
        }
        XCTAssertTrue(scanner.scan().groups.isEmpty)
        try fm.moveItem(at:moved,to:folder)
        XCTAssertEqual(result.reappeared().map(\.id),[folder.path])
    }

    @MainActor func testReadOnlyLocalScanAndLayout() throws {
        let preview = NSHostingController(rootView:LeftoverReview(monitor:Monitor(fixture:PreviewData.example)))
        XCTAssertEqual(preview.sizeThatFits(in:NSSize(width:890,height:575)),NSSize(width:826,height:548))
        let local = LeftoverScanner().scan()
        XCTAssertEqual(local.groups.count,Set(local.groups.map(\.id)).count)
        let items = local.groups.flatMap(\.items)
        XCTAssertEqual(items.count,Set(items.map(\.id)).count)
        XCTAssertTrue(items.allSatisfy { $0.stamp.owner == getuid() && $0.match != .bundle })
        print("Read-only leftovers • possible groups",local.groups.count,"singles",local.groups.filter(\.single).count,
              "matching processes",local.groups.reduce(0){$0 + $1.runningAtScan},"skipped",local.skipped.sorted(),
              "old paths",local.groups.filter{ !$0.formerPaths.isEmpty }.count,
              "jobs",local.groups.filter{ !$0.commands.isEmpty }.count)
    }
    #endif
}
