import Foundation

enum UploadError: LocalizedError {
    case file, reference, archive, empty
    var errorDescription:String? {
        switch self {
        case .file: return "Choose a readable local file up to 32 MiB."
        case .reference: return "Choose a supported screenshot up to 12 MiB and 20 megapixels."
        case .archive: return "The file is missing a valid HAR log and entries list. Export HTTP requests with bodies included."
        case .empty: return "The selected file is empty."
        }
    }
}

struct ReviewedRequest:Identifiable {
    let id:Int
    let host:String?
    let method:String
    let date:Date?
    let status:Int?
    var frameNumber:String?
    var number:String { frameNumber ?? String(id) }
    var parts = 0
    var formats:Set<String> = []
    var images = [UploadImage]()
    var limited = false
    var missing = false
    var description:String {
        if missing {return "Body unavailable"}
        return formats.sorted().joined(separator:" · ")
    }
}

struct UploadReview {
    static let bodyLimit = 12*1024*1024
    static let archiveLimit = 32*1024*1024
    private(set) var entries = [ReviewedRequest]()
    private(set) var total = 0
    private(set) var archive = false
    private(set) var skipped = 0
    private(set) var truncated = false
    private(set) var imageCount = 0
    private var imageBudget = 120_000_000
    private var nodes = 0
    var matches:Int { entries.flatMap(\.images).filter(\.exact).count }
    var markers:Int { entries.flatMap(\.images).filter(\.markerSeen).count }
    var missing:Int { entries.filter(\.missing).count }
    var limited:Bool { truncated || entries.contains(where:\.limited) }
    var inspected:Int { entries.count - missing }

    // Only the file explicitly selected by the user is opened. Never follow
    // links, filenames or remote image references embedded in a request.
    static func file(_ url:URL) throws -> Data {
        guard url.isFileURL,
              (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
              let handle = try? FileHandle(forReadingFrom:url) else { throw UploadError.file }
        defer {try? handle.close()}
        guard let data = try? handle.read(upToCount:archiveLimit+1),data.count <= archiveLimit else {throw UploadError.file}
        guard !data.isEmpty else {throw UploadError.empty}
        return data
    }

    private typealias Object = [String:Any]
    private static func host(_ raw:String?) -> String? {
        guard let raw,raw.utf8.count < 16384,let url = URLComponents(string:raw),
              ["http","https","ws","wss"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(),!host.isEmpty,host.count <= 253,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [45,46,58,91,93].contains($0) }) else {return nil}
        return host
    }

    init(data:Data,requireArchive:Bool = false,reference:UploadImage.Reference? = nil,
         marker:ScreenMarker? = nil,previews:Bool = false) throws {
        guard data.count <= Self.archiveLimit else {throw UploadError.file}
        guard !data.isEmpty else {throw UploadError.empty}
        let options = Options(reference:reference,marker:marker,previews:previews)
        let json = Self.json(data)
        if let root = json as? Object, let log = root["log"] as? Object,let records = log["entries"] as? [Any] {
            archive = true
            total = records.count
            let iso = ISO8601DateFormatter()
            let fractions = ISO8601DateFormatter()
            fractions.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            for (index,element) in records.prefix(5000).enumerated() {
                if Task.isCancelled {throw CancellationError()}
                guard let record = element as? Object,let request = record["request"] as? Object else {
                    skipped += 1; truncated = true; continue
                }
                let raw = (request["method"] as? String)?.uppercased() ?? ""
                let method = ["POST","PUT","PATCH","DELETE","OPTIONS","GET","HEAD","CONNECT"].contains(raw) ? raw : "HTTP"
                let size = request["bodySize"] as? Int ?? -1
                let post = request["postData"] as? Object
                if let messages = record["_webSocketMessages"] as? [Object] {
                    let host = Self.host(request["url"] as? String)
                    let before = entries.count
                    for (i,message) in messages.enumerated() {
                        guard entries.count < 5000 else { truncated = true; break }
                        guard message["type"] as? String == "send" else {continue}
                        guard let op = message["opcode"] as? Int, op == 1 || op == 2 else {truncated = true;continue}
                        let when = (message["time"] as? Double).flatMap { (0...4102444800).contains($0) ? Date(timeIntervalSince1970:$0) : nil }
                        var item = ReviewedRequest(id:-(entries.count+1),host:host,method:"WS ↑",date:when,status:nil,
                                                   frameNumber:"\(index+1).\(i+1)")
                        if let text = message["data"] as? String {
                            try scanPost(["text":text,"encoding":op == 2 ? "base64":""],size:-1,entry:&item,options:options)
                        }
                        item.missing = item.parts == 0
                        entries.append(item)
                    }
                    if post == nil {if entries.count == before {skipped += 1};continue}
                }
                if entries.count >= 5000 { truncated = true;break }
                if post == nil && (size == 0 || (["GET","HEAD","OPTIONS"].contains(method) && size < 0)) {
                    skipped += 1; continue
                }
                let time = (record["startedDateTime"] as? String).flatMap { $0.count <= 48 ? fractions.date(from:$0) ?? iso.date(from:$0) : nil }
                let status = (record["response"] as? Object)?["status"] as? Int
                var entry = ReviewedRequest(id:index+1,host:Self.host(request["url"] as? String),method:method,date:time,
                                            status:status.flatMap { (100...599).contains($0) ? $0:nil })
                if let post {
                    try scanPost(post,size:size,entry:&entry,options:options)
                }
                entry.missing = entry.parts == 0
                entries.append(entry)
            }
            if records.count > 5000 { truncated = true }
        } else {
            guard !requireArchive, (json as? Object)?["log"] == nil else { throw UploadError.archive }
            total = 1
            var entry = ReviewedRequest(id:1,host:nil,method:"Body",date:nil,status:nil)
            try scan(data,entry:&entry,options:options,depth:0,parsed:json)
            entry.missing = entry.parts == 0
            entries.append(entry)
        }
    }

    private struct Options {
        let reference:UploadImage.Reference?
        let marker:ScreenMarker?
        let previews:Bool
    }
    private static func json(_ data:Data) -> Any? {
        guard let prefix = data.first(where:{ ![9,10,13,32].contains($0) }),prefix == 123 || prefix == 91 else {return nil}
        return try? JSONSerialization.jsonObject(with:data)
    }
    private mutating func scanPost(_ post:Object,size:Int,entry:inout ReviewedRequest,options:Options) throws {
        let encoded = ((post["_encoding"] ?? post["encoding"]) as? String)?.lowercased()
        let mime = (post["mimeType"] as? String)?.lowercased() ?? ""
        if let text = post["text"] as? String,!text.isEmpty {
            if ["[redacted]","<redacted>","[omitted]","<private>"].contains(text.lowercased()) { return }
            if encoded == "base64" {
                if let bytes = Self.base64(text) {
                    try scan(bytes,entry:&entry,options:options,depth:0)
                } else { entry.limited = true }
            } else if let encoded, !["","utf-8","identity"].contains(encoded) {
                entry.limited = true
            } else if mime.hasPrefix("application/x-www-form-urlencoded") {
                let values = text.split(separator:"&",maxSplits:128)
                if values.count > 128 {entry.limited = true}
                for field in values.prefix(128) {
                    guard let start = field.firstIndex(of:"="),
                          let value = field[field.index(after:start)...].removingPercentEncoding else {entry.limited = true;continue}
                    try scan(Data(value.utf8),entry:&entry,options:options,depth:0)
                }
            } else {
                if size > text.utf8.count && !mime.hasPrefix("multipart/") {entry.limited = true}
                try scan(Data(text.utf8),entry:&entry,options:options,depth:0)
            }
        } else if let fields = post["params"] as? [Object] {
            if fields.count > 128 { entry.limited = true }
            for field in fields.prefix(128) {
                guard let value = field["value"] as? String, !value.isEmpty else { entry.limited = true;continue }
                try scanPost(["text":value,"encoding":field["_encoding"] ?? field["encoding"] ?? ""],
                             size:-1,entry:&entry,options:options)
            }
        }
        if mime.hasPrefix("image/") && entry.images.isEmpty {entry.limited = true}
    }

    private static func base64(_ raw:String) -> Data? {
        guard raw.utf8.count <= 4*bodyLimit/3+4096 else { return nil }
        var s = raw.replacingOccurrences(of:"\r",with:"").replacingOccurrences(of:"\n",with:"")
            .replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        if s.count % 4 != 0 { s.append(String(repeating:"=",count:4-s.count%4)) }
        return Data(base64Encoded:s)
    }

    private mutating func embedded(_ text:String,entry:inout ReviewedRequest,options:Options) throws {
        guard text.utf8.count >= 12 else {return}
        let prefix = text.prefix(96)
        let encoded:String
        if prefix.lowercased().hasPrefix("data:"), let split = prefix.firstIndex(of:","),
           prefix[..<split].lowercased().hasSuffix(";base64") {
            encoded = String(text[text.index(after:split)...])
        } else {
            // A plain base64 field has to start with a supported raster signature.
            guard ["iVBORw0KGgo","/9j/","_9j_","R0lGOD","UklGR","AAAA"].contains(where:prefix.hasPrefix) else {return}
            encoded = text
        }
        guard let bytes = Self.base64(encoded),UploadImage.format(bytes) != nil else {
            if prefix.lowercased().hasPrefix("data:image/") {entry.limited = true}
            return
        }
        try addImage(bytes,entry:&entry,options:options)
    }
    private mutating func addImage(_ data:Data,entry:inout ReviewedRequest,options:Options) throws {
        if Task.isCancelled {throw CancellationError()}
        guard imageCount < 64,imageBudget > 0 else {entry.limited = true;return}
        guard let image = autoreleasepool(invoking:{
            UploadImage(data,reference:options.reference,marker:options.marker,keepPreview:options.previews)
        }) else {entry.limited = true;return}
        entry.images.append(image)
        entry.formats.insert(image.format)
        imageCount += 1
        imageBudget -= image.width*image.height
    }
    private mutating func walk(_ value:Any,entry:inout ReviewedRequest,options:Options,depth:Int) throws {
        nodes += 1
        guard depth <= 24, nodes <= 50000 else {entry.limited = true;return}
        if let str = value as? String {
            try embedded(str,entry:&entry,options:options)
        } else if let dict = value as? Object {
            for item in dict.values {
                if nodes > 50000 {entry.limited = true;break}
                try walk(item,entry:&entry,options:options,depth:depth+1)
            }
        } else if let array = value as? [Any] {
            for item in array {
                if nodes > 50000 {entry.limited = true;break}
                try walk(item,entry:&entry,options:options,depth:depth+1)
            }
        }
    }

    private mutating func scan(_ data:Data,entry:inout ReviewedRequest,options:Options,depth:Int,parsed:Any? = nil) throws {
        guard !data.isEmpty, data.count <= Self.bodyLimit, depth < 4 else { entry.limited = true;return }
        entry.parts += 1
        if UploadImage.format(data) != nil {
            try addImage(data,entry:&entry,options:options)
            if entry.images.isEmpty {entry.formats.insert("Undecodable image")}
        } else if let json = parsed ?? Self.json(data) {
            entry.formats.insert("JSON")
            try walk(json,entry:&entry,options:options,depth:0)
        } else if data.starts(with:[45,45]),let eol = data.prefix(160).range(of:Data([13,10])),eol.lowerBound > 2 {
            entry.formats.insert("Multipart")
            let line = Data([13,10])
            let separator = line + data.prefix(upTo:eol.lowerBound)
            var start = eol.upperBound
            var closed = false
            for _ in 0..<128 {
                guard let end = data.range(of:separator,in:start..<data.endIndex),
                      let body = data.range(of:line+line,in:start..<end.lowerBound) else {break}
                try scan(Data(data[body.upperBound..<end.lowerBound]),entry:&entry,options:options,depth:depth+1)
                start = end.upperBound
                if data[start...].starts(with:[45,45]) {closed = true;break}
                guard data[start...].starts(with:line) else {break}
                start += 2
            }
            if !closed {entry.limited = true}
        } else if let text = String(data:data,encoding:.utf8) {
            entry.formats.insert("Text")
            try embedded(text.trimmingCharacters(in:.whitespacesAndNewlines),entry:&entry,options:options)
        } else {
            entry.formats.insert("Unknown binary")
            entry.limited = true
        }
    }
}
