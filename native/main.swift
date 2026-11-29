import AppKit
import ApplicationServices

func reply<T: Encodable>(_ value: T) throws {
    var line = try JSONEncoder().encode(value)
    line.append(10)
    FileHandle.standardOutput.write(line)
}

func session() throws {
    guard let source = try clipboardImage(.general) else {
        try reply(Preview(bytes: 0, variants: []))
        return
    }
    let images = try compress(source)
    try reply(Preview(bytes: source.count, variants: images.map(\.info)))
    // EOF (Escape or command unload) discards all image data without touching the clipboard.
    guard let id = readLine(), let image = images.first(where: { $0.info.id == id }) else { return }
    try reply(copyImage(image, to: .general))
}

func paste(targetPath: String, revision: Int) throws {
    guard CGPreflightPostEventAccess() else {
        throw ImageFailure("Paste with ⌘V. To paste automatically, allow Raycast in Accessibility settings.")
    }
    let deadline = Date().addingTimeInterval(1.5)
    repeat {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleURL?.standardizedFileURL.path == targetPath,
           app.bundleIdentifier != "com.raycast.macos" {
            guard NSPasteboard.general.changeCount == revision else {
                throw ImageFailure("The clipboard has changed. Run the command again.")
            }
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { break }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(app.processIdentifier)
            up.postToPid(app.processIdentifier)
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    } while Date() < deadline
    throw ImageFailure("Image copied to the clipboard. Paste with ⌘V.")
}

do {
    let args = CommandLine.arguments
    if args.count == 2 && args[1] == "preview" {
        try session()
    } else if args.count == 4 && args[1] == "paste", let revision = Int(args[3]) {
        try paste(targetPath: args[2], revision: revision)
    } else {
        throw ImageFailure("Unknown image helper command.")
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
