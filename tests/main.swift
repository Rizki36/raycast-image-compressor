import AppKit
import Darwin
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

func testScreenshots(_ png: Data) throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let custom = directory.appendingPathComponent("My Screenshots", isDirectory: true)
    try files.createDirectory(at: custom, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: directory) }

    let now = Date()
    let marker = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
    func write(_ name: String, secondsAgo: TimeInterval, data: Data = png, tagged: Bool = true) throws -> URL {
        let url = custom.appendingPathComponent(name)
        try data.write(to: url)
        try files.setAttributes([.creationDate: now.addingTimeInterval(-secondsAgo)], ofItemAtPath: url.path)
        if tagged {
            let result = marker.withUnsafeBytes {
                setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
            }
            try expect(result == 0, "write screenshot marker")
        }
        return url
    }

    try expect(screenshotDirectory(location: nil).lastPathComponent == "Desktop", "default screenshot folder")
    let selected = screenshotDirectory(location: custom.path)
    try expect(selected.path == custom.path, "custom screenshot folder")
    func latestFileName() throws -> String? {
        try latestScreenshot(in: selected, now: now).map { URL(fileURLWithPath: $0.path).lastPathComponent }
    }
    _ = try write("Old Screenshot.png", secondsAgo: 301)
    _ = try write("Screenshot.png", secondsAgo: 1, tagged: false)
    _ = try write("Unreadable PNG.png", secondsAgo: 2, data: Data("invalid".utf8))
    try expect(try latestFileName() == nil, "skip stale, ordinary, and unreadable files")
    let boundary = try write("Boundary.png", secondsAgo: 299)
    try expect(try latestFileName() == boundary.lastPathComponent, "include screenshot just inside five minutes")
    let recent = try write("Renamed Image.png", secondsAgo: 3)
    _ = try write("Older but also recent.png", secondsAgo: 60)
    try expect(try latestFileName() == recent.lastPathComponent, "choose the newest tagged screenshot by creation date")
    try expect(try latestScreenshot(in: directory, now: now) == nil, "look only in the selected folder")
    print("PASS: default and custom screenshot folders, five-minute cutoff, newest tagged image, unusable files")
}

do {
    let png = fixture(2048, 1024)
    try testScreenshots(png)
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
