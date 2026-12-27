import Foundation
import SystemProbe
import AppKit

struct TaskID: Hashable {
    let pid: Int32
    let start: UInt64
}

struct RawTask {
    let id: TaskID
    let parent: Int32
    let name: String
    let path: String
    let cpuNS: UInt64?
    let memory: UInt64?
    var uid: UInt32? = nil
}

struct Signer: Equatable {
    let apple: Bool
    let team: String
    let identifier: String
    static let unknown = Signer(apple: false, team: "", identifier: "")
    static func read(_ path: String) -> Signer {
        guard !path.isEmpty else { return .unknown }
        var s = mm_identity(path)
        return Signer(apple: s.apple != 0, team: s.signedTeam != 0 ? String(cString: mm_team(&s)) : "",
                      identifier: String(cString: mm_identifier(&s)))
    }
    var label: String { apple ? "Apple" : (team.isEmpty ? "Unverified publisher" : "Developer team " + team) }
    var trusted: Bool { apple || !team.isEmpty }
    var stamp: String { (apple ? "Apple" : team) + "/" + identifier }
}

enum Probe {
    static func tasks() -> [RawTask]? {
        var n = 0
        guard let base = mm_tasks(&n) else { return nil }
        defer { free(base) }
        return (0..<n).map { i in
            let t = base.advanced(by: i)
            return RawTask(id: TaskID(pid: t.pointee.pid, start: t.pointee.startUS), parent: t.pointee.parent,
                           name: String(cString: mm_name(t)), path: String(cString: mm_path(t)),
                           cpuNS: t.pointee.hasUsage == 1 ? t.pointee.cpuNS : nil,
                           memory: t.pointee.hasUsage == 1 ? t.pointee.bytes : nil,uid:t.pointee.uid)
        }
    }

    static func visible() -> Set<Int32>? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] else { return nil }
        return Set(windows.compactMap { w -> Int32? in
            guard w[kCGWindowLayer as String] as? Int == 0,
                  let bounds = w[kCGWindowBounds as String] as? [String:Double],
                  (bounds["Width"] ?? 0) >= 60, (bounds["Height"] ?? 0) >= 40,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return w[kCGWindowOwnerPID as String] as? Int32
        })
    }

    static func audio() -> [MMInput]? {
        var items = [MMInput](repeating: MMInput(), count: 256)
        let n = mm_inputs(&items,256)
        return n < 0 ? nil : Array(items.prefix(Int(n)))
    }
}
