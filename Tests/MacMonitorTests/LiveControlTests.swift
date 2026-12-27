#if LIVE_CONTROL_TEST
import XCTest
import Darwin
import SwiftUI
@testable import MacMonitor

final class LiveControlTests:XCTestCase {
    @MainActor func testQuitAndForceQuitDisposableWorkers() async throws {
        let fs = FileManager.default
        let dir = fs.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? fs.removeItem(at:dir) }
        let worker = dir.appendingPathComponent("MMTestWorker")
        let source = dir.appendingPathComponent("worker.c")
        try "#include <unistd.h>\nint main(void) { sleep(12); return 0; }\n".write(to:source,atomically:true,encoding:.utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
        compiler.arguments = ["clang", source.path,"-o",worker.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {return XCTFail("Fixture build failed")}
        for action in [ProcessTarget.Operation.stop,.force] {
            // A shell waits for each worker and reports the exit signal.
            let parent = Process()
            parent.executableURL = URL(fileURLWithPath:"/bin/sh")
            parent.arguments = ["-c","\"$1\" 12 & wait $!","fixture",worker.path]
            try parent.run()
            defer { if parent.isRunning { parent.waitUntilExit() } }
            var found:RawTask?
            for _ in 0..<40 {
                found = Probe.tasks()?.first { $0.parent == parent.processIdentifier && $0.path == Reader.canonicalPath(worker.path) }
                if found != nil { break }
                try await Task.sleep(nanoseconds:50_000_000)
            }
            let task = try XCTUnwrap(found)
            let data = Observations(tasks:[task],windows:[],audio:[:],camera:nil)
            let group = try XCTUnwrap(Reader().read(Desktop(),observations:data).groups.first)
            var m = try XCTUnwrap(group.members.first)
            let target = ProcessTarget(m,in:group)
            XCTAssertNil(target.restriction)
            m.id = TaskID(pid:task.id.pid,start:task.id.start+1)
            XCTAssertThrowsError(try ProcessTarget(m,in:group).send(action))
            m.id = task.id
            m.path += ".changed"
            XCTAssertThrowsError(try ProcessTarget(m,in:group).send(action))
            XCTAssertTrue(parent.isRunning)
            try target.send(action)
            for _ in 0..<40 where parent.isRunning { try await Task.sleep(nanoseconds:50_000_000) }
            XCTAssertFalse(parent.isRunning)
            if !parent.isRunning {
                XCTAssertEqual(parent.terminationStatus,128 + (action == .force ? SIGKILL : SIGTERM))
            }
            XCTAssertThrowsError(try target.send(action))
        }
    }

    @MainActor func testDirectUserOwnedSystemToolAndConfirmation() async throws {
        for action in [ProcessTarget.Operation.stop,.force] {
            let app = Process()
            app.executableURL = URL(fileURLWithPath:"/bin/sleep")
            app.arguments = ["12"]
            try app.run()
            defer { if app.isRunning {app.terminate()}; app.waitUntilExit() }
            let m = try XCTUnwrap(Member.current(app.processIdentifier))
            XCTAssertEqual(m.path,"/bin/sleep")
            XCTAssertEqual(m.parent,getpid())
            let group = AppGroup(id:"sleep",name:"sleep",kind:.system,signer:.unknown,members:[m],visibility:.service,front:false)
            let target = ProcessTarget(m,in:group)
            XCTAssertNil(target.restriction)
            let alert = target.confirmation(action)
            XCTAssertEqual(alert.buttons.first?.title,"Cancel")
            XCTAssertEqual(alert.buttons.first?.keyEquivalent,"\r")
            XCTAssertEqual(alert.buttons.last?.keyEquivalent,"")
            XCTAssertEqual(alert.buttons.last?.hasDestructiveAction,true)
            XCTAssertTrue(alert.informativeText.contains("PID \(m.id.pid)"))
            XCTAssertTrue(alert.informativeText.contains(m.path))
            XCTAssertTrue(app.isRunning)
            try target.send(action)
            for _ in 0..<40 where app.isRunning {try await Task.sleep(nanoseconds:50_000_000)}
            XCTAssertFalse(app.isRunning)
            if !app.isRunning {
                XCTAssertEqual(app.terminationReason,.uncaughtSignal)
                XCTAssertEqual(app.terminationStatus,action == .stop ? SIGTERM : SIGKILL)
            }
        }
    }

    @MainActor func testMainAppQuitAfterOnlySelectedHelperWasStopped() async throws {
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let contents = folder.appendingPathComponent("QuitTest.app/Contents")
        let tools = contents.appendingPathComponent("MacOS")
        try fs.createDirectory(at:tools,withIntermediateDirectories:true)
        let app = Process()
        defer {
            try? Data().write(to:folder.appendingPathComponent("stop"))
            if app.isRunning {app.terminate();app.waitUntilExit()}
            try? fs.removeItem(at:folder)
        }
        let plist = ["CFBundleExecutable":"QuitTest","CFBundleName":"QuitTest","CFBundlePackageType":"APPL",
                     "CFBundleIdentifier":"local.macmonitor.quitfixture"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        let main = tools.appendingPathComponent("QuitTest")
        let source = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/WindowFixture.m")
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
        compiler.arguments = ["clang","-fobjc-arc","-framework","AppKit",source.path,"-o",main.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {return XCTFail("Cannot build AppKit test fixture")}
        try fs.copyItem(at:main,to:tools.appendingPathComponent("FixtureHelper"))
        try Data().write(to:folder.appendingPathComponent("quit-test"))
        app.executableURL = main
        app.arguments = [folder.path]
        try app.run()
        let ready = folder.appendingPathComponent("ready")
        for _ in 0..<80 where !fs.fileExists(atPath:ready.path) {try await Task.sleep(nanoseconds:50_000_000)}
        let pid = try XCTUnwrap(Int32(try String(contentsOf:ready,encoding:.utf8)))
        let rows = try XCTUnwrap(Probe.tasks()).filter { $0.id.pid == app.processIdentifier || $0.id.pid == pid }
        XCTAssertEqual(rows.count,2)
        let reader = Reader { _ in Signer(apple:false,team:"FIXTURE",identifier:"test") }
        let group = try XCTUnwrap(reader.read(Desktop(),observations:Observations(tasks:rows)).groups.first)
        XCTAssertEqual(group.members.count,2)
        let helper = try XCTUnwrap(ProcessTarget.choices(in:group,search:String(pid)).first)
        guard helper.id.pid == pid,
              helper.member.path == Reader.canonicalPath(tools.appendingPathComponent("FixtureHelper").path),
              helper.member.parent == app.processIdentifier else {return XCTFail("Unexpected helper identity")}
        try helper.send(.force)
        for _ in 0..<40 where helper.member.stillCurrent {try await Task.sleep(nanoseconds:50_000_000)}
        XCTAssertFalse(helper.member.stillCurrent)
        XCTAssertTrue(app.isRunning)
        let primary = try XCTUnwrap(group.primary)
        guard primary.id.pid == app.processIdentifier, primary.path == Reader.canonicalPath(main.path)
            else { return XCTFail("Unexpected main process identity") }
        XCTAssertNotNil(NSRunningApplication(processIdentifier:primary.id.pid))
        try ProcessTarget(primary,in:group).send(.stop)
        for _ in 0..<60 where app.isRunning {try await Task.sleep(nanoseconds:50_000_000)}
        XCTAssertFalse(app.isRunning)
        XCTAssertTrue(fs.fileExists(atPath:folder.appendingPathComponent("app-quit").path))
    }

    func testLocalSocketCounters() throws {
        let server = socket(AF_INET,SOCK_STREAM,0)
        let client = socket(AF_INET,SOCK_STREAM,0)
        defer { close(client); close(server) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(addr.sin_len)
        let result = withUnsafeMutablePointer(to:&addr) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1) { address -> Int32 in
                guard Darwin.bind(server,address,len) == 0, listen(server,1) == 0,
                      getsockname(server,address,&len) == 0 else { return -1 }
                return connect(client,address,len)
            }
        }
        guard result == 0 else { return XCTFail("Could not create a local-only stream") }
        let peer = accept(server,nil,nil)
        defer { close(peer) }
        let task = try XCTUnwrap(Probe.tasks()?.first { $0.id.pid == getpid() })
        let s = Reader().read(Desktop(),observations:Observations(tasks:[task],windows:[],audio:[:],camera:nil))
        let m = try XCTUnwrap(s.groups.first?.members.first)
        let scope = NetworkScope(m,sample:s)
        var tracker = TrafficTracker()
        var block = [UInt8](repeating:0,count:4096)
        func transfer() throws {
            let sent = block.withUnsafeBytes { Darwin.send(client,$0.baseAddress,4096,0) }
            guard sent == 4096 else { throw POSIXError(.EIO) }
            let read = block.withUnsafeMutableBytes { recv(peer,$0.baseAddress,4096,MSG_WAITALL) }
            XCTAssertEqual(read,4096)
            Thread.sleep(forTimeInterval:0.4)
        }
        try transfer()
        tracker.accept(TrafficSample.read(scope),target:m.id,lastFrame:nil)
        XCTAssertFalse(tracker.last?.failure ?? true)
        try transfer()
        tracker.accept(TrafficSample.read(scope),target:m.id,lastFrame:nil)
        let socket = tracker.endpoints.first { $0.loopback && $0.remote.hasSuffix(":" + String(UInt16(bigEndian:addr.sin_port))) }
        XCTAssertGreaterThanOrEqual(tracker.totals[try XCTUnwrap(socket)]?.sent ?? 0,4096)
        XCTAssertEqual(tracker.count(for:m.id).sent,0)
    }

    @MainActor func testInvestigationViewLayout() async throws {
        let monitor = Monitor(fixture:PreviewData.example)
        let app = try XCTUnwrap(monitor.sample?.groups.first)
        let target = ProcessTarget(try XCTUnwrap(app.members.first),in:app)
        let view = NSHostingView(rootView:InvestigationView(monitor:monitor,target:target))
        XCTAssertEqual(view.fittingSize.width,750,accuracy:1)
        XCTAssertEqual(view.fittingSize.height,562,accuracy:1)
    }

    @MainActor func testUploadPageFitsSmallestDashboard() async throws {
        let monitor = Monitor(fixture:PreviewData.example)
        monitor.page = .uploads
        let view = NSHostingView(rootView:Dashboard(monitor:monitor))
        view.frame = NSRect(x:0,y:0,width:890,height:575)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width,891)
        XCTAssertLessThanOrEqual(view.fittingSize.height,576)
    }

    @MainActor func testProcessControlsFitSmallestDashboard() throws {
        let monitor = Monitor(fixture:PreviewData.example)
        let group = try XCTUnwrap(monitor.sample?.groups.first)
        let target = ProcessTarget(try XCTUnwrap(group.members.first),in:group)
        XCTAssertTrue(target.isPresent(in:monitor.sample))
        monitor.expanded.insert(group.id)
        monitor.stopNotice = StopNotice(target:target,message:"Still running. Check for a save prompt.",retry:true)
        // Unconstrained fittingSize includes the expanded list's scrollable content.
        let controller = NSHostingController(rootView:Dashboard(monitor:monitor))
        let minimum = NSSize(width:890,height:575)
        XCTAssertEqual(controller.sizeThatFits(in:minimum),minimum)
        let window = NSWindow(contentViewController:controller)
        window.isReleasedWhenClosed = false
        defer {window.close()}
        window.styleMask = [.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView]
        window.contentMinSize = minimum
        window.setContentSize(minimum)
        window.layoutIfNeeded()
        XCTAssertEqual(controller.view.bounds.size,minimum)
        let feedback = NSHostingController(rootView:StopFeedback(monitor:monitor))
        XCTAssertLessThanOrEqual(feedback.sizeThatFits(in:NSSize(width:693,height:90)).height,90)
    }

    @MainActor func testInspectOnLaunch() async throws {
        let monitor = Monitor(fixture:PreviewData.example,arguments:["MacMonitor","--screen-prototype","--inspect-pid","2"])
        monitor.page = .screen
        let controller = NSHostingController(rootView:Dashboard(monitor:monitor))
        let window = NSWindow(contentViewController:controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width:1100,height:740))
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(nanoseconds:200_000_000)
        monitor.ingest(PreviewData.example)
        XCTAssertEqual(monitor.investigation?.member.name,"Orbit Drive")
        for _ in 0..<30 where window.attachedSheet == nil { try await Task.sleep(nanoseconds:50_000_000) }
        XCTAssertNotNil(window.attachedSheet)
        monitor.investigation = nil
        try await Task.sleep(nanoseconds:450_000_000)
        XCTAssertNil(window.attachedSheet)
    }
}
#endif
