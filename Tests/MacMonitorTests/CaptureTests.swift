import XCTest
@testable import MacMonitor

final class CaptureTests:XCTestCase {
    let epoch = Date(timeIntervalSince1970:1800000000)
    let path = "/Applications/Test.app/Contents/MacOS/Source"
    let id = TaskID(pid:42,start:1799999999000000)
    var tracker = CaptureTracker()
    func line(_ dt:Double,_ message:String,system:Bool = true,thread:UInt64 = 31,sender:String? = nil) {
        let source = system ? CaptureTracker.daemon : CaptureTracker.framework
        let item = CaptureLine(timestamp:"",processID:system ? 10:42,threadID:thread,
            processImagePath:system ? CaptureTracker.daemon : path,senderImagePath:sender ?? source,
            eventMessage:" [INFO] " + message)
        tracker.consume(item,at:epoch.addingTimeInterval(dt))
    }
    func start(_ pid:Int=42, type:Int=0, thread:UInt64=31, sender:String?=nil) {
        line(0,"-[SCStream addStreamOutput:type:sampleHandlerQueue:error:]:824 0xaaa streamID=<private> type=\(type)",system:false,sender:sender)
        line(0.1,"-[SCStream startCaptureWithCompletionHandler:]:939 0xaaa streamID=<private>",system:false,sender:sender)
        line(0.2,"-[SCCaptureSession hasScreenCaptureBackgroundMode:]:123 clientProcessPID=\(pid) hasScreenCapture=0")
        line(0.3,"-[SCCaptureSession startWithCompletionHandler:]:123 session=0x100 streamID=<private>",thread:thread)
    }
    func health(_ dt:Double,_ count:Int=10,clock:Double?=nil) {
        line(dt,"-[SCCaptureSession setupHealthMonitor]_block_invoke:1504 Health: captureSession=0x100 streamID=<private> screenframeCount=\(count) _screenTimeSeconds=\(clock ?? dt)")
    }
    func snapshot(_ dt:Double,_ state:Visibility = .visible, identity:TaskID?=nil, file:String?=nil) -> Sample {
        var s = Sample(time:epoch.addingTimeInterval(dt),uptime:dt)
        let m = Member(id:identity ?? id,parent:1,name:"Source",path:file ?? path,cpu:0,memory:100,
                       signer:.unknown,main:state != .exited,audio:nil)
        s.groups = [AppGroup(id:"test",name:"Test",kind:.app,signer:.unknown,members:[m],visibility:state,front:false)]
        s.capture = tracker.snapshot(s,status:"Listening")
        s.groups[0].screens = Array(s.capture.reports.values)
        return s
    }
    func testStartIsNotActivityAndStaleSamplesExpire() {
        start()
        XCTAssertFalse(snapshot(0.5).capture.active)
        health(1,0)
        XCTAssertFalse(snapshot(1).capture.active)
        health(3)
        XCTAssertEqual(snapshot(4).capture.reports[id]?.state,.frames)
        XCTAssertFalse(snapshot(13).capture.active)
    }
    func testNoAttributionFromTimingNameOrWrongSender() {
        for mode in 0..<4 {
            tracker = CaptureTracker()
            switch mode {
            case 0: start(81)
            case 1: start(type:1)
            case 2: start(thread:9)
            default: start(sender:"/tmp/ScreenCaptureKit")
            }
            health(1)
            let s = snapshot(1.2)
            XCTAssertTrue(s.capture.unknown)
            XCTAssertTrue(s.capture.reports.isEmpty)
            var timeline = Timeline()
            XCTAssertEqual(timeline.accept(s,watches:[]).first?.subject,"Unknown app")
            XCTAssertTrue(timeline.accept(s,watches:[]).isEmpty)
        }
    }
    func testReuseAndPathMismatchBecomeUnknown() {
        start()
        health(1)
        XCTAssertTrue(snapshot(1.5,identity:TaskID(pid:42,start:1800000000900000)).capture.unknown)
        XCTAssertTrue(snapshot(1.6,file:"/tmp/Source").capture.unknown)
    }
    func testSuspendedAndStoppedStreamsCannotProducePostExitAlert() {
        start()
        health(1)
        line(2,"_SCStream_UpdateAndHandleFrameStatus:12 Update stream frame status to suspended due to frameStatus=4",system:false)
        health(6,1)
        let s = snapshot(7,.exited)
        XCTAssertEqual(s.capture.reports[id]?.state,.suspended)
        XCTAssertFalse(s.capture.active)
        var timeline = Timeline()
        XCTAssertTrue(timeline.accept(s,watches:[]).isEmpty)
        line(8,"-[SCStream stopCaptureWithCompletionHandler:]:123 0xaaa streamID=<private>",system:false)
        XCTAssertTrue(snapshot(9).capture.reports.isEmpty)
    }
    func testCompleteFrameIntervalRequiredAfterExitAndAlertOnce() {
        var timeline = Timeline()
        start()
        health(1)
        XCTAssertEqual(timeline.accept(snapshot(1.5),watches:[]).count,1)
        XCTAssertTrue(timeline.accept(snapshot(3,.exited),watches:[]).isEmpty)
        health(6)
        XCTAssertTrue(timeline.accept(snapshot(6,.exited),watches:[]).isEmpty)
        health(11)
        let alert = timeline.accept(snapshot(11.2,.exited),watches:[])
        XCTAssertEqual(alert.map(\.title),["Screen frames after app exit"])
        health(16)
        XCTAssertTrue(timeline.accept(snapshot(16.2,.exited),watches:[]).isEmpty)
        line(17,"-[SCCaptureSession stopAndInvalidateWithStreamData:userStopped:stopSource:completionHandler:]:1287 session=0x100")
        XCTAssertFalse(snapshot(18).capture.active)
    }
    func testNoProgressAndUnknownSessionReuse() {
        start()
        health(1)
        XCTAssertTrue(snapshot(2).capture.active)
        health(6,3,clock:1)
        XCTAssertFalse(snapshot(7).capture.active)
        line(8,"-[SCCaptureSession startWithCompletionHandler:]:123 session=0x100 streamID=<private>")
        health(9)
        XCTAssertTrue(snapshot(10).capture.unknown)
    }
}
