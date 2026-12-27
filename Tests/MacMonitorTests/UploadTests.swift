import XCTest
import CoreGraphics
import ImageIO
@testable import MacMonitor

final class UploadTests:XCTestCase {
    typealias Obj = [String:Any]
    func image(_ color:CGFloat = 0.5) -> CGImage {
        let ctx = CGContext(data:nil,width:320,height:240,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red:0.55,green:color,blue:0.25,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:320,height:240))
        return ctx.makeImage()!
    }
    func encode(_ image:CGImage,as type:String = "public.png",info:[CFString:Any] = [:]) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data,type as CFString,1,nil)!
        CGImageDestinationAddImage(dest,image,info as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }
    func record(_ post:Obj?,url:String = "https://alice:secret@file.example/private?key=private",response:String = "") -> Obj {
        var req:Obj = ["method":"POST","url":url,"bodySize":-1,"headers":[["name":"Cookie","value":"test"]]]
        if let post {req["postData"] = post}
        return ["startedDateTime":"2026-12-26T20:14:10.123Z","request":req,"response":["status":202,"content":["text":response,"mimeType":"image/png"] as Obj] as Obj]
    }
    func archive(_ entries:[Obj]) throws -> Data {
        try JSONSerialization.data(withJSONObject:["log":["version":"1.2","entries":entries] as Obj])
    }
    func testResponseAndSensitiveURLFieldsIgnored() throws {
        let png = encode(image())
        let report = try UploadReview(data:archive([record(["text":"hello"],response:png.base64EncodedString()),
                    record(nil,response:png.base64EncodedString()),record(["text":"[REDACTED]"])]))
        XCTAssertEqual(report.imageCount,0)
        XCTAssertEqual(report.entries.first?.host,"file.example")
        XCTAssertNotNil(report.entries.first?.date)
        XCTAssertEqual(report.entries.first?.status,202)
        XCTAssertEqual(report.inspected,1)
        XCTAssertEqual(report.missing,2)
        XCTAssertFalse(String(describing:report).contains("secret"))
        XCTAssertFalse(String(describing:report).contains("private"))
    }
    func testReferencesAndNestedJSON() throws {
        let png = encode(image())
        let ref = try UploadImage.Reference(png)
        let text = try JSONSerialization.data(withJSONObject:["input":[["item":"data:image/png;base64,"+png.base64EncodedString()]]])
        let entries = [record(["text":String(decoding:text,as:UTF8.self)]),record(["text":png.base64EncodedString(),"_encoding":"base64"]),
                       record(["text":encode(image(0.9)).base64EncodedString()])]
        let report = try UploadReview(data:archive(entries),reference:ref,previews:true)
        XCTAssertEqual(report.imageCount,3)
        XCTAssertEqual(report.matches,2)
        XCTAssertEqual(report.entries.first?.images.first?.match,.bytes)
        XCTAssertNotNil(report.entries.first?.images.first?.preview)
        XCTAssertEqual(report.entries.last?.images.first?.match,UploadImage.Match.none)
    }
    func testPixelMatchAfterMetadataChange() throws {
        let original = image()
        let png = encode(original)
        let other = encode(original,info:[kCGImagePropertyPNGDictionary:[kCGImagePropertyPNGDescription:"fixture"]])
        XCTAssertNotEqual(png,other)
        let review = try UploadReview(data:other,reference:UploadImage.Reference(png))
        XCTAssertFalse(review.archive)
        XCTAssertEqual(review.entries.first?.images.first?.match,.pixels)
        XCTAssertNil(review.entries.first?.images.first?.preview)
    }
    func testMultipartAndParameters() throws {
        let png = encode(image())
        let body = Data("--boundary\r\nContent-Type: image/jpeg\r\n\r\n".utf8) + png + Data("\r\n--boundary--\r\n".utf8)
        let archive = try archive([record(["text":body.base64EncodedString(),"encoding":"base64"]),
                                  record(["params":[["value":png.base64EncodedString()],["fileName":"unread"]]])])
        let report = try UploadReview(data:archive)
        XCTAssertEqual(report.imageCount,2)
        XCTAssertEqual(report.entries.first?.images.first?.format,"PNG")
        XCTAssertTrue(report.limited)
    }
    func testOnlyOutboundWebSocketMessages() throws {
        let png = encode(image()).base64EncodedString()
        var row = record(nil,url:"wss://test.example/socket?token=hidden")
        row["_webSocketMessages"] = [
            ["type":"receive","opcode":2,"data":png] as Obj,
            ["type":"send","opcode":1,"data":"{\"image\":\"\(png)\"}"] as Obj,
            ["type":"send","opcode":2,"data":png,"time":1800000000] as Obj,
            ["type":"unknown","opcode":2,"data":png] as Obj
        ]
        let report = try UploadReview(data:archive([row]))
        XCTAssertEqual(report.imageCount,2)
        XCTAssertEqual(report.entries.map(\.number),["1.2","1.3"])
        XCTAssertEqual(report.entries.last?.host,"test.example")
        XCTAssertNil(report.entries.last?.status)
        XCTAssertEqual(report.entries.last?.date,Date(timeIntervalSince1970:1800000000))
    }
    func testURLEncodedForm() throws {
        let png = encode(image()).base64EncodedString().addingPercentEncoding(withAllowedCharacters:.alphanumerics)!
        let row = record(["mimeType":"application/x-www-form-urlencoded","text":"test=data%3Aimage%2Fpng%3Bbase64%2C\(png)"])
        let report = try UploadReview(data:archive([row]))
        XCTAssertEqual(report.imageCount,1)
    }
    func testNoMatchFromNameDimensionsOrMIME() throws {
        let raw = Data([137,80,78,71,13,10,26,10,2,4,6])
        let bad = try UploadReview(data:archive([record(["mimeType":"image/png","text":"fake"]),
                record(["mimeType":"image/png","text":raw.base64EncodedString(),"encoding":"base64"]),
                record(["params":[["name":"screenshot","fileName":"screenshot.png"]]]),
                record(["text":"{\"screen\":\"https://example.org/a.png\"}"])]))
        XCTAssertEqual(bad.imageCount,0)
        XCTAssertTrue(bad.limited)
        XCTAssertThrowsError(try UploadImage.Reference(raw))
    }
    func testArchiveBoundariesAndUnreadableFiles() throws {
        let malformed = Data("{\"log\":{\"bad\":1}}".utf8)
        XCTAssertThrowsError(try UploadReview(data:malformed))
        XCTAssertThrowsError(try UploadReview(data:Data("broken".utf8),requireArchive:true))
        XCTAssertThrowsError(try UploadReview(data:Data()))
        XCTAssertThrowsError(try UploadReview.file(URL(string:"https://example.com/")!))
        let report = try UploadReview(data:Data(repeating:0,count:UploadReview.bodyLimit+1))
        XCTAssertTrue(report.limited)
        XCTAssertEqual(report.inspected,0)
        XCTAssertThrowsError(try UploadReview(data:Data(repeating:0,count:UploadReview.archiveLimit+1)))
    }
    func testFrameSetupDoesNotCountAsCapture() {
        let member = Member(id:TaskID(pid:40,start:100),parent:10,name:"Test",path:"/test",
                            cpu:nil,memory:nil,signer:.unknown,main:true,audio:nil)
        var h = Investigation(member,minutes:15)
        for event in ["-[SCStream initWithFilter:configuration:delegate:]", "+[SCScreenshotManager captureImageWithFilter:configuration:completionHandler:]"] {
            h.accept(CaptureLine(timestamp:"",processID:40,threadID:1,processImagePath:member.path,
                                 senderImagePath:CaptureTracker.framework,eventMessage:event),at:Date())
        }
        XCTAssertEqual(h.streamSetups,1)
        XCTAssertEqual(h.screenshotCalls,1)
        XCTAssertEqual(h.starts,0)
        XCTAssertTrue(h.frames.isEmpty)
    }
#if LIVE_CONTROL_TEST
    func testResizedJPEGWithUniqueScreenPattern() throws {
        let marker = ScreenMarker()
        let code = try XCTUnwrap(marker.image())
        let ctx = CGContext(data:nil,width:1200,height:760,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image(),in:CGRect(x:0,y:0,width:1200,height:760))
        ctx.draw(code,in:CGRect(x:535,y:142,width:211,height:211))
        let jpeg = encode(ctx.makeImage()!,as:"public.jpeg",info:[kCGImageDestinationLossyCompressionQuality:0.78])
        let report = try UploadReview(data:jpeg,reference:UploadImage.Reference(encode(code)),marker:marker)
        XCTAssertEqual(report.matches,0)
        XCTAssertEqual(report.markers,1)
        XCTAssertEqual(try UploadReview(data:jpeg,marker:ScreenMarker()).markers,0)
    }
#endif
}
