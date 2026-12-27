import XCTest
import SwiftUI
@testable import MacMonitor

final class AppRemovalTests: XCTestCase {
    private let fm = FileManager.default
    private var temp: URL!
    private let id = "org.example.RemovalFixture"
    private var apps: URL { temp.appendingPathComponent("Applications") }
    private var app: URL { apps.appendingPathComponent("Test Studio.app") }
    private var home: URL { temp.appendingPathComponent("User") }
    private var system: URL { temp.appendingPathComponent("Library") }
    private var userLibrary: URL { home.appendingPathComponent("Library") }
    private var engine: AppRemoval {
        let identifier = id
        return AppRemoval(home:home,applications:apps,systemLibrary:system) { _ in
            Signer(apple:false,team:"FIXTURE",identifier:identifier)
        }
    }

    override func setUpWithError() throws {
        temp = URL(fileURLWithPath:Reader.canonicalPath(fm.temporaryDirectory.path)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false)
        try bundle(app,id:id)
        try directory(system)
        try directory(userLibrary)
    }
    override func tearDownWithError() throws {
        if let temp { try fm.removeItem(at:temp) }
    }
    private func directory(_ url: URL) throws { try fm.createDirectory(at:url,withIntermediateDirectories:true) }
    private func file(_ url: URL, plist: [String:Any] = [:]) throws {
        try directory(url.deletingLastPathComponent())
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0).write(to:url)
    }
    private func bundle(_ url: URL, id: String) throws {
        let bin = url.appendingPathComponent("Contents/MacOS/Fixture")
        try directory(bin.deletingLastPathComponent())
        try Data("Disposable test fixture".utf8).write(to:bin)
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:bin.path)
        try file(url.appendingPathComponent("Contents/Info.plist"),plist:[
            "CFBundleExecutable":"Fixture","CFBundleName":"Unrelated title",
            "CFBundleIdentifier":id,"CFBundlePackageType":"APPL"])
    }
    private func review() throws -> AppRemoval.Plan { try engine.review(app) }

    func testFindClosedAppsAndSkipNestedHelpers() throws {
        let second = home.appendingPathComponent("Applications/Utilities/Another.app")
        try bundle(second,id:"test.other.app")
        try bundle(app.appendingPathComponent("Contents/Helpers/Something.app"),id:"test.helper")
        try bundle(apps.appendingPathComponent("MacMonitor.app"),id:"local.macmonitor.desktop")
        try bundle(apps.appendingPathComponent("System.app"),id:"com.apple.finder")
        try fm.createSymbolicLink(at:apps.appendingPathComponent("Alias.app"),withDestinationURL:app)
        XCTAssertEqual(engine.installed().map(\.url.path),[second.path,app.path])
        XCTAssertThrowsError(try engine.review(app.appendingPathComponent("Contents/Helpers/Something.app")))
        XCTAssertThrowsError(try engine.review(apps.appendingPathComponent("Alias.app")))
        XCTAssertThrowsError(try engine.review(apps.appendingPathComponent("System.app")))
        XCTAssertThrowsError(try engine.review(apps.appendingPathComponent("MacMonitor.app")))
    }

    func testExactPathsAndLoginJobOnly() throws {
        let prefs = userLibrary.appendingPathComponent("Preferences/\(id).plist")
        let cache = userLibrary.appendingPathComponent("Caches/\(id)")
        let state = userLibrary.appendingPathComponent("Saved Application State/\(id).savedState")
        let container = userLibrary.appendingPathComponent("Containers/\(id)")
        let support = userLibrary.appendingPathComponent("Application Support/Test Studio")
        let login = userLibrary.appendingPathComponent("LaunchAgents/start.plist")
        let systemJob = system.appendingPathComponent("LaunchDaemons/demo.plist")
        let bin = app.appendingPathComponent("Contents/MacOS/Fixture")
        for dir in [cache,state,container,support,userLibrary.appendingPathComponent("Caches/\(id).other"),
                    userLibrary.appendingPathComponent("Group Containers/\(id)"),
                    userLibrary.appendingPathComponent("Application Support/Unrelated title")] {
            try directory(dir)
        }
        try file(prefs)
        try file(login,plist:["ProgramArguments":[bin.path,"--start"]])
        try file(userLibrary.appendingPathComponent("LaunchAgents/\(id).plist"),plist:["Program":"/bin/sleep"])
        try file(systemJob,plist:["Program":bin.path])
        try directory(app.appendingPathComponent("Contents/Library/SystemExtensions"))
        let plan = try review()
        XCTAssertEqual(plan.exact,Set([prefs,cache,state,container,login].map(\.path)))
        XCTAssertEqual(plan.items.filter{$0.match == .name}.map(\.id),[support.path])
        XCTAssertEqual(plan.items.count,7)
        XCTAssertEqual(plan.hints.count,2)
        XCTAssertTrue(plan.hints.contains(where:{$0.url.path == systemJob.path}))
    }

    func testOtherCopyOrUntrustedIdentityProtectsSharedFiles() throws {
        try directory(userLibrary.appendingPathComponent("Application Support/\(id)"))
        let unknown = AppRemoval(home:home,applications:apps,systemLibrary:system,identity:{_ in .unknown})
        XCTAssertEqual(try unknown.review(app).items.count,1)
        XCTAssertEqual(try review().items.count,2)
        try bundle(home.appendingPathComponent("Applications/Backup.app"),id:id)
        let plan = try review()
        XCTAssertEqual(plan.items.count,1)
        XCTAssertFalse(plan.notes.isEmpty)
    }

    func testHelperNeedsMatchingTeamAndAppNamespace() throws {
        let helperID = id + ".Helper"
        let helper = app.appendingPathComponent("Contents/Library/LoginItems/Service.app")
        try bundle(helper,id:helperID)
        try directory(userLibrary.appendingPathComponent("Caches/" + helperID))
        let prefs = userLibrary.appendingPathComponent("Preferences/ByHost/" + id + "." + UUID().uuidString + ".plist")
        try file(prefs)
        try file(userLibrary.appendingPathComponent("Preferences/ByHost/" + id + ".unknown.plist"))
        let signer: (String,String) -> Signer = { path,team in
            let nested = path.hasPrefix(helper.path + "/")
            return Signer(apple:false,team:nested ? team : "TEST",identifier:nested ? helperID : self.id)
        }
        let mismatched = AppRemoval(home:home,applications:apps,systemLibrary:system,identity:{ signer($0,"DIFFERENT") })
        XCTAssertEqual(try mismatched.review(app).exact,[prefs.path])
        let verified = AppRemoval(home:home,applications:apps,systemLibrary:system,identity:{ signer($0,"TEST") })
        XCTAssertEqual(try verified.review(app).exact,[prefs.path,userLibrary.appendingPathComponent("Caches/" + helperID).path])
        try bundle(helper,id:"test.unrelated")
        try directory(userLibrary.appendingPathComponent("Caches/test.unrelated"))
        XCTAssertEqual(try verified.review(app).exact,[prefs.path])
    }

    func testActiveExecutableInsideSelectedSupportDataBlocksRemoval() throws {
        let support = userLibrary.appendingPathComponent("Application Support/" + id)
        try directory(support)
        let plan = try review()
        let child = RawTask(id:TaskID(pid:3,start:1000),parent:1,name:"worker",
                            path:support.path + "/worker",cpuNS:nil,memory:nil)
        let selected = plan.exact.union([app.path])
        XCTAssertTrue(plan.isInUse(child.path,selected:selected))
        XCTAssertFalse(plan.isInUse(child.path,selected:[app.path]))
        XCTAssertThrowsError(try engine.remove(plan,selected:selected,tasks:{[child]}) { _ in XCTFail() })
    }

    func testSymlinkedFilesParentsAndInvalidIDsExcluded() throws {
        let safe = home.appendingPathComponent("Documents/\(id)")
        try directory(safe)
        try fm.createSymbolicLink(at:userLibrary.appendingPathComponent("Caches"),withDestinationURL:safe.deletingLastPathComponent())
        try directory(userLibrary.appendingPathComponent("Logs"))
        try fm.createSymbolicLink(at:userLibrary.appendingPathComponent("Logs/\(id)"),withDestinationURL:safe)
        XCTAssertEqual(try review().items.count,1)
        try bundle(app,id:"../../Documents")
        let forged = AppRemoval(home:home,applications:apps,systemLibrary:system,
                                identity:{_ in Signer(apple:false,team:"TEST",identifier:"../../Documents")})
        XCTAssertEqual(try forged.review(app).items.count,1)
    }

    func testAppOnlyAndExplicitOptIn() throws {
        let cache = userLibrary.appendingPathComponent("Caches/\(id)")
        let support = userLibrary.appendingPathComponent("Application Support/Test Studio")
        try directory(cache)
        try directory(support)
        let plan = try review()
        var paths = [String]()
        let report = try engine.remove(plan,selected:[app.path],tasks:{[]}) { paths.append($0.path) }
        XCTAssertTrue(report.clean)
        XCTAssertEqual(paths,[app.path])
        paths = []
        _ = try engine.remove(plan,selected:plan.exact.union([app.path]),tasks:{[]}) { paths.append($0.path) }
        XCTAssertEqual(paths,[app.path,cache.path])
        XCTAssertThrowsError(try engine.remove(plan,selected:[app.path,temp.path],tasks:{[]}) { _ in XCTFail() })
        XCTAssertThrowsError(try engine.remove(plan,selected:plan.exact,tasks:{[]}) { _ in XCTFail() })
    }

    func testRunningHelperOrUnavailableListBlocksUninstall() throws {
        let plan = try review()
        let helper = RawTask(id:TaskID(pid:2,start:12),parent:1,name:"Helper",
                             path:app.path + "/Contents/Helpers/Helper",cpuNS:nil,memory:nil)
        XCTAssertThrowsError(try engine.remove(plan,selected:[app.path],tasks:{[helper]}) { _ in XCTFail() })
        XCTAssertThrowsError(try engine.remove(plan,selected:[app.path],tasks:{nil}) { _ in XCTFail() })
        XCTAssertFalse(plan.app.contains(app.path + "-backup/Contents/MacOS/Fixture"))
    }

    func testReplacedAppDataAndNewCopyInvalidateReview() throws {
        let cache = userLibrary.appendingPathComponent("Caches/\(id)")
        try directory(cache)
        func mustBlock(_ plan: AppRemoval.Plan) {
            XCTAssertThrowsError(try engine.remove(plan,selected:Set(plan.items.map(\.id)),tasks:{[]}) { _ in XCTFail() })
        }
        var plan = try review()
        try fm.moveItem(at:cache,to:temp.appendingPathComponent("OldCache"))
        try directory(cache)
        mustBlock(plan)
        plan = try review()
        try bundle(apps.appendingPathComponent("Copy.app"),id:id)
        mustBlock(plan)
        plan = try review()
        try fm.moveItem(at:app,to:temp.appendingPathComponent("Old.app"))
        try bundle(app,id:id)
        mustBlock(plan)
    }

    func testMoveFailureNeverCascadesAndReportsPartialResult() throws {
        try directory(userLibrary.appendingPathComponent("Caches/\(id)"))
        try directory(userLibrary.appendingPathComponent("Logs/\(id)"))
        let plan = try review()
        let selected = Set(plan.items.map(\.id))
        var calls = 0
        var report = try engine.remove(plan,selected:selected,tasks:{[]}) { _ in
            calls += 1
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertEqual(calls,1)
        XCTAssertFalse(report.clean)
        XCTAssertEqual(report.remaining.count,3)
        report = try engine.remove(plan,selected:selected,tasks:{[]}) { url in
            if url.path != self.app.path { throw CocoaError(.fileWriteNoPermission) }
        }
        XCTAssertEqual(report.moved.map(\.id),[app.path])
        XCTAssertEqual(report.remaining.count,2)
        XCTAssertNotNil(report.problem)
    }

    #if LIVE_CONTROL_TEST
    func testTrashAndRestoreDisposableAppAndPreference() throws {
        let token = UUID().uuidString
        let path = apps.appendingPathComponent("MacMonitor-RemovalTest-\(token).app")
        let testID = "test.macmonitor.\(token)"
        try bundle(path,id:testID)
        let pref = userLibrary.appendingPathComponent("Preferences/\(testID).plist")
        try file(pref,plist:["fixture":token])
        let testEngine = AppRemoval(home:home,applications:apps,systemLibrary:system,
                                    identity:{_ in Signer(apple:false,team:"FIXTURE",identifier:testID)})
        let plan = try testEngine.review(path)
        let allowed = Set([path.path,pref.path])
        guard Set(plan.items.map(\.id)) == allowed else { return XCTFail("Unexpected fixture items") }
        var moved = [(URL,URL,ino_t)]()
        let result = try testEngine.remove(plan,selected:allowed,move:{ url in
            guard allowed.contains(url.path), let stamp = AppRemoval.Stamp(url) else { throw AppRemoval.Issue("Outside fixture") }
            let trash = try XCTUnwrap(AppRemoval.trash(url))
            moved.append((url,trash,stamp.inode))
        })
        XCTAssertTrue(result.clean,result.problem ?? "")
        XCTAssertEqual(moved.count,2)
        XCTAssertTrue(result.reappeared().isEmpty)
        for (original,trashed,inode) in moved {
            XCTAssertFalse(fm.fileExists(atPath:original.path))
            guard trashed.lastPathComponent.contains(token), AppRemoval.Stamp(trashed)?.inode == inode else {
                return XCTFail("Could not verify the trashed test fixture for restoration")
            }
            try fm.moveItem(at:trashed,to:original)
            XCTAssertTrue(fm.fileExists(atPath:original.path))
        }
        XCTAssertEqual(Set(result.reappeared().map(\.id)),allowed)
    }

    @MainActor func testUninstallerLayoutAndInventoryReadOnly() throws {
        let monitor = Monitor(fixture:PreviewData.example)
        monitor.page = .uninstaller
        let view = NSHostingController(rootView:Dashboard(monitor:monitor))
        let size = NSSize(width:890,height:575)
        XCTAssertEqual(view.sizeThatFits(in:size),size)
        let sheet = NSHostingController(rootView:RemovalSheet(monitor:monitor,request:RemovalRequest(url:app)))
        XCTAssertEqual(sheet.sizeThatFits(in:size),NSSize(width:706,height:550))
        let found = AppRemoval().installed()
        XCTAssertEqual(found.count,Set(found.map(\.id)).count)
        XCTAssertFalse(found.contains { $0.id.hasPrefix("/System/") || $0.id.contains(".app/Contents/") })
        print("Read-only application inventory count",found.count)
    }
    #endif
}
