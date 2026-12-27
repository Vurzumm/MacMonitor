import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Vision

/// Ephemeral visual challenge. Generating it never reads the user's display.
struct ScreenMarker {
    let token = "MM-" + UUID().uuidString
    func image() -> CGImage? {
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(token.utf8)
        qr.correctionLevel = "M"
        guard let output = qr.outputImage else { return nil }
        let code = output.transformed(by:CGAffineTransform(scaleX:8,y:8))
        let bounds = code.extent.insetBy(dx:-32,dy:-32)
        let padded = code.composited(over:CIImage(color:.white).cropped(to:bounds))
        return CIContext(options:[.useSoftwareRenderer:true]).createCGImage(padded,from:bounds)
    }
    func appears(in image:CGImage) -> Bool {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do {
            try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
            // Never retain or navigate to any barcode found in user data.
            return request.results?.contains { $0.payloadStringValue == token } == true
        } catch { return false }
    }
}

struct UploadImage: Identifiable {
    let id = UUID()
    let format: String
    let width: Int
    let height: Int
    let byteCount: Int
    let match: Match
    let markerSeen: Bool
    let preview: CGImage?
    enum Match:String {
        case bytes = "Identical to reference file"
        case pixels = "Matches reference pixels"
        case none = "No exact match"
        case unchecked = "No reference"
    }
    var exact:Bool { match == .bytes || match == .pixels }

    struct Reference {
        fileprivate let data: Data
        fileprivate let image: CGImage
        init(_ input:Data) throws {
            guard let decoded = UploadImage.decode(input) else { throw UploadError.reference }
            data = input
            image = decoded.1
        }
        var size:String { "\(image.width) × \(image.height)" }
    }

    // Only permit raster images. The file extension, MIME and field name
    // are never evidence. Require successful decoding within a pixel budget.
    static func format(_ data:Data) -> String? {
        let bytes = Array(data.prefix(16))
        if bytes.starts(with:[137,80,78,71,13,10,26,10]) {return "PNG"}
        if bytes.starts(with:[255,216,255]) {return "JPEG"}
        if bytes.starts(with:"GIF89a".utf8) || bytes.starts(with:"GIF87a".utf8) {return "GIF"}
        if bytes.starts(with:"RIFF".utf8) && bytes.dropFirst(8).starts(with:"WEBP".utf8) {return "WebP"}
        if bytes.dropFirst(4).starts(with:"ftyp".utf8) {
            switch String(decoding:bytes.dropFirst(8).prefix(4),as:UTF8.self) {
            case "avif","avis":return "AVIF"
            case "mif1","heic","heix","hevc":return "HEIF"
            default:break
            }
        }
        return nil
    }
    static func decode(_ data:Data) -> (String,CGImage)? {
        guard data.count <= UploadReview.bodyLimit,let kind = format(data),
              let source = CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let meta = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = meta[kCGImagePropertyPixelWidth] as? Int, let h = meta[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 16384, h <= 16384, w*h <= 20_000_000,
              let image = CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              image.width == w, image.height == h, CGImageSourceGetStatusAtIndex(source,0) == .statusComplete else { return nil }
        return (kind,image)
    }
    private static func raster(_ image:CGImage, longest:Int? = nil) -> CGContext? {
        let scale = min(1, Double(longest ?? Int.max)/Double(max(image.width,image.height)))
        let w = max(1,Int(Double(image.width)*scale)), h = max(1,Int(Double(image.height)*scale))
        guard let color = CGColorSpace(name:CGColorSpace.sRGB),
              let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                                      space:color,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
        context.setBlendMode(.copy)
        context.interpolationQuality = .high
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        return context
    }
    private static func samePixels(_ a:CGImage,_ b:CGImage) -> Bool {
        guard a.width == b.width,a.height == b.height,let x = raster(a),let y = raster(b),
              let left = x.data,let right = y.data else {return false}
        return withExtendedLifetime((x,y)) { memcmp(left,right,4*a.width*a.height) == 0 }
    }
    init?(_ data:Data, reference:Reference?, marker:ScreenMarker?, keepPreview:Bool) {
        guard let (kind,image) = Self.decode(data) else { return nil }
        format = kind
        width = image.width
        height = image.height
        byteCount = data.count
        if let reference {
            match = data == reference.data ? .bytes : Self.samePixels(image,reference.image) ? .pixels : .none
        } else { match = .unchecked }
        if let marker,let analysis = Self.raster(image,longest:3000)?.makeImage() {
            markerSeen = marker.appears(in:analysis)
        } else { markerSeen = false }
        preview = keepPreview ? Self.raster(image,longest:480)?.makeImage() : nil
    }
}
