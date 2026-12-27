import Foundation
import Darwin
import SystemProbe

/// Optional local export for cooperating apps only. This never connects to
/// an app or changes its routing. Each authenticated connection supplies a
/// single body copy, without HTTP headers. No request bodies go to disk.
final class ProcessFeed: @unchecked Sendable {
    struct Result:Identifiable {
        let id = UUID()
        let time = Date()
        let bytes:Int
        let summary:String
        let images:[UploadImage]
        let partial:Bool
    }
    enum Status {
        case idle, rejected, unavailable, invalid, received(Result)
    }
    private let member:Member
    private let folder:String
    let path:String
    private let lock = NSLock()
    private var listener:Int32

    init?(_ m:Member) {
        guard m.uid == getuid(),m.stillCurrent else {return nil}
        var name = Array("/private/tmp/macmonitor-export.XXXXXX".utf8CString)
        guard mkdtemp(&name) != nil else {return nil}
        let dir = String(cString:name)
        let socket = dir + "/requests.sock"
        let fd = mm_feed_open(socket)
        guard fd >= 0 else {unlink(socket);rmdir(dir);return nil}
        member = m
        folder = dir
        path = socket
        listener = fd
    }
    func stop() {
        lock.withLock {
            guard listener >= 0 else {return}
            close(listener)
            listener = -1
            unlink(path)
            rmdir(folder)
        }
    }
    deinit {stop()}

    // Called serially on a background task. The kernel checks the connecting
    // PID and UID before any bytes are read. Recheck the process lifetime
    // and image both before accepting and after the completed copy.
    func poll() -> Status {
        guard member.stillCurrent else {stop();return .unavailable}
        let fd = lock.withLock {listener < 0 ? -1 : mm_feed_accept(listener,member.id.pid)}
        if fd == -2 {return .idle}
        if fd == -3 {return .rejected}
        guard fd >= 0 else {return .unavailable}
        defer { close(fd) }
        guard member.stillCurrent else {stop();return .unavailable}
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var bytes = Data()
        var chunk = [UInt8](repeating:0,count:32768)
        while true {
            guard lock.withLock({listener >= 0}),!Task.isCancelled else {return .unavailable}
            if ProcessInfo.processInfo.systemUptime >= deadline {return .invalid}
            let n = recv(fd,&chunk,chunk.count,0)
            if n == 0 {break}
            if n < 0 {
                if errno == EAGAIN || errno == EINTR {usleep(10000);continue}
                return .invalid
            }
            guard bytes.count + n <= 4*1024*1024 else {return .invalid}
            bytes.append(contentsOf:chunk.prefix(n))
        }
        guard !bytes.isEmpty,member.stillCurrent else {return .invalid}
        // No URLs, arbitrary strings, request headers or account data are
        // rendered. Keep only small image previews and fixed type labels.
        guard let review = try? UploadReview(data:bytes,previews:true), !review.archive,
              let entry = review.entries.first else {return .invalid}
        guard member.stillCurrent,lock.withLock({listener >= 0}) else {return .unavailable}
        return .received(Result(bytes:bytes.count,summary:entry.description,
                                images:Array(entry.images.prefix(3)),partial:review.limited || entry.images.count > 3))
    }
}
