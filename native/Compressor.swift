import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ImageFailure: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

struct Variant: Encodable {
    let id: String
    let width: Int
    let height: Int
    let format: String
    let original: Bool
    let bytes: Int
}

struct Preview: Encodable {
    let bytes: Int
    let variants: [Variant]
}

struct EncodedImage {
    let info: Variant
    let data: Data
    let type: UTType
}

func clipboardImage(_ board: NSPasteboard) throws -> Data? {
    guard let items = board.pasteboardItems, items.count == 1, let item = items.first else { return nil }
    if let file = item.string(forType: .fileURL), let url = URL(string: file), url.isFileURL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type) else { return nil }
        return try Data(contentsOf: url)
    }
    let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    for type in [NSPasteboard.PasteboardType.png, jpeg, .tiff] {
        if let data = item.data(forType: type) { return data }
    }
    return nil
}

func compress(_ data: Data) throws -> [EncodedImage] {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          let identifier = CGImageSourceGetType(source) as String? else {
        throw ImageFailure("Could not read the image data.")
    }
    let presets: [(String, Double, Int)] = [
        ("balanced", 0.75, max(width, height)),
        ("high", 0.90, max(width, height)),
        ("small", 0.60, min(1600, max(width, height)))
    ]
    var images = [EncodedImage]()
    var previousLimit = 0
    var bitmap: CGImage?
    for (id, quality, limit) in presets {
        if previousLimit != limit {
            // Apply EXIF orientation before stripping metadata and flatten alpha on white.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
            ]
            guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: scaled.width, height: scaled.height,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw ImageFailure("Could not process the image.")
            }
            let bounds = CGRect(x: 0, y: 0, width: scaled.width, height: scaled.height)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
            context.draw(scaled, in: bounds)
            bitmap = context.makeImage()
            previousLimit = limit
        }
        let encoded = NSMutableData()
        guard let bitmap, let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImageFailure("The JPEG encoder is unavailable.")
        }
        CGImageDestinationAddImage(destination, bitmap, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageFailure("JPEG compression failed.") }
        let useSource = encoded.length >= data.count && [UTType.png.identifier, UTType.jpeg.identifier].contains(identifier)
        let output = useSource ? data : encoded as Data
        let type: UTType = useSource && identifier == UTType.png.identifier ? .png : .jpeg
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        let info = Variant(id: id, width: useSource ? (rotated ? height : width) : bitmap.width,
                           height: useSource ? (rotated ? width : height) : bitmap.height,
                           format: type == .png ? "PNG" : "JPEG", original: useSource, bytes: output.count)
        images.append(EncodedImage(info: info, data: output, type: type))
    }
    return images
}

func copyImage(_ image: EncodedImage, to board: NSPasteboard) throws -> Int {
    let item = NSPasteboardItem()
    guard item.setData(image.data, forType: NSPasteboard.PasteboardType(image.type.identifier)) else {
        throw ImageFailure("Could not prepare the image for the clipboard.")
    }
    board.clearContents()
    guard board.writeObjects([item]) else { throw ImageFailure("Could not copy the image to the clipboard.") }
    return board.changeCount
}
