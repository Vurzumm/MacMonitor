import XCTest
import Darwin
@testable import MacMonitor

final class IsolatedTests:XCTestCase {
    let start = Date(timeIntervalSince1970:1800000000)
    let target = Member(id:TaskID(pid:34,start:1799999000000000),parent:33,name:"Demo",path:"/test",
                        cpu:nil,memory:nil,signer:.unknown,main:false,audio:nil,uid:getuid())

    func testSummaryRejectsSiblingsOtherSourcesAndPastRecords() {
        let raw = "Task summary for <private> request_bytes=234 response_bytes=45 response_status=202"
        func event(_ pid:Int32 = 34,_ path:String = "/test",sender:String = LiveLog.cfNetwork,dt:Double = 1) -> LiveEvent? {
            let l = CaptureLine(timestamp:"",processID:pid,threadID:0,processImagePath:path,
                                senderImagePath:sender,eventMessage:raw)
            return LiveEvent.parse(l,time:start.addingTimeInterval(dt),member:target,since:start)
        }
        XCTAssertEqual(event()?.sent,234)
        XCTAssertNil(event(33))
        XCTAssertNil(event(34,"/other"))
        XCTAssertNil(event(sender:"/tmp/CFNetwork"))
        XCTAssertNil(event(dt:-1))
        XCTAssertFalse(event()?.detail.contains("private") ?? true)
        XCTAssertTrue(LiveLog.predicate(for:34).hasPrefix("processID == 34 AND ("))
        XCTAssertEqual(NetworkScope(only:target).members.map(\.id),[target.id])
    }
    func testMixedSampleStopsAndCannotLeakIntoTimeline() {
        var state = IsolatedState(member:target)
        let key = FlowKey(id:TaskID(pid:33,start:1),socket:"tcp4 127.0.0.1:22<->127.0.0.1:25")
        let sample = TrafficSample(sockets:[key:NetworkCounter(sent:9,received:20)])
        state.update(sample,events:[],frame:nil)
        XCTAssertTrue(state.ended)
        XCTAssertTrue(state.traffic.endpoints.isEmpty)
        XCTAssertTrue(state.recent.isEmpty)
        XCTAssertEqual(state.sent.sent,0)
    }
    func testRateBaselineLoopbackAndSessionBounds() {
        var state = IsolatedState(member:target)
        let socket = FlowKey(id:target.id,socket:"tcp4 10.0.0.1:1<->192.0.2.3:443")
        let local = FlowKey(id:target.id,socket:"tcp4 127.0.0.1:22<->127.0.0.1:25")
        for i in 0...110 {
            let data = NetworkCounter(sent:UInt64(10000+i*100),received:UInt64(500+i*10))
            let reading = TrafficSample(sockets:[socket:data,local:data],observedAt:start.addingTimeInterval(Double(i)))
            state.update(reading,events:[],frame:nil)
        }
        XCTAssertEqual(state.speeds.last?.up,100)
        XCTAssertEqual(state.sent.sent,11000)
        XCTAssertEqual(state.local.sent,11000)
        XCTAssertEqual(state.speeds.count,60)
        XCTAssertEqual(state.recent.count,100)
        XCTAssertEqual(state.open.count,2)
    }
#if LIVE_CONTROL_TEST
    func testSinglePIDForTwoSimultaneousApps() throws {
        // Two identical clients, both making three HTTP requests. Both try
        // the same socket. The second client's samples must be excluded.
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer {try? FileManager.default.removeItem(at:dir)}
        let tool = dir.appendingPathComponent("LocalClient")
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
        compiler.arguments = ["swiftc",root.appendingPathComponent("Scripts/TestUpload.swift").path,"-o",tool.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {return XCTFail("Build fixture")}
        var children = [(Process,Pipe)]()
        defer {
            for (app,input) in children {
                try? input.fileHandleForWriting.close()
                if app.isRunning {app.terminate()}
                app.waitUntilExit()
            }
        }
        for _ in 0..<2 {
            let app = Process(), input = Pipe(), ready = Pipe()
            app.executableURL = tool
            app.arguments = ["--share-copies","--control-pair"]
            app.standardInput = input
            app.standardOutput = ready
            try app.run()
            children.append((app,input))
            let output = ready.fileHandleForReading.availableData
            XCTAssertTrue(String(decoding:output,as:UTF8.self).contains("TestUpload PID"))
        }
        let chosen = try XCTUnwrap(Member.current(children[0].0.processIdentifier))
        let other = try XCTUnwrap(Member.current(children[1].0.processIdentifier))
        XCTAssertEqual(chosen.path,other.path)
        XCTAssertNotEqual(chosen.id,other.id)
        var stale = chosen
        stale.id = TaskID(pid:chosen.id.pid,start:chosen.id.start + 1)
        XCTAssertFalse(stale.stillCurrent)
        XCTAssertNil(ProcessFeed(stale))
        XCTAssertTrue(TrafficSample.read(NetworkScope(only:stale)).failure)
        let receiver = try XCTUnwrap(ProcessFeed(chosen))
        defer {receiver.stop()}
        let first = TrafficSample.read(NetworkScope(only:chosen))
        let different = TrafficSample.read(NetworkScope(only:other))
        let selectedSockets = Set(first.sockets.keys.filter(\.loopback).map(\.socket))
        let otherSockets = Set(different.sockets.keys.filter(\.loopback).map(\.socket))
        XCTAssertFalse(selectedSockets.isEmpty)
        XCTAssertFalse(otherSockets.isEmpty)
        XCTAssertTrue(selectedSockets.isDisjoint(with:otherSockets))
        XCTAssertEqual(Set(first.sockets.keys.map(\.id)),[chosen.id])
        let logs = LiveLog(chosen,since:Date())
        defer {logs.stop()}
        let line = Data((receiver.path + "\n").utf8)
        for (_,pipe) in children {try pipe.fileHandleForWriting.write(contentsOf:line)}
        var accepted = [ProcessFeed.Result](), rejected = 0
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline && accepted.count+rejected < 6 {
            switch receiver.poll() {
            case .idle: Thread.sleep(forTimeInterval:0.04)
            case .received(let r): accepted.append(r)
            case .rejected: rejected += 1
            case .invalid: XCTFail("Invalid or incomplete diagnostic copy after \(accepted.count) accepted and \(rejected) rejected");return
            case .unavailable: XCTFail("Receiver unavailable, errno \(errno), current \(chosen.stillCurrent), after \(accepted.count) accepted and \(rejected) rejected");return
            }
        }
        XCTAssertEqual(rejected,3)
        XCTAssertEqual(accepted.count,3)
        XCTAssertEqual(accepted.flatMap(\.images).count,2)
        XCTAssertEqual(accepted.flatMap(\.images).map(\.width),[320,320])
        Thread.sleep(forTimeInterval:0.8)
        let batch = logs.drain()
        XCTAssertTrue(batch.available)
        XCTAssertEqual(batch.events.filter(\.isHTTP).count,3)
        XCTAssertTrue(batch.events.allSatisfy { $0.title == "HTTP 204" })
        let last = TrafficSample.read(NetworkScope(only:chosen))
        var state = IsolatedState(member:chosen)
        state.update(first,events:[],frame:nil)
        state.update(last,events:batch.events,frame:nil)
        XCTAssertGreaterThanOrEqual(state.local.sent,12288)
        XCTAssertTrue(Set(state.traffic.endpoints.map(\.socket)).isDisjoint(with:otherSockets))
        XCTAssertEqual(state.sent.sent,0)
        receiver.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath:receiver.path))
        try children[0].1.fileHandleForWriting.close()
        children[0].0.waitUntilExit()
        XCTAssertFalse(chosen.stillCurrent)
        XCTAssertTrue(other.stillCurrent)
    }
#endif
}
