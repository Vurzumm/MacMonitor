import Foundation
import Darwin
import SystemProbe

extension Member {
    static func current(_ pid:Int32) -> Member? {
        var row = MMTask()
        guard mm_single_task(pid,&row) == 1 else {return nil}
        let path = String(cString:mm_path(&row))
        return Member(id:TaskID(pid:pid,start:row.startUS),parent:row.parent,
                      name:(path as NSString).lastPathComponent,path:path,cpu:nil,memory:nil,
                      signer:.unknown,main:false,audio:nil,uid:row.uid)
    }
    var stillCurrent:Bool {
        guard let now = Self.current(id.pid) else {return false}
        return now.id == id && now.path == path && now.uid == uid
    }
}

// Optional, user-initiated forward lookups only. No observed address,
// application name or other evidence is ever passed to the resolver.
struct DNSComparison {
    static let names = ["chatgpt.com","chat.openai.com","api.openai.com"]
    var addresses = [String:Set<String>]()
    var time = Date()
    static func resolve() -> DNSComparison {
        var comparison = DNSComparison()
        for name in names {
            var head: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(name,nil,nil,&head) == 0, let head else {continue}
            defer { freeaddrinfo(head) }
            var cursor: UnsafeMutablePointer<addrinfo>? = head
            while let item = cursor?.pointee {
                cursor = item.ai_next
                var buffer = [CChar](repeating:0,count:Int(NI_MAXHOST))
                if getnameinfo(item.ai_addr,item.ai_addrlen,&buffer,socklen_t(buffer.count),nil,0,NI_NUMERICHOST) == 0 {
                    comparison.addresses[name,default:[]].insert(String(cString:buffer))
                }
            }
        }
        comparison.time = Date()
        return comparison
    }
    func matches(_ flow:FlowKey) -> [String] {
        Self.names.filter { addresses[$0]?.contains(flow.address) == true }
    }
}

struct NetworkScope {
    let target: Member
    var peers: [Member] = []
    var parent: Member?
    var members: [Member] { [target] + peers }
    init(only member:Member) {target = member}
    init(_ target:Member,sample:Sample) {
        self.target = target
        guard let group = sample.groups.first(where:{ $0.members.contains(where: { $0.id == target.id }) }) else {return}
        var related = group.members
        if let p = sample.groups.first(where:{ $0.kind == .app && $0.members.contains(where: { $0.id.pid == target.parent }) }),
           let main = p.members.first(where:{ $0.id.pid == target.parent }), main.id.start > 0, main.id.start <= target.id.start {
            parent = main
            // The parent and its verified siblings are context only. Their
            // network bytes never count toward the selected process.
            if p.id != group.id { related += p.members }
        }
        peers = related.filter { $0.id != target.id && $0.id.pid > 1 && $0.id.start > 0 }
    }
}

struct FlowKey: Hashable {
    let id: TaskID
    let socket: String
    var remote: String { String(socket.components(separatedBy:"<->").last ?? "") }
    var address: String {
        if remote.hasPrefix("["),let end = remote.firstIndex(of:"]") { return String(remote.dropFirst().prefix(upTo:end)) }
        let separator: Character = socket.hasPrefix("tcp6 ") || socket.hasPrefix("udp6 ") ? "." : ":"
        guard let end = remote.lastIndex(of:separator) else { return remote }
        return String(remote[..<end])
    }
    var loopback: Bool {
        address.hasPrefix("127.") || address == "::1" || address.hasPrefix("::ffff:127.")
    }
}
struct NetworkCounter: Equatable {
    var sent: UInt64 = 0
    var received: UInt64 = 0
    mutating func add(_ other:NetworkCounter) {
        sent += other.sent
        received += other.received
    }
}
struct TrafficSample {
    var sockets: [FlowKey:NetworkCounter] = [:]
    var failure = false
    var observedAt = Date()
    var owners = [TaskID:String]()

    mutating func parse(_ csv:String, members:[Member]) {
        let lines = csv.split(whereSeparator:\.isNewline)
        guard let first = lines.first else {failure = true; return}
        let fields = first.split(separator:",",omittingEmptySubsequences:false)
        guard let up = fields.firstIndex(of:"bytes_out"), let down = fields.firstIndex(of:"bytes_in") else {
            failure = true
            return
        }
        var current: TaskID?
        for row in lines.dropFirst() {
            let values = row.split(separator:",", omittingEmptySubsequences:false)
            guard values.count > max(up,down) else {current = nil; continue}
            let label = String(values[0]).trimmingCharacters(in:.whitespaces)
            guard label.contains("<->") else {
                current = nil
                if let last = label.split(separator:".").last, let pid = Int32(last),
                   let match = members.first(where:{ $0.id.pid == pid }) {
                    current = match.id
                    owners[match.id] = match.name
                }
                continue
            }
            guard let current, ["tcp4 ","tcp6 ","udp4 ","udp6 "].contains(where:label.hasPrefix),
                  let sent = UInt64(values[up]),let received = UInt64(values[down]) else {continue}
            let parts = label.components(separatedBy:"<->")
            guard parts.count == 2, !parts[1].isEmpty, !parts[1].hasPrefix("*"), !parts[1].hasPrefix("0.0.0.0:") else {continue}
            sockets[FlowKey(id:current,socket:label)] = NetworkCounter(sent:sent,received:received)
        }
    }

    static func read(_ scope:NetworkScope) -> TrafficSample {
        var sample = TrafficSample()
        // nettop accepts at most 20 PID selectors per invocation. No DNS
        // queries, packet capture or destination probes. Never run unfiltered.
        let members = scope.members.filter(\.stillCurrent)
        guard members.first?.id == scope.target.id else {sample.failure = true; return sample}
        for offset in stride(from:0,to:members.count,by:20) {
            let batch = Array(members.dropFirst(offset).prefix(20))
            let task = Process()
            let pipe = Pipe()
            task.executableURL = URL(fileURLWithPath:"/usr/bin/nettop")
            task.arguments = ["-n","-L","1","-J","bytes_in,bytes_out"] + batch.flatMap { ["-p",String($0.id.pid)] }
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            task.standardInput = FileHandle.nullDevice
            do { try task.run() } catch { sample.failure = true; break }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            if task.terminationStatus != 0 {sample.failure = true;break}
            sample.parse(String(decoding:data,as:UTF8.self),members:batch)
        }
        let valid = Set(members.filter(\.stillCurrent).map(\.id))
        sample.sockets = sample.sockets.filter { valid.contains($0.key.id) }
        if !valid.contains(scope.target.id) { return TrafficSample(failure:true) }
        sample.observedAt = Date()
        return sample
    }
}

struct TrafficTracker {
    var last: TrafficSample?
    var totals = [FlowKey:NetworkCounter]()
    var observed = Set<FlowKey>()
    var near: UInt64 = 0
    var intervals = 0
    var since: Date?
    mutating func accept(_ s:TrafficSample, target:TaskID, lastFrame:Date?) {
        defer { last = s }
        if since == nil && !s.failure { since = s.observedAt }
        if !s.failure {
            if observed.count + s.sockets.keys.filter({ !observed.contains($0) }).count > 2000 {
                totals.removeAll()
                observed.removeAll()
                intervals = 0
                near = 0
                since = s.observedAt
                last = nil
            }
            observed.formUnion(s.sockets.keys.prefix(2000))
        }
        guard let prior = last, !prior.failure, !s.failure,
              (0...12).contains(s.observedAt.timeIntervalSince(prior.observedAt)) else {return}
        intervals += 1
        for (key,now) in s.sockets where observed.contains(key) {
            // Never count pre-existing traffic, first sightings, decreases or
            // a reused PID as bytes sent under observation.
            guard let before = prior.sockets[key], now.sent >= before.sent, now.received >= before.received else {continue}
            let delta = NetworkCounter(sent:now.sent-before.sent,received:now.received-before.received)
            if delta.sent != 0 || delta.received != 0 { totals[key,default:NetworkCounter()].add(delta) }
            if key.id == target, !key.loopback, let lastFrame,
               lastFrame >= prior.observedAt.addingTimeInterval(-5), lastFrame <= s.observedAt { near += delta.sent }
        }
    }
    func count(for target:TaskID, related:Bool = false) -> NetworkCounter {
        var counter = NetworkCounter()
        for (key,value) in totals where (key.id != target) == related && !key.loopback {
            counter.add(value)
        }
        return counter
    }
    var endpoints: [FlowKey] {
        observed.sorted {
            let a = totals[$0]?.sent ?? 0, b = totals[$1]?.sent ?? 0
            if a != b {return a > b}
            if $0.id.pid != $1.id.pid {return $0.id.pid < $1.id.pid}
            return $0.socket < $1.socket
        }
    }
}
