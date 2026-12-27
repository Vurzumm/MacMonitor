#if LIVE_SCREEN_TEST
import XCTest
@testable import MacMonitor

final class LiveScreenTests:XCTestCase {
    // No other screen content is accessible to the fixture. Its only SCWindow
    // match must be owned by its PID and have the ID of its own blank tile.
    func testScreenHelperOutlivesController() throws {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = root.appendingPathComponent(".build/Screen Tile.app")
        let path = bundle.appendingPathComponent("Contents/MacOS/ScreenTile")
        let helper = path.path + "Helper"
        let observer = CaptureObserver()
        observer.start()
        defer { observer.stop() }
        Thread.sleep(forTimeInterval:0.6)
        // The two local test executables are ad hoc signed. Inject a shared
        // test team only for these two paths. Everything else comes from macOS.
        let reader = Reader { p in
            guard [path.path,helper].contains(p) else { return .unknown }
            return Signer(apple:false,team:"FIXTURE",identifier:URL(fileURLWithPath:p).lastPathComponent)
        }
        let process = Process()
        process.executableURL = path
        process.arguments = ["--controller"]
        try process.run()
        let start = Date()
        var states = Set<String>()
        var alerts = [Event]()
        var timeline = Timeline()
        var seen = false
        while Date().timeIntervalSince(start) < 29 {
            let tasks = try XCTUnwrap(Probe.tasks()).filter { $0.path == helper || $0.path == path.path }
            var sample = reader.read(Desktop(),observations:Observations(tasks:tasks,windows:Probe.visible(),audio:[:],camera:nil))
            observer.attach(&sample)
            let emitted = timeline.accept(sample,watches:[]).filter { $0.category == .privacy }
            alerts += emitted
            for event in emitted { print("Observed",event.subject,event.title) }
            if let g = sample.groups.first, g.hasFrames {
                if states.insert(g.visibility.rawValue).inserted { print("Real screen signal:",g.visibility.rawValue) }
                XCTAssertEqual(g.screens.first?.name,"ScreenTileHelper")
                XCTAssertEqual(g.screens.first?.pid,tasks.first(where:{ $0.path == helper })?.id.pid)
                seen = true
            }
            if !process.isRunning && tasks.isEmpty { break }
            Thread.sleep(forTimeInterval:0.45)
        }
        XCTAssertTrue(seen)
        XCTAssertTrue(states.contains(Visibility.visible.rawValue))
        XCTAssertTrue(states.contains(Visibility.noWindow.rawValue))
        XCTAssertTrue(states.contains(Visibility.exited.rawValue))
        let post = alerts.filter { $0.title == "Screen frames after app exit" }
        XCTAssertEqual(post.count,1)
        XCTAssertEqual(post.first?.subject,"Screen Tile")
        XCTAssertTrue(post.first?.detail.contains("ScreenTileHelper") == true)
        XCTAssertTrue(timeline.events.contains { $0.category == .privacy && $0.end != nil })
        XCTAssertFalse(process.isRunning)
    }
}
#endif
