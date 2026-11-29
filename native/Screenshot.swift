import Darwin
import Foundation
import ImageIO

struct Screenshot: Encodable, Equatable {
    let path: String
    let capturedAt: Date
}

func screenshotDirectory(
    location: String? = UserDefaults.standard.persistentDomain(forName: "com.apple.screencapture")?["location"] as? String
) -> URL {
    if let location {
        let path = (location as NSString).expandingTildeInPath
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
    }
    let files = FileManager.default
    return files.urls(for: .desktopDirectory, in: .userDomainMask).first
        ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
}

private func hasScreenshotMarker(_ path: String) -> Bool {
    let key = "com.apple.metadata:kMDItemIsScreenCapture"
    let length = getxattr(path, key, nil, 0, 0, XATTR_NOFOLLOW)
    guard length > 0 else { return false }
    var data = Data(count: length)
    let count = data.withUnsafeMutableBytes { buffer in
        getxattr(path, key, buffer.baseAddress, buffer.count, 0, XATTR_NOFOLLOW)
    }
    guard count == length,
          let marker = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return false }
    return (marker as? NSNumber)?.boolValue == true
}

func latestScreenshot(in directory: URL, now: Date = Date()) throws -> Screenshot? {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey]
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                           options: .skipsHiddenFiles)
    let cutoff = now.addingTimeInterval(-300)
    let candidates = files.compactMap { url -> Screenshot? in
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true, let date = values.creationDate,
              date >= cutoff, date <= now else { return nil }
        return Screenshot(path: url.path, capturedAt: date)
    }.sorted {
        $0.capturedAt == $1.capturedAt ? $0.path < $1.path : $0.capturedAt > $1.capturedAt
    }

    return candidates.first { candidate in
        let url = URL(fileURLWithPath: candidate.path)
        guard hasScreenshotMarker(candidate.path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetStatus(source) == .statusComplete
            && CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }
}
