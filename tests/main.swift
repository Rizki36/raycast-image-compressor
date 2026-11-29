import AppKit
import ImageIO
import UniformTypeIdentifiers

// A private pasteboard exercises Finder and screenshot representations without replacing the user's clipboard.
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
func expect(_ value: Bool, _ label: String) throws {
    guard value else { throw ImageFailure("Failed: " + label) }
}
func fixture(_ width: Int, _ height: Int) -> Data {
    let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // The left margin is transparent. A fine-grained pattern exercises lossy encoders.
    var seed: UInt32 = 17
    let pixels = bitmap.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        for x in 0..<width where x >= 16 {
            seed = seed &* 1664525 &+ 1013904223
            let i = y * bitmap.bytesPerRow + x * 4
            pixels[i] = UInt8(truncatingIfNeeded: seed >> 24)
            pixels[i + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            pixels[i + 2] = UInt8(truncatingIfNeeded: seed >> 8)
            pixels[i + 3] = 255
        }
    }
    let buffer = NSMutableData()
    let dest = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, bitmap.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
    return buffer as Data
}

do {
    let png = fixture(2048, 1024)
    let variants = try compress(png)
    try expect(variants.map(\.info.id) == ["balanced", "high", "small"], "default and order")
    for image in variants {
        try expect(image.data.count == image.info.bytes && image.info.bytes <= png.count, "exact byte count")
        let bitmap = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(image.data as CFData, nil)!, 0, nil)!
        try expect(bitmap.width == image.info.width && bitmap.height == image.info.height, "decoded dimensions")
        try expect(bitmap.width == (image.info.id == "small" ? 1600 : 2048) && bitmap.height * 2 == bitmap.width, "resize")
        try expect(image.type == .jpeg, "fixture should compress")
        let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixel.draw(bitmap, in: CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        let rgb = pixel.data!.assumingMemoryBound(to: UInt8.self)
        try expect((0..<3).allSatisfy { rgb[$0] > 245 }, "white background")
    }
    let tiny = fixture(1, 1)
    let fallback = try compress(tiny)
    try expect(fallback.allSatisfy { $0.info.original && $0.data == tiny && $0.type == .png }, "byte-identical fallback")
    print("PASS: preset order, JPEG encoding, pixel dimensions, aspect ratio, alpha flattening, byte counts, original PNG")
    try expect(try clipboardImage(board) == nil, "empty clipboard")
    board.setString("test", forType: .string)
    try expect(try clipboardImage(board) == nil, "text clipboard")
    board.clearContents()
    board.setData(png, forType: .png)
    let revision = board.changeCount
    try expect(try clipboardImage(board) == png && board.changeCount == revision, "non-mutating screenshot read")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    for (ext, data) in [("png", png), ("jpeg", variants[0].data)] {
        let url = file.appendingPathExtension(ext)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        board.clearContents()
        board.writeObjects([url as NSURL])
        try expect(try clipboardImage(board) == data, "Finder file " + ext)
    }
    for output in [variants[0], fallback[0]] {
        let count = try copyImage(output, to: board)
        try expect(count == board.changeCount, "revision")
        try expect(try clipboardImage(board) == output.data, "repeatable paste bytes")
        try expect(NSImage(pasteboard: board) != nil, "native app can read pasted image")
        try expect(board.string(forType: .fileURL) == nil, "image-only clipboard")
    }
    print("PASS: empty/text, raw screenshot, Finder PNG/JPEG, repeated image reads and native pasteboard interoperability")
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
