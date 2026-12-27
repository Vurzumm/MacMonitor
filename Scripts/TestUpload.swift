// Offline integration fixture. Only generated pixels go to this process's
// disposable loopback server. No camera, display, account or input files.
import Foundation
import CoreGraphics
import ImageIO
import Darwin

// Optional example for an application that explicitly shares a body copy.
// Never supply cookies, HTTP headers, URLs or credentials. Only this
// fixture's generated shapes and text are used here.
func provideCopy(_ data:Data,to path:String) throws {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    guard path.hasPrefix("/private/tmp/macmonitor-export."),path.hasSuffix("/requests.sock"),
          !path.contains(".."),path.utf8.count < MemoryLayout.size(ofValue:address.sun_path) else {
        throw POSIXError(.EINVAL)
    }
    withUnsafeMutableBytes(of:&address.sun_path) { target in target.copyBytes(from:path.utf8) }
    let local = socket(AF_UNIX,SOCK_STREAM,0)
    guard local >= 0 else {throw POSIXError(.EIO)}
    defer {close(local)}
    let connected = withUnsafePointer(to:&address) { raw in
        raw.withMemoryRebound(to:sockaddr.self,capacity:1) { connect(local,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    var uid:uid_t = 0, gid:gid_t = 0, enabled:Int32 = 1
    guard connected == 0, getpeereid(local,&uid,&gid) == 0, uid == getuid(),
          setsockopt(local,SOL_SOCKET,SO_NOSIGPIPE,&enabled,socklen_t(MemoryLayout<Int32>.size)) == 0 else {throw POSIXError(.EACCES)}
    try data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let n = Darwin.send(local,bytes.baseAddress!.advanced(by:offset),bytes.count-offset,0)
            guard n > 0 else {throw POSIXError(.EIO)}
            offset += n
        }
    }
    // Keep the sender alive until the monitor checks the peer identity
    // and closes this one-way channel. Never send a second body on it.
    _ = shutdown(local,SHUT_WR)
    var wait = pollfd(fd:local,events:Int16(POLLIN),revents:0)
    _ = Darwin.poll(&wait,1,3000)
}

func testImage() -> Data {
    let ctx = CGContext(data:nil,width:320,height:180,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red:0.1,green:0.4,blue:0.9,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:320,height:180))
    ctx.setFillColor(red:1,green:1,blue:1,alpha:1)
    ctx.fill(CGRect(x:65,y:45,width:190,height:90))
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(dest,ctx.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(dest))
    return data as Data
}

let fd = socket(AF_INET,SOCK_STREAM,0)
var addr = sockaddr_in()
addr.sin_family = sa_family_t(AF_INET)
addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
addr.sin_addr.s_addr = inet_addr("127.0.0.1")
var len = socklen_t(addr.sin_len)
let bound = withUnsafeMutablePointer(to:&addr) { a in
    a.withMemoryRebound(to:sockaddr.self,capacity:1) { p in
        Darwin.bind(fd,p,len) == 0 && getsockname(fd,p,&len) == 0 && listen(fd,3) == 0
    }
}
guard bound else { fatalError("Loopback unavailable") }
let host = "http://127.0.0.1:" + String(UInt16(bigEndian:addr.sin_port))
let image = testImage()
var exportPath:String?
// The optional long-lived loopback pair lets the isolation test distinguish
// two simultaneous copies of this same executable by actual socket addresses.
var controlPair:(Int32,Int32)?
func pulse(_ pair:(Int32,Int32)) {
    var zeros = [UInt8](repeating:0,count:4096)
    precondition(Darwin.send(pair.0,&zeros,4096,0) == 4096)
    precondition(recv(pair.1,&zeros,4096,MSG_WAITALL) == 4096)
}
if CommandLine.arguments.contains("--control-pair") {
    let client = socket(AF_INET,SOCK_STREAM,0)
    let status = withUnsafeMutablePointer(to:&addr) { a in
        a.withMemoryRebound(to:sockaddr.self,capacity:1) { p in connect(client,p,len) }
    }
    precondition(status == 0)
    let server = accept(fd,nil,nil)
    controlPair = (client,server)
    pulse((client,server))
}
if CommandLine.arguments.contains("--share-copies") {
    print("TestUpload PID \(getpid()) · Open Investigate → Live → Allow copies and paste the local socket path.")
    fflush(stdout)
    guard let path = readLine(),!path.isEmpty else {exit(1)}
    exportPath = path
}
let json = try JSONSerialization.data(withJSONObject:["test":"data:image/png;base64,"+image.base64EncodedString()])
let items = [("application/json",json),("image/png",image),("text/plain",Data("control".utf8))]
let done = DispatchSemaphore(value:0)
DispatchQueue.global().async {
    for (_,data) in items {
        let peer = accept(fd,nil,nil)
        guard peer >= 0 else {return}
        var body = Data()
        var buffer = [UInt8](repeating:0,count:4096)
        while body.count < 65536 {
            let n = recv(peer,&buffer,4096,0)
            if n <= 0 {break}
            body.append(contentsOf:buffer.prefix(n))
            if let sep = body.range(of:Data("\r\n\r\n".utf8)),body.count >= sep.upperBound + data.count {
                precondition(body[sep.upperBound...] == data)
                break
            }
        }
        let response = Data("HTTP/1.1 204 No Content\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8)
        _ = response.withUnsafeBytes { Darwin.send(peer,$0.baseAddress,response.count,0) }
        close(peer)
    }
    close(fd)
    done.signal()
}
let config = URLSessionConfiguration.ephemeral
config.httpCookieStorage = nil
config.urlCredentialStorage = nil
config.connectionProxyDictionary = [:]
config.timeoutIntervalForRequest = 3
let session = URLSession(configuration:config)
var exported = [[String:Any]]()
Thread.sleep(forTimeInterval:1)
for (mime,body) in items {
    let url = URL(string:host+"/fixture")!
    var request = URLRequest(url:url)
    request.httpMethod = "POST"
    request.setValue(mime,forHTTPHeaderField:"Content-Type")
    request.httpBody = body
    let sent = DispatchSemaphore(value:0)
    let date = ISO8601DateFormatter().string(from:Date())
    session.dataTask(with:request) { _,r,e in
        guard e == nil,(r as? HTTPURLResponse)?.statusCode == 204 else {fatalError("Local upload did not complete")}
        sent.signal()
    }.resume()
    precondition(sent.wait(timeout:.now()+5) == .success)
    if let exportPath {try provideCopy(body,to:exportPath)}
    if let controlPair {pulse(controlPair)}
    var post:[String:Any] = ["mimeType":mime]
    if mime == "image/png" {
        post["text"] = body.base64EncodedString()
        post["_encoding"] = "base64"
    } else { post["text"] = String(decoding:body,as:UTF8.self) }
    exported.append(["startedDateTime":date,"request":["url":url.absoluteString,"method":"POST","bodySize":body.count,"postData":post] as [String:Any],"response":["status":204]])
}
precondition(done.wait(timeout:.now()+2) == .success)
if CommandLine.arguments.contains("--fixture") {
    let folder = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
    let archive = try JSONSerialization.data(withJSONObject:["log":["version":"1.2","entries":exported] as [String:Any]])
    try archive.write(to:folder.appendingPathComponent("upload-test.har"))
    try image.write(to:folder.appendingPathComponent("upload-reference.png"))
}
print("Verified three loopback requests including a JSON image, a raw PNG and a text control.")
if exportPath != nil && !CommandLine.arguments.contains("--fixture") {
    print("Press Return to quit the example client.")
    _ = readLine()
}
Thread.sleep(forTimeInterval:1)
