import XCTest
@testable import MacMonitor

final class MonitorTests: XCTestCase {
    let start = Date(timeIntervalSince1970:1_800_000_000)
    let sign = Signer(apple:false,team:"DEV1",identifier:"test.app")
    func group(_ state: Visibility = .visible, audio: Resource? = nil, cpu: Double? = 1,
               memory: UInt64 = 512, front: Bool = false) -> AppGroup {
        let helper = state == .exited
        let member = Member(id: TaskID(pid:helper ? 10:9, start: 1800000001000000),
            parent:1,name:helper ? "Helper" : "Sample",path:"",cpu:cpu,memory:memory,signer:sign,main:!helper,audio:audio)
        return AppGroup(id:"/Applications/Sample.app",name:"Sample",kind:.app,signer:sign,
                        members:[member],visibility:state,front:front)
    }
    func sample(_ seconds: Double, _ g: AppGroup? = nil, camera: Bool? = false, pressure: Bool = false) -> Sample {
        Sample(time:start.addingTimeInterval(seconds),uptime:seconds,groups:g.map { [$0] } ?? [],camera:camera,pressure:pressure)
    }
    func testContinuousCPUAndRecovery() {
        var t = Timeline()
        let hot = group(.noWindow,cpu:85)
        for i in 0...180 {
            let output = t.accept(sample(Double(i),hot),watches:[])
            XCTAssertEqual(output.count,i == 60 ? 1 : 0)
        }
        XCTAssertEqual(t.events.count,1)
        t.accept(sample(181,group(.noWindow)),watches:[])
        XCTAssertTrue(t.loadWarnings.isEmpty)
        for i in 182...242 { t.accept(sample(Double(i),hot),watches:[]) }
        XCTAssertEqual(t.events.count,2)
    }
    func testTimingFromCloseAndMissingSamples() {
        var t = Timeline()
        for i in 0...80 { t.accept(sample(Double(i),group(.visible,cpu:92)),watches:[]) }
        let hot = group(.exited,cpu:97)
        for i in 81...140 { t.accept(sample(Double(i),hot),watches:[]) }
        XCTAssertTrue(t.events.isEmpty)
        t.accept(sample(141,group(.exited,cpu:nil)),watches:[])
        t.accept(sample(180,hot),watches:[])
        t.accept(sample(241,hot),watches:[])
        XCTAssertTrue(t.events.isEmpty)
    }
    func testMemoryPressureAndPromptPrivacy() {
        var t = Timeline()
        let g = group(.exited,audio:.microphone,memory:2_000_000_000)
        let first = t.accept(sample(0,g),watches:[])
        XCTAssertEqual(first.map(\.category),[.privacy])
        for i in 1...90 { t.accept(sample(Double(i),g),watches:[]) }
        XCTAssertEqual(t.events.count,1)
        for i in 91...151 { t.accept(sample(Double(i),g,pressure:true),watches:[]) }
        XCTAssertEqual(t.events.map(\.category),[.load,.privacy])
    }
    func testFirstForegroundAndBackgroundSessions() {
        var t = Timeline()
        let live = group(audio:.microphone,front:true)
        XCTAssertEqual(t.accept(sample(0,live),watches:[]).count,1)
        XCTAssertEqual(t.accept(sample(1,group(audio:.microphone)),watches:[]).count,0)
        t.accept(sample(2,group()),watches:[])
        XCTAssertEqual(t.events.first?.end,start.addingTimeInterval(1))
        XCTAssertTrue(t.accept(sample(3,live),watches:[]).isEmpty)
        t.accept(sample(4,group()),watches:[])
        XCTAssertEqual(t.accept(sample(5,group(audio:.microphone)),watches:[]).count,1)
        XCTAssertEqual(t.events.count,3)
    }
    func testClosureDuringOngoingInput() {
        var t = Timeline()
        t.accept(sample(0,group(audio:.input,front:true)),watches:[])
        for (i,state) in [Visibility.visible,.noWindow,.noWindow,.exited,.exited].enumerated() {
            let updates = t.accept(sample(Double(i+1),group(state,audio:.input)),watches:[])
            XCTAssertEqual(updates.count,[1,3].contains(i) ? 1:0)
        }
        XCTAssertTrue(t.events[0].detail.contains("helper"))
    }
    func testUnknownCameraNeverAttributedByTiming() {
        var t = Timeline()
        let result = t.accept(sample(0,group(),camera:true),watches:[])
        XCTAssertEqual(result.first?.subject,"Unknown app")
        XCTAssertTrue(t.accept(sample(1,group(),camera:true),watches:[]).isEmpty)
        t.accept(sample(2,group(),camera:false),watches:[])
        XCTAssertEqual(t.accept(sample(3,group(),camera:true),watches:[]).count,1)
    }
    func testWatchlistAlreadyRunningAndRelaunch() {
        let g = group()
        var t = Timeline()
        XCTAssertTrue(t.accept(sample(0,g),watches:[g.watch]).isEmpty)
        XCTAssertEqual(t.events.first?.title,"Already running")
        t.accept(sample(1),watches:[g.watch])
        XCTAssertEqual(t.accept(sample(2,g),watches:[g.watch]).first?.title,"Watched app launched")
        XCTAssertTrue(t.accept(sample(3,g),watches:[g.watch]).isEmpty)
    }
    func testIdentityAndCapabilitiesAreNotRecording() {
        var g = group()
        let watch = g.watch
        g.signer = Signer(apple:false,team:"OTHER",identifier:"com.obsproject.obs-studio")
        XCTAssertNotNil(g.warning(watches:[watch]))
        var t = Timeline()
        let events = t.accept(sample(0,g),watches:[])
        XCTAssertEqual(events.map(\.category),[.attention])
        XCTAssertTrue(events[0].detail.contains("unverified"))
        XCTAssertTrue(t.accept(sample(1,g),watches:[]).isEmpty)
        XCTAssertTrue(g.input.isEmpty)
    }
    func testHelperIdentityAndPath() {
        XCTAssertEqual(Reader.appPath("/Applications/T.app/Contents/Frameworks/Helper.app/Contents/MacOS/H"),"/Applications/T.app")
        XCTAssertNil(Reader.appPath("/tmp/T.appOther/Helper"))
        XCTAssertTrue(Reader.belongs(helper:sign,app:sign))
        XCTAssertFalse(Reader.belongs(helper:.unknown,app:.unknown))
        XCTAssertFalse(Reader.belongs(helper:Signer(apple:false,team:"X",identifier:sign.identifier),app:sign))
    }
    func testExpiryAndClear() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let db = try HistoryStore(folder:folder)
        var t = Timeline()
        let g = group(audio:.input,front:true)
        t.accept(sample(0,g),watches:[])
        t.accept(sample(2),watches:[])
        t.markRead()
        try db.write(t.events)
        let json = try String(contentsOf:db.url,encoding:.utf8)
        XCTAssertFalse(json.contains("Applications"))
        XCTAssertFalse(json.contains("path"))
        t = Timeline(events:try db.read())
        XCTAssertFalse(t.events[0].unread)
        t.expire(at:start.addingTimeInterval(604799))
        XCTAssertEqual(t.events.count,1)
        t.expire(at:start.addingTimeInterval(604800))
        XCTAssertTrue(t.events.isEmpty)
        XCTAssertEqual(t.accept(sample(604810,g),watches:[]).count,1)
        t.clear()
        try db.write(t.events)
        XCTAssertTrue(try db.read().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:db.url.path))
    }
}

extension MonitorTests {
    func testWindowCloseExitAndOrphanedHelper() throws {
        // Use a real bundle structure with injected signing and sensor observations.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        defer { try? FileManager.default.removeItem(at:root) }
        let contents = root.appendingPathComponent("Contents")
        let mac = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at:mac,withIntermediateDirectories:true)
        let plist = ["CFBundleExecutable":"Fixture","CFBundleName":"Fixture","CFBundleIdentifier":"test.fixture","CFBundlePackageType":"APPL"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0).write(to:contents.appendingPathComponent("Info.plist"))
        let path = mac.appendingPathComponent("Fixture")
        try Data("test".utf8).write(to:path)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:path.path)
        let main = RawTask(id:TaskID(pid:20,start:100),parent:1,name:"Fixture",path:path.path,cpuNS:1,memory:300)
        let helperPath = mac.appendingPathComponent("Helper").path
        let helper = RawTask(id:TaskID(pid:21,start:101),parent:20,name:"Helper",path:helperPath,cpuNS:0,memory:100)
        let orphan = RawTask(id:helper.id,parent:1,name:"Helper",path:helper.path,cpuNS:1_800_000_000,memory:100)
        let desk = Desktop(front:20,regular:[20])
        let reader = Reader { path in Signer(apple:false,team:"TEAM",identifier:(path as NSString).lastPathComponent) }
        var timeline = Timeline()
        func read(_ second:Double,_ tasks:[RawTask],_ windows:Set<Int32>?) -> Sample {
            reader.read(desk, observations:Observations(time:start.addingTimeInterval(second),uptime:second,
                tasks:tasks,windows:windows,audio:[21:.microphone],camera:false))
        }
        let first = read(0,[main,helper],[20])
        XCTAssertEqual(first.groups.count,1)
        XCTAssertEqual(first.groups.first?.visibility,.visible)
        XCTAssertEqual(first.groups.first?.memory,400)
        XCTAssertEqual(timeline.accept(first,watches:[]).count,1)
        let second = read(1,[main,helper],[])
        XCTAssertEqual(second.groups.first?.visibility,.noWindow)
        XCTAssertEqual(timeline.accept(second,watches:[]).count,1)
        let last = read(3,[orphan],[])
        XCTAssertEqual(last.groups.first?.visibility,.exited)
        XCTAssertEqual(last.groups.first?.cpu,90)
        XCTAssertEqual(timeline.accept(last,watches:[]).first?.subject,"Fixture")
        XCTAssertTrue(timeline.events.first?.detail.contains("reported by Helper.") == true)
        let reused = RawTask(id:TaskID(pid:21,start:500),parent:1,name:"Other",path:"",cpuNS:2_000_000_000,memory:nil)
        let fresh = read(4,[reused],nil)
        XCTAssertEqual(fresh.groups.first?.kind,.other)
        XCTAssertNil(fresh.groups.first?.cpu)
        XCTAssertFalse(fresh.windowsAvailable)
    }
    func testGapDoesNotInventLaunchOrDuration() {
        var t = Timeline()
        let g = group(audio:.input)
        t.accept(sample(1,g),watches:[g.watch])
        let arrival = t.accept(sample(90,g),watches:[g.watch])
        XCTAssertFalse(arrival.contains { $0.category == .launch })
        XCTAssertEqual(t.events.last(where: {$0.category == .privacy})?.end, start.addingTimeInterval(1))
        XCTAssertTrue(arrival.contains { $0.detail.contains("unknown") })
        XCTAssertEqual(t.events.first(where:{ $0.category == .coverage })?.end,start.addingTimeInterval(90))
    }
    func testRelaunchAtSamePathResetsInputAndLoadTimer() {
        var t = Timeline()
        var g = group(.noWindow,audio:.input,cpu:86)
        XCTAssertEqual(t.accept(sample(0,g),watches:[]).count,1)
        for i in 1...59 { t.accept(sample(Double(i),g),watches:[]) }
        g.members[0].id = TaskID(pid:9,start:1800000060000000)
        let fresh = t.accept(sample(60,g),watches:[])
        XCTAssertEqual(fresh.map(\.category),[.privacy])
        XCTAssertEqual(t.events.last?.end,start.addingTimeInterval(59))
        for i in 61...119 { t.accept(sample(Double(i),g),watches:[]) }
        XCTAssertTrue(t.loadWarnings.isEmpty)
        XCTAssertEqual(t.accept(sample(120,g),watches:[]).first?.category,.load)
    }
    func testQuietGapAcrossRestartAndRetention() {
        var t = Timeline()
        t.accept(sample(0,group(audio:.input)),watches:[])
        t.interrupt()
        t = Timeline(events:t.events)
        XCTAssertTrue(t.accept(sample(100),watches:[]).isEmpty)
        XCTAssertEqual(t.events.first?.category,.coverage)
        XCTAssertEqual(t.events.first?.unread,false)
        XCTAssertEqual(t.events.first?.end,start.addingTimeInterval(100))
        t.accept(sample(800000),watches:[])
        XCTAssertTrue(t.events.isEmpty)
    }
    func testUncertainAudioIdentityIsNeverAssignedToNewProcess() {
        let reader = Reader()
        for timestamp: UInt64 in [0,1800000001000000] {
            let late = RawTask(id:TaskID(pid:57,start:timestamp),parent:1,name:"New",path:"",cpuNS:nil,memory:nil)
            let sample = reader.read(Desktop(),observations:Observations(time:start,tasks:[late],audio:[57:.input]))
            XCTAssertTrue(sample.unknownInput)
            XCTAssertTrue(sample.groups[0].input.isEmpty)
        }
    }
    func testUnknownDeviceAndMissingSignals() {
        let reader = Reader()
        let a = reader.read(Desktop(),observations:Observations(tasks:[],windows:nil,audio:[42:.input],camera:nil))
        XCTAssertTrue(a.unknownInput)
        XCTAssertNil(a.camera)
        var t = Timeline()
        XCTAssertEqual(t.accept(a,watches:[]).first?.subject,"Unknown app")
        let b = reader.read(Desktop(),observations:Observations(tasks:nil,windows:nil,audio:nil,camera:nil))
        XCTAssertFalse(b.audioAvailable)
        XCTAssertFalse(b.processAvailable)
        XCTAssertTrue(t.accept(b,watches:[]).isEmpty)
    }
}

extension MonitorTests {
    func testNoJumpToAppBasedOnSimilarName() {
        var t = Timeline()
        let app = group()
        var other = group(audio:.input)
        other.kind = .other
        other.id = "unrelated"
        other.signer = .unknown
        var s = sample(0)
        s.groups = [app,other]
        XCTAssertNil(t.accept(s,watches:[]).first?.signedApp)
        let signedEvent = t.accept(sample(1,group(audio:.input)),watches:[])
        XCTAssertEqual(signedEvent.first?.signedApp,app.signer.stamp)
    }
    func testRiskRulesDoNotDependOnAINameAlone() {
        var g = group(.visible,front:true)
        g.name = "Claude"
        g.signer = .unknown
        XCTAssertNil(g.warning(watches:[]))
        XCTAssertNil(g.backgroundConcern)
        g.front = false
        XCTAssertTrue(g.backgroundConcern?.contains("based on name") == true)
        XCTAssertEqual(g.privacyLevel,"Review privacy access")
        g.name = "WindowServer"
        XCTAssertNotNil(g.warning(watches:[]))
    }
    func testStableWatchAcrossRenameAndChangedSignature() {
        let first = group()
        var renamed = first
        renamed.id = "/Applications/Renamed.app"
        XCTAssertTrue(first.watch.matches(renamed))
        renamed.signer = Signer(apple:false,team:"Other",identifier:"test.app")
        XCTAssertFalse(first.watch.matches(renamed))
        renamed.id = first.id
        XCTAssertNotNil(renamed.warning(watches:[first.watch]))
    }
}

// Identity lookups that have not finished, copies of a running app and
// history files this version cannot read.
extension MonitorTests {
    private final class Gate: @unchecked Sendable {
        private let condition = NSCondition()
        private var opened = false
        func open() { condition.withLock { opened = true; condition.broadcast() } }
        func wait() { condition.withLock { while !opened && condition.wait(until:Date().addingTimeInterval(10)) {} } }
    }
    private func micro(_ seconds: Double) -> UInt64 { UInt64((start.timeIntervalSince1970 + seconds) * 1e6) }
    private func temporaryApp(_ name: String) throws -> (root: URL, main: String, helper: String) {
        let root = URL(fileURLWithPath:Reader.canonicalPath(FileManager.default.temporaryDirectory.path))
            .appendingPathComponent(UUID().uuidString + ".app")
        let mac = root.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at:mac,withIntermediateDirectories:true)
        let plist = ["CFBundleExecutable":"Main","CFBundleName":name,"CFBundleIdentifier":"test.fixture","CFBundlePackageType":"APPL"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:root.appendingPathComponent("Contents/Info.plist"))
        for file in ["Main","Helper"] {
            let url = mac.appendingPathComponent(file)
            try Data("test".utf8).write(to:url)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:url.path)
        }
        return (root,mac.appendingPathComponent("Main").path,mac.appendingPathComponent("Helper").path)
    }
    private func row(_ pid: Int32, _ path: String, started: Double, parent: Int32 = 1) -> RawTask {
        RawTask(id:TaskID(pid:pid,start:micro(started)),parent:parent,name:"worker",path:path,cpuNS:0,memory:0)
    }
    private func read(_ reader: Reader, _ second: Double, _ tasks: [RawTask]) -> Sample {
        reader.read(Desktop(),observations:Observations(time:start.addingTimeInterval(second),uptime:100+second,
                                                        tasks:tasks,windows:[],audio:[:],camera:false))
    }
    private func settled(_ reader: Reader, _ second: Double, _ tasks: [RawTask]) -> Sample {
        let limit = Date().addingTimeInterval(5)
        var sample = read(reader,second,tasks)
        while sample.groups.contains(where:\.checking) && Date() < limit {
            Thread.sleep(forTimeInterval:0.01)
            sample = read(reader,second,tasks)
        }
        XCTAssertFalse(sample.groups.contains(where:\.checking))
        return sample
    }

    func testUnfinishedIdentityCheckIsNotReportedAsUnverified() {
        let gate = Gate()
        defer { gate.open() }
        let reader = Reader { path in
            gate.wait()
            return path.hasPrefix("/usr/") ? Signer(apple:true,team:"",identifier:"com.apple.example") : .unknown
        }
        var t = Timeline()
        t.accept(read(reader,0,[]),watches:[])
        let tasks = [row(60,"/usr/libexec/logd",started:-50),row(61,"/usr/sbin/coreaudiod",started:-50),row(62,"/opt/trustd",started:-50)]
        let early = read(reader,2,tasks)
        XCTAssertEqual(early.groups.filter(\.checking).count,3)
        XCTAssertTrue(early.groups.allSatisfy { $0.descriptor == "Checking identity…" })
        XCTAssertTrue(t.accept(early,watches:[]).isEmpty)
        XCTAssertTrue(t.events.isEmpty)
        gate.open()
        // The real services stay quiet and the impostor is still reported.
        let alerts = t.accept(settled(reader,4,tasks),watches:[])
        XCTAssertEqual(alerts.map(\.title),["Check app identity"])
        XCTAssertEqual(alerts.first?.subject,"trustd")
    }
    func testUninspectedFilesStayUnverifiedInsteadOfPending() {
        let reader = Reader { _ in XCTFail("Must not be inspected"); return .unknown }
        let sample = read(reader,0,[row(60,"/Users/example/Downloads/trustd",started:-5)])
        XCTAssertEqual(sample.groups.map(\.checking),[false])
        XCTAssertNotNil(sample.groups.first?.warning(watches:[]))
    }
    func testHelperIdentifiedBeforeItsMainAppRaisesNoConcern() throws {
        let app = try temporaryApp("Claude")
        let gate = Gate()
        defer { gate.open(); try? FileManager.default.removeItem(at:app.root) }
        let reader = Reader { path in
            if path.hasPrefix("/opt/") { gate.wait() }
            return Signer(apple:false,team:"TEAM",identifier:"test.fixture")
        }
        var t = Timeline()
        t.accept(read(reader,0,[]),watches:[])
        // Blocked lookups fill the queue after the helper, ahead of the main app.
        let tasks = [row(70,app.helper,started:1,parent:71)] + (80..<85).map { row($0,"/opt/slow\($0)",started:1) } + [row(71,app.main,started:1)]
        let early = read(reader,2,tasks)
        let group = try XCTUnwrap(early.groups.first { $0.id == app.root.path })
        XCTAssertTrue(group.helperOnly)
        XCTAssertTrue(group.checking)
        XCTAssertTrue(t.accept(early,watches:[]).isEmpty)
        gate.open()
        let alerts = t.accept(settled(reader,4,tasks),watches:[])
        XCTAssertEqual(alerts.map(\.title),["Review background access"])
    }
    func testWatchedLaunchIsReportedAfterASlowIdentityCheck() throws {
        let app = try temporaryApp("Fixture")
        defer { try? FileManager.default.removeItem(at:app.root) }
        let watch = Watch(path:app.root.path,name:"Fixture",stamp:"TEAM/test.fixture")
        // The app either starts under observation or was already running.
        for (started,title) in [(1.0,"Watched app launched"),(-50,"Already running")] {
            let gate = Gate()
            defer { gate.open() }
            let reader = Reader { _ in gate.wait(); return Signer(apple:false,team:"TEAM",identifier:"test.fixture") }
            let main = row(20,app.main,started:started)
            var t = Timeline()
            t.accept(read(reader,0,[]),watches:[watch])
            for second in [2.0,4,6] { XCTAssertTrue(t.accept(read(reader,second,[main]),watches:[watch]).isEmpty) }
            XCTAssertTrue(t.events.isEmpty)
            gate.open()
            let alerts = t.accept(settled(reader,8,[main]),watches:[watch])
            XCTAssertEqual(t.events.map(\.title),[title])
            XCTAssertEqual(alerts.count,title == "Already running" ? 0 : 1)
            t.accept(read(reader,10,[main]),watches:[watch])
            XCTAssertEqual(t.events.count,1)
        }
    }
    func testCopiesOfARunningAppAreNotRepeatLaunches() {
        var app = group()
        let main = app.members[0]
        func copy(_ pid: Int32, _ started: Double, parent: Int32) -> Member {
            var m = main
            m.id = TaskID(pid:pid,start:micro(started))
            m.parent = parent
            return m
        }
        var t = Timeline()
        func accept(_ second: Double, _ members: [Member]) -> [String] {
            app.members = members
            return t.accept(sample(second,members.isEmpty ? nil : app),watches:[app.watch]).map(\.title)
        }
        XCTAssertTrue(accept(2,[main]).isEmpty)
        XCTAssertEqual(t.events.map(\.title),["Already running"])
        // The app's own copies come and go, listed on either side of the original.
        for i in 0..<4 {
            let child = copy(Int32(50+i),Double(3+i*2),parent:main.id.pid)
            XCTAssertTrue(accept(Double(4+i*2),i % 2 == 0 ? [child,main] : [main,child]).isEmpty)
            XCTAssertTrue(accept(Double(5+i*2),[main]).isEmpty)
        }
        XCTAssertEqual(t.events.count,1)
        // Someone else opening a second instance is a launch. Its exit is not.
        let second = copy(60,13,parent:1)
        XCTAssertEqual(accept(14,[second,main]),["Watched app launched"])
        XCTAssertTrue(accept(15,[second]).isEmpty)
        XCTAssertEqual(t.events.count,2)
        // After a full exit, a helper reopening the app counts as a launch.
        var helper = copy(61,13,parent:1)
        helper.main = false
        XCTAssertTrue(accept(16,[helper]).isEmpty)
        XCTAssertEqual(accept(18,[helper,copy(62,17,parent:61)]),["Watched app launched"])
    }

    @MainActor func testUnreadableHistoryIsSetAsideAndSavingContinues() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = try HistoryStore(folder:folder)
        let exists = { (url: URL) in FileManager.default.fileExists(atPath:url.path) }
        let saved = [Event(Date(),.launch,"Kept","t","d"),Event(Date(),.privacy,"Unfamiliar","t","d")]
        func unfamiliar() throws {
            try store.write(saved)
            let text = try String(contentsOf:store.url,encoding:.utf8).replacingOccurrences(of:"\"Privacy\"",with:"\"FutureCategory\"")
            try text.write(to:store.url,atomically:true,encoding:.utf8)
        }
        // One unfamiliar event costs only that event. Later activity is saved.
        try unfamiliar()
        let monitor = Monitor(arguments:[],folder:folder)
        XCTAssertNil(monitor.storageError)
        XCTAssertTrue(monitor.hasUnreadableHistory)
        XCTAssertEqual(monitor.events.map(\.subject),["Kept"])
        XCTAssertTrue(try String(contentsOf:store.aside,encoding:.utf8).contains("FutureCategory"))
        monitor.ingest(Sample(camera:true))
        XCTAssertEqual(try store.read().map(\.title),["Camera in use","t"])
        // The next launch reads normally. Clear removes both files.
        let next = Monitor(arguments:[],folder:folder)
        XCTAssertEqual(next.events.count,2)
        XCTAssertTrue(next.hasUnreadableHistory)
        next.clear()
        XCTAssertFalse(next.hasUnreadableHistory)
        XCTAssertFalse(exists(store.url) || exists(store.aside))
        // A damaged file recovers too, and expires with the events inside it.
        try Data("not json".utf8).write(to:store.url)
        let damaged = Monitor(arguments:[],folder:folder)
        XCTAssertTrue(damaged.events.isEmpty)
        XCTAssertTrue(damaged.hasUnreadableHistory)
        damaged.ingest(Sample(time:Date().addingTimeInterval(Timeline.lifetime - 60)))
        XCTAssertTrue(exists(store.aside))
        damaged.ingest(Sample(time:Date().addingTimeInterval(Timeline.lifetime + 60)))
        XCTAssertFalse(damaged.hasUnreadableHistory)
        XCTAssertFalse(exists(store.aside))
        // An original that is already past the limit is not kept at all.
        try unfamiliar()
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-Timeline.lifetime - 60)],ofItemAtPath:store.url.path)
        XCTAssertFalse(Monitor(arguments:[],folder:folder).hasUnreadableHistory)
        XCTAssertFalse(exists(store.aside))
    }
}
