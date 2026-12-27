import XCTest
import Darwin
@testable import MacMonitor

final class NetworkTests:XCTestCase {
    let t = Date(timeIntervalSince1970:1800000000)
    func member(_ pid:Int32 = 45, start:UInt64 = 1800000000000000) -> Member {
        Member(id:TaskID(pid:pid,start:start),parent:33,name:"Worker",path:"/tmp/Worker",cpu:nil,
               memory:nil,signer:.unknown,main:false,audio:nil,uid:getuid())
    }
    func group(_ m:Member,kind:Kind = .app) -> AppGroup {
        AppGroup(id:"g\(m.id.pid)",name:"Fixture",kind:kind,signer:.unknown,members:[m],visibility:.noWindow,front:false)
    }

    func sample(_ n:Int,_ seconds:Double, start:UInt64 = 1800000000000000) -> TrafficSample {
        var s = TrafficSample(observedAt:t.addingTimeInterval(seconds))
        let csv = """
        ,bytes_in,bytes_out,
        Worker.45,\(n),\(n),
        tcp4 10.0.1.1:32<->192.0.2.10:443,\(n),\(n*2),
        tcp4 127.0.0.1:11<->127.0.0.1:22,\(n),\(n*8),
        udp4 *:*<->*:*,\(n),\(n*3),
        Parent.33,\(n),\(n),
        tcp6 ::1.234<->::1.237,\(n),\(n*6),
        tcp6 2001:db8::a.80<->2001:db8::b.123,\(n),\(n*4),
        Other.99,\(n),\(n),
        tcp4 10.0.1.1:33<->192.0.2.11:443,\(n),\(n*7),
        """
        s.parse(csv,members:[member(start:start),member(33)])
        return s
    }
    func testDirectAndRelatedStaySeparateAndIgnoreLoopback() {
        var traffic = TrafficTracker()
        let id = member().id
        traffic.accept(sample(100,0),target:id,lastFrame:nil)
        XCTAssertEqual(traffic.endpoints.count,4)
        XCTAssertEqual(traffic.count(for:id).sent,0)
        traffic.accept(sample(110,3),target:id,lastFrame:t)
        XCTAssertEqual(traffic.count(for:id),NetworkCounter(sent:20,received:10))
        XCTAssertEqual(traffic.count(for:id,related:true).sent,40)
        XCTAssertEqual(traffic.near,20)
        traffic.accept(sample(150,6),target:id,lastFrame:t.addingTimeInterval(-10))
        XCTAssertEqual(traffic.near,20)
        XCTAssertEqual(traffic.count(for:id).sent,100)
    }
    func testNoDeltasAcrossGapExitCounterResetOrPIDReuse() {
        var traffic = TrafficTracker()
        let id = member().id
        for item in [sample(40,0),sample(10,3),sample(50,30),TrafficSample(failure:true,observedAt:t.addingTimeInterval(32)),
                     sample(60,34),TrafficSample(observedAt:t.addingTimeInterval(36)),sample(70,39),
                     sample(80,42,start:id.start+1)] {
            traffic.accept(item,target:id,lastFrame:nil)
        }
        XCTAssertEqual(traffic.count(for:id).sent,0)
        var bad = TrafficSample()
        bad.parse("invalid",members:[member()])
        XCTAssertTrue(bad.failure)
    }
    func testNetworkScopeOnlyAddsExistingParentAndSiblings() {
        let m = member()
        var parent = group(member(33,start:1000))
        parent.members.append(member(51))
        var s = Sample(groups:[group(m),parent,group(member(77))])
        XCTAssertEqual(NetworkScope(m,sample:s).members.map(\.id.pid),[45,33,51])
        s.groups[1].members[0] = member(33,start:m.id.start+1)
        XCTAssertTrue(NetworkScope(m,sample:s).peers.isEmpty)
    }
    func testExactHostBoundariesAndDNSMatch() throws {
        XCTAssertEqual(Investigation.domain(in:"[API.OPENAI.COM:443] chatgpt.com."),["openai.com","chatgpt.com"])
        XCTAssertTrue(Investigation.domain(in:"openai.com.example xopenai.com chatgpt.com.evil alice@openai.com https://bad.example/chatgpt.com").isEmpty)
        let dns = DNSComparison(addresses:["chatgpt.com":["192.0.2.10","2001:db8::b"]])
        let keys = sample(10,0).sockets.keys
        XCTAssertEqual(keys.filter { !dns.matches($0).isEmpty }.count,2)
        XCTAssertFalse(keys.contains { $0.loopback && !dns.matches($0).isEmpty })
    }
    func testHTTPHistoryIdentityAndTiming() throws {
        let m = member()
        var investigation = Investigation(m,minutes:440)
        XCTAssertEqual(investigation.minutes,60)
        let summary = "Task 1 summary for <private> response_status=202 request_bytes=370 response_bytes=100"
        let framework = "/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork"
        func add(_ time:Double, path:String? = nil, pid:Int32 = 45, sender:String? = nil, body:String? = nil) {
            investigation.accept(CaptureLine(timestamp:"",processID:pid,threadID:1,processImagePath:path ?? m.path,
                senderImagePath:sender ?? framework,eventMessage:body ?? summary),at:t.addingTimeInterval(time))
        }
        add(-1)
        add(1,path:"/tmp/Other")
        add(1,pid:36)
        add(1,sender:"/tmp/CFNetwork")
        add(1,body:"Task summary for <private> response_status=202 request_bytes=1")
        add(1,body:"Task summary for <private> response_status=202 other_request_bytes=4 response_bytes=100")
        XCTAssertTrue(investigation.requests.isEmpty)
        add(16)
        add(15)
        add(5)
        add(4)
        investigation.frames = [t.addingTimeInterval(10)]
        investigation.correlate()
        XCTAssertEqual(investigation.requests.map(\.nearFrames),[false,true,true,false])
        XCTAssertEqual(investigation.sent,1480)
        XCTAssertEqual(investigation.received,400)
        add(16,sender:CaptureTracker.framework,body:"-[SCContentFilter initWithDesktopIndependentWindow:]")
        add(19,sender:CaptureTracker.framework,body:"-[SCStream stopCaptureWithCompletionHandler:]")
        XCTAssertEqual(investigation.singleWindowFilters,1)
        XCTAssertEqual(investigation.stops,1)
        XCTAssertEqual(investigation.latestStop,t.addingTimeInterval(19))
        add(25)
        investigation.correlate()
        XCTAssertEqual(investigation.afterStop.count,1)
        investigation.frames += [t.addingTimeInterval(11),t.addingTimeInterval(24)]
        investigation.correlate()
        XCTAssertEqual(investigation.periods.map(\.count),[2,1])
        XCTAssertTrue(investigation.afterStop.isEmpty)
    }
    func testStopGuards() {
        var m = member()
        m.path = "/bin/sleep"
        let system = ProcessTarget(m,in:group(m,kind:.system))
        XCTAssertNil(system.restriction)
        XCTAssertNotNil(system.extraWarning)
        m.uid = getuid()+1
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member(getpid())
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member(1)
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member(start:0)
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member()
        m.uid = 0
        m.path = "/System/Library/anything"
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member()
        m.path = ""
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
        m = member()
        m.uid = nil
        XCTAssertNotNil(ProcessTarget(m,in:group(m)).restriction)
    }
    func testHelperSearchAndPIDSelection() {
        var main = member(42)
        main.main = true
        main.name = "Example"
        var first = member(44),second = member(43)
        first.name = "Background Worker"
        second.name = "Background Worker"
        var app = group(main)
        app.members = [first,main,second]
        func ids(_ query:String) -> [Int32] {
            ProcessTarget.choices(in:app,search:query).map(\.id.pid)
        }
        XCTAssertEqual(ids(""),[42,43,44])
        XCTAssertEqual(ids(" 44 "),[44])
        XCTAssertEqual(ids("background"),[43,44])
        XCTAssertEqual(ids("Example"),[42])
        app.members.removeAll(where:\.main)
        XCTAssertEqual(ids(""),[43,44])
    }
    func testStopFeedbackNeverEscalatesAutomatically() {
        let m = member()
        let target = ProcessTarget(m,in:group(m))
        let current = RawTask(id:m.id,parent:1,name:m.name,path:m.path,cpuNS:nil,memory:nil,uid:getuid())
        let other = RawTask(id:TaskID(pid:90,start:m.id.start+10),parent:1,name:m.name,path:m.path,cpuNS:nil,memory:nil,uid:getuid())
        XCTAssertTrue(target.result(after:.stop,tasks:[current]).retry)
        XCTAssertFalse(target.result(after:.force,tasks:[current]).retry)
        XCTAssertFalse(target.result(after:.stop,tasks:nil).retry)
        XCTAssertTrue(target.result(after:.stop,tasks:[other]).message.contains("newer instance"))
        XCTAssertFalse(target.result(after:.stop,tasks:[]).retry)
    }
    func testBlockedMetadataDoesNotBlockOtherProcesses() {
        let gate = DispatchSemaphore(value:0)
        let reader = Reader { path in
            if path == "/tmp/Slow" { _ = gate.wait(timeout:.now() + 4) }
            return Signer(apple:false,team:"FIXTURE",identifier:"example")
        }
        defer { gate.signal() }
        func row(_ pid:Int32,_ path:String) -> RawTask {
            RawTask(id:TaskID(pid:pid,start:100),parent:1,name:"worker",path:path,cpuNS:0,memory:0)
        }
        let good = row(60,"/tmp/Fast")
        _ = reader.read(Desktop(),observations:Observations(tasks:[good]))
        let start = Date()
        let s = reader.read(Desktop(),observations:Observations(tasks:[
            good,row(61,"/tmp/Slow"),row(62,"/Users/example/Documents/Test.app/Contents/MacOS/Test"),
            row(63,"/Volumes/Remote/Worker"),row(64,"/tmp/Fast2")]))
        XCTAssertLessThan(Date().timeIntervalSince(start),1)
        XCTAssertEqual(s.total,5)
        let verified = s.groups.filter(\.signer.trusted).flatMap(\.members).map(\.id.pid)
        XCTAssertEqual(Set(verified),[60,64])
    }
}
