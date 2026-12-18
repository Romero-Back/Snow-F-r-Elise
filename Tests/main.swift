import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
var state = SelectionRequestState<Double>()
let oldA = state.begin("a")
let b = state.begin("b")
let newA = state.begin("a")
precondition(state.complete(newA, value: 3))
precondition(!state.complete(b, value: 2))
precondition(!state.complete(oldA, value: 1))
precondition(state.current(for: "a") == 3)
precondition(state.current(for: "b") == nil)
let failed = state.begin("a")
precondition(state.complete(failed, value: nil))
precondition(state.current(for: "a") == nil)
precondition(state.stale(for: "a") == 3)
let retry = state.begin("a")
precondition(state.isPending(for: "a") && state.current(for: "a") == nil)
precondition(state.complete(retry, value: 4) && state.current(for: "a") == 4)
print("Weather selection and out-of-order results OK")
var arrangement = SceneArrangement(active: ["unsaved"])
arrangement.restore(["saved A"])
arrangement.restore(["saved B"])
let reloaded = try JSONDecoder().decode(SceneArrangement<String>.self, from: JSONEncoder().encode(arrangement))
arrangement = reloaded
precondition(arrangement.active == ["saved B"])
precondition(arrangement.undo() && arrangement.active == ["saved A"])
precondition(arrangement.undo() && arrangement.active == ["unsaved"])
precondition(!arrangement.undo())
print("Scene restore, durable history and undo OK")
let down = DesktopMove(origin: CGPoint(x: 10, y: 40), start: CGPoint(x: 20, y: 20))
precondition(down.destination(for: CGPoint(x: 19, y: 22)) == CGPoint(x: 9, y: 42))
let offset = DesktopMove.anchorOffset(at: CGPoint(x: 9, y: 42), in: CGRect(x: 5, y: 25, width: 40, height: 15))
precondition(offset == CGPoint(x: 4, y: -2))
precondition(classifyDock(CGRect(x: 0, y: 15, width: 30, height: 400), screens: [CGRect(x: 0, y: 0, width: 1200, height: 800)]) == .unsupportedSide)
precondition(classifyDock(CGRect(x: 500, y: -44, width: 300, height: 45), screens: [CGRect(x: 0, y: 0, width: 1200, height: 800)]) == .hidden)
print("Short drag and Dock geometry OK")
let cache = RenderCache<Int, String>(budget: 8, maxEntries: 3)
cache.put("one", for: 1, cost: 4)
cache.put("two", for: 2, cost: 4)
precondition(cache[1] == "one")
cache.put("three", for: 3, cost: 4)
precondition(cache[2] == nil && cache[1] == "one" && cache[3] == "three")
cache.put("too big", for: 4, cost: 9)
precondition(cache[4] == nil)
print("Render cache cost and LRU eviction OK")

func testOverlappingImports() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snow-fixture-" + UUID().uuidString)
    let suite = "snow-fixture." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    let valid = dir.appendingPathComponent("fixture.png")
    let broken = dir.appendingPathComponent("broken.jpg")
    let ctx = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let dst = CGImageDestinationCreateWithURL(valid as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dst))
    try Data("invalid contents".utf8).write(to: broken)
    let library = DecorLibrary(folder: dir.appendingPathComponent("stored"), defaults: defaults)
    var completed = 0
    library.importBatch([valid, broken]) { result in
        precondition(Thread.isMainThread)
        precondition(result.imported.count == 1 && result.failed == ["broken.jpg"])
        completed += 1
    }
    library.importBatch([valid]) { result in
        precondition(Thread.isMainThread)
        precondition(completed == 1 && result.imported.count == 1 && result.failed.isEmpty)
        completed += 1
    }
    let deadline = Date().addingTimeInterval(5)
    while completed < 2 && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(completed == 2 && library.pictures.count == 2)
    precondition(Set(library.pictures.map(\.id)).count == 2)
    let reopened = DecorLibrary(folder: dir.appendingPathComponent("stored"), defaults: defaults)
    precondition(reopened.pictures.map(\.id) == library.pictures.map(\.id))
    for image in reopened.pictures {
        precondition(FileManager.default.fileExists(atPath: dir.appendingPathComponent("stored/" + image.id.uuidString + ".png").path))
    }
}
try testOverlappingImports()
print("Queued picture imports, per-file failures, main-thread completion and manifest OK")
