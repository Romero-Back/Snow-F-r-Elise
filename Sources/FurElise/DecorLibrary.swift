import AppKit
import ImageIO
import UniformTypeIdentifiers

struct DecorPicture: Codable {
    let id: UUID
    let title: String
}

final class DecorLibrary {
    static let shared = DecorLibrary(
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Für Elise/Pictures", isDirectory: true),
        defaults: .standard
    )
    private let folder: URL
    private let defaults: UserDefaults
    private let key = "decorPictureLibrary"
    private(set) var pictures: [DecorPicture]

    init(folder: URL, defaults: UserDefaults) {
        self.folder = folder
        self.defaults = defaults
        pictures = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([DecorPicture].self, from: $0) } ?? []
    }

    func load(_ id: UUID) -> NSImage? {
        NSImage(contentsOf: folder.appendingPathComponent(id.uuidString + ".png"))
    }

    struct BatchResult {
        var imported: [DecorPicture] = []
        var failed: [String] = []
    }

    private let importQueue = DispatchQueue(label: "app.snowfall.FurElise.imports", qos: .userInitiated)

    /// Disk and decoding on the serial worker; merge in completion order on main
    /// so a second drop cannot replace the first batch's manifest.
    func importBatch(_ urls: [URL], completion: @escaping (BatchResult) -> Void) {
        let folder = self.folder
        importQueue.async { [weak self] in
            var result = BatchResult()
            for url in urls {
                autoreleasepool {
                    do { result.imported.append(try Self.writePicture(url, folder: folder)) }
                    catch { result.failed.append(url.lastPathComponent) }
                }
            }
            let finished = result
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pictures.insert(contentsOf: finished.imported.reversed(), at: 0)
                if !finished.imported.isEmpty, let manifest = try? JSONEncoder().encode(self.pictures) {
                    self.defaults.set(manifest, forKey: self.key)
                }
                completion(finished)
            }
        }
    }

    private static func writePicture(_ url: URL, folder: URL) throws -> DecorPicture {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source), [UTType.png.identifier, UTType.jpeg.identifier].contains(type as String),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024
              ] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let picture = DecorPicture(id: UUID(), title: url.deletingPathExtension().lastPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        try (data as Data).write(to: folder.appendingPathComponent(picture.id.uuidString + ".png"), options: .atomic)
        return picture
    }

}

final class PictureDropView: NSView {
    var onImport: (([URL]) -> Void)?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }
        onImport?(urls)
        return true
    }
}
