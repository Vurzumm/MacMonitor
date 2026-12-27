#if LIVE_HELPER_TEST
import XCTest
@testable import MacMonitor

/// Run only in a desktop session. The fixture uses a real window, main process and child.
/// Synthetic team identity and input keep this independent of certificates and microphone access.
final class LiveHelperTests: XCTestCase {
    func testWindowAndHelperLifecycle() throws {
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let bundle = folder.appendingPathComponent("MacMonitorFixture.app")
        let contents = bundle.appendingPathComponent("Contents")
        let binaries = contents.appendingPathComponent("MacOS")
        try fs.createDirectory(at:binaries,withIntermediateDirectories:true)
        func flag(_ name: String) throws { try Data().write(to:folder.appendingPathComponent(name)) }
        func waitFor(_ check: () -> Bool) -> Bool {
            let until = Date().addingTimeInterval(3)
            while Date() < until {
                if check() { return true }
                Thread.sleep(forTimeInterval:0.05)
            }
            return false
        }
        let process = Process()
        let main = binaries.appendingPathComponent("WindowFixture")
        let helper = binaries.appendingPathComponent("FixtureHelper")
        defer {
            try? flag("stop")
            if waitFor({ !process.isRunning && !(Probe.tasks() ?? []).contains { $0.path == Reader.canonicalPath(helper.path) } }) {
                try? fs.removeItem(at:folder)
            }
        }
        let info = ["CFBundleExecutable":"WindowFixture","CFBundleName":"MacMonitorFixture",
                    "CFBundlePackageType":"APPL","CFBundleIdentifier":"local.macmonitor.windowfixture"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        let source = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/WindowFixture.m")
        let build = Process()
        build.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
        build.arguments = ["clang","-fobjc-arc","-framework","AppKit",source.path,"-o",main.path]
        try build.run()
        build.waitUntilExit()
        XCTAssertEqual(build.terminationStatus,0,"Fixture requires the macOS SDK")
        try fs.copyItem(at:main,to:helper)
        process.executableURL = main
        process.arguments = [folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        let ready = waitFor {
            fs.fileExists(atPath:folder.appendingPathComponent("ready").path) &&
                Probe.visible()?.contains(pid) == true
        }
        XCTAssertTrue(ready,"Expected the temporary window in the desktop window list")
        let helperPID = try XCTUnwrap(Int32(try String(contentsOf:folder.appendingPathComponent("ready"),encoding:.utf8)))
        XCTAssertTrue(waitFor { Probe.tasks()?.contains { $0.id.pid == helperPID && !$0.path.isEmpty } == true })
        let child = try XCTUnwrap(Probe.tasks()?.first { $0.id.pid == helperPID })
        XCTAssertEqual(child.parent,pid)
        XCTAssertEqual(child.path,Reader.canonicalPath(helper.path))
        let reader = Reader { path in
            Signer(apple:false,team:"TEST",identifier:(path as NSString).lastPathComponent)
        }
        var timeline = Timeline()
        let history = try HistoryStore(folder:folder.appendingPathComponent("test-history"))
        func observe(input: Bool = true) throws -> Sample {
            let tasks = try XCTUnwrap(Probe.tasks()).filter { $0.id.pid == pid || $0.id == child.id }
            let windows = try XCTUnwrap(Probe.visible())
            let audio: [Int32:Resource] = input ? [child.id.pid:.microphone] : [:]
            let s = reader.read(Desktop(),observations:Observations(tasks:tasks,windows:windows,audio:audio,camera:false))
            let alerts = timeline.accept(s,watches:[])
            XCTAssertEqual(alerts.count,input ? 1 : 0)
            try history.write(timeline.events)
            return s
        }
        let first = try observe()
        XCTAssertEqual(first.groups.count,1)
        XCTAssertEqual(first.groups.first?.visibility,.visible)
        XCTAssertEqual(first.groups.first?.members.count,2)
        XCTAssertEqual(first.groups.first?.primary?.id.pid,pid)
        try flag("close")
        XCTAssertTrue(waitFor { Probe.visible()?.contains(pid) == false })
        XCTAssertTrue(process.isRunning)
        XCTAssertEqual(try observe().groups.first?.visibility,.noWindow)
        try flag("quit")
        XCTAssertTrue(waitFor { !process.isRunning })
        let last = try observe()
        XCTAssertEqual(last.groups.first?.visibility,.exited)
        XCTAssertEqual(last.groups.first?.members.first?.id,child.id)
        let entries = try history.read()
        XCTAssertEqual(entries.count,3)
        XCTAssertTrue(entries.allSatisfy { $0.subject == "MacMonitorFixture" && $0.detail.contains("FixtureHelper") })
        try flag("stop")
        XCTAssertTrue(waitFor { Probe.tasks()?.contains { $0.id == child.id } == false })
        XCTAssertTrue(try observe(input:false).groups.isEmpty)
        XCTAssertNotNil(try history.read().last?.end)
    }
}
#endif
