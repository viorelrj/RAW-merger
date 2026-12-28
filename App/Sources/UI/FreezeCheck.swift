import SwiftUI
import AppKit
import Photos

/// Looks for freezes: uses the app as the owner does, with `MainThreadWatch` running, and fails when the main thread
/// doesn't answer for a quarter of a second.
///
/// `--freeze-check`: made-up photos and the in-memory library, never Photos. It opens the gallery on a saved library,
/// scans, scrolls and selects, then does a whole run, the next-day check, a relaunch halfway and Undo. The in-memory
/// library takes as long for each lookup as Photos does (`costs`).
///
/// `--freeze-check-library`: read-only on the real library. Opens, scans and scrolls the gallery with the real
/// photos, and measures how long Photos' lookups take, to keep `costs` honest.
///
/// Results: reports/freeze-check.txt or freeze-check-library.txt. The first line says PASSED or FAILED.
@MainActor
enum FreezeCheck {
    nonisolated static var requested: Bool { made || library }
    nonisolated static var made: Bool { CommandLine.arguments.contains("--freeze-check") }
    nonisolated static var library: Bool { CommandLine.arguments.contains("--freeze-check-library") }

    /// About the owner's library before the first long runs (docs/TEST-LOG.md).
    static let galleryPhotos = 10_000
    static let otherPhotos = 25_000
    /// Photos the run converts. Its journal holds the whole gallery, the rest marked as skipped, so the check takes
    /// about a minute and still sees what a very long run does.
    static let runPhotos = 200

    /// Seconds per lookup in the real library, measured with `--freeze-check-library` on 2026-12-29.
    static let costs = FakePhotoStore.Costs(check: 0.017, editState: 0.008, kept: 0.014, script: 0.004, hasRAW: 0.006, find: 0.2, presencePerPhoto: 0.00004)

    private static var watch: MainThreadWatch!
    private static var lines: [String] = []
    private static var failures = 0

    static func run(outputDir: URL) async {
        // Keep macOS from slowing down a check nobody is looking at.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Freeze check")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("rawmerger-freeze-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try? await Task.sleep(for: .seconds(2))   // the app's own launch isn't part of it
        watch = MainThreadWatch(interval: 0.005)
        watch.start()
        if made { await finish("freeze-check.txt", outputDir) { await madeUp(tmp) } }
        if library { await finish("freeze-check-library.txt", outputDir) { await real(tmp) } }
        watch.stop()
    }

    private static func finish(_ name: String, _ out: URL, _ body: () async -> Void) async {
        lines = []; failures = 0
        await body()
        let head = failures == 0 ? "PASSED: no freeze" : "FAILED: \(failures) steps froze"
        let text = ([head, "longest wait of the main thread | what the app was doing"] + lines).joined(separator: "\n")
        try? (text + "\n").write(to: out.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// Reports what the watch saw since the last call.
    private static func report(_ name: String) {
        let r = watch.collect()
        let froze = !r.freezes.isEmpty
        if froze { failures += 1 }
        lines.append(String(format: "%@ %7.0f ms | %@", froze ? "FREEZE" : "ok    ", r.worst * 1000, name)
                     + (r.freezes.count > 1 ? " (\(r.freezes.count) freezes, \(String(format: "%.1f", r.freezes.reduce(0) { $0 + $1.seconds })) s in all)" : ""))
        if let f = r.freezes.max(by: { $0.seconds < $1.seconds }) {
            lines += FreezeLog.short(f.stack).map { "                    \($0.prefix(170))" }
        }
    }

    private static func step(_ name: String, settle: Double = 0.4, _ body: () async -> Void) async {
        _ = watch.collect()
        watch.context = name
        await body()
        try? await Task.sleep(for: .seconds(settle))
        report(name)
    }

    private static func wait(_ seconds: Double = 900, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        if !done() { failures += 1; lines.append("FAILED: “\(watch.context)” didn't finish in \(Int(seconds)) s") }
    }

    // MARK: Made-up photos

    static func items(_ n: Int) -> [LibraryItem] {
        let newest = Date(timeIntervalSince1970: 1_790_000_000)
        return (0..<n).map { i in
            let d = newest.addingTimeInterval(Double(-i) * 4 * 3600)
            return LibraryItem(id: String(format: "%08X-0000-4000-8000-000000000000/L0/001", i), date: d, modified: d,
                               kind: i % 3 == 0 ? .pair : .rawOnly, rawFilename: "P\(1_000_000 + i).RW2", rawBytes: 20_000_000,
                               lossyBytes: i % 3 == 0 ? 8_000_000 : 0, hasEdits: false, pixelWidth: 4592, pixelHeight: 3448, isShared: false)
        }
    }

    private static func madeUp(_ tmp: URL) async {
        let all = items(galleryPhotos)
        var cache = LibraryIndex.ScanCache(items: all)
        for i in 0..<otherPhotos { cache.withoutRAW[String(format: "%08X-1111-4000-8000-000000000000/L0/001", i)] = 1_700_000_000 + Double(i) }
        let root = tmp.appendingPathComponent("app")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: root.appendingPathComponent("library-cache-v2.json"))

        // Files the run handles: a few bytes for the RAW, a tiny tagged HEIC for the copy.
        let raw = tmp.appendingPathComponent("sample.RW2"), heic = tmp.appendingPathComponent("sample.HEIC")
        await Task.detached {
            try? Data(count: 4096).write(to: raw)
            if let cg = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() {
                try? Renderer.writeHEIC(cg, metadataFrom: raw, quality: 60, to: heic)
            }
        }.value

        let store = FakePhotoStore()
        store.sampleRAW = raw
        store.kept = Set(all.suffix(40).map(\.id))
        for i in all { store.addOriginal(i.id, date: i.date!) }
        store.costs = costs
        func makeApp() -> AppModel {
            let app = AppModel(store: store, root: root, defaults: AppSelfTest.scratchDefaults())
            app.library.show([])   // counts as having access, without asking Photos
            let found = cache
            app.library.scanner = { _, onBatch in
                for n in stride(from: 1000, through: found.items.count, by: 1000) {
                    onBatch(Array(found.items.prefix(n)), Double(n) / Double(found.items.count))
                    Thread.sleep(forTimeInterval: 0.05)
                }
                return found
            }
            let e = app.engine
            e.renderRAW = { _, _, _, out in
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.copyItem(at: heic, to: out)
            }
            e.freeSpace = { 50_000_000_000 }
            e.clearableSpace = { 50_000_000_000 }
            e.emptyPollInterval = 0.5
            return app
        }

        var app = makeApp()
        let window = open(app)
        await step("first scan, nothing saved yet") { await app.library.scan() }
        window.contentView = nil
        app = makeApp()
        show(app, in: window)
        await step("open the saved library") { await app.library.openCache() }
        await step("scan again") { await app.library.scan() }
        await gallery(app, window)

        // Convert with the whole gallery selected, then Pause and Undo.
        app.selection.clear()
        app.selection.toggleGroup(app.order)
        await step("press Convert with every photo selected") { app.convert() }
        await step("Pause") { app.engine.pause(); await wait(30) { !app.engine.isDriving } }
        await step("Undo") { await app.undoRun() }
        expect(app.engine.journal == nil, "Undo clears the run")

        // A long run, near its end: resumed after a relaunch.
        let left = Set(app.library.ordered.suffix(runPhotos + 40).prefix(runPhotos).map(\.id))
        var long = RunJournal(items: app.library.ordered, quality: 90)
        for i in long.items.indices where !left.contains(long.items[i].originalID) { long.items[i].step = .failed; long.items[i].failure = "Skipped" }
        try? JournalStore(url: root.appendingPathComponent("run-journal.json")).save(long)
        await step("relaunch with an unfinished run") {
            window.contentView = nil
            app = makeApp()
            show(app, in: window)
            await app.library.openCache()
        }
        var seen = ""
        func follow(_ app: AppModel) async {
            // One line per phase of the run.
            let sub = app.engine.$journal.sink { j in
                let now = "long run, \(j?.phase.rawValue ?? "over")"
                guard now != seen else { return }
                seen = now
                DispatchQueue.main.async { watch.context = now }
            }
            defer { sub.cancel() }
            var last: RunJournal.Phase?
            while let p = app.engine.journal?.phase, p != .emptying, app.engine.isDriving || last == nil {
                if let l = last, l != p { report("long run, \(l.rawValue)") }
                last = p
                try? await Task.sleep(for: .milliseconds(5))
            }
            if let l = last { report("long run, \(l.rawValue)") }
        }
        await step("press Resume") { app.resumeRun() }
        await follow(app)
        expect(app.engine.journal?.phase == .emptying && app.engine.journal?.deletedOriginals.count == runPhotos, "the run got every photo to Recently Deleted")
        await step("waiting for Recently Deleted", settle: 2) {}
        store.emptyRecentlyDeleted()
        await step("Recently Deleted emptied") { await wait(30) { app.engine.finished != nil } }
        await step("press Done") { app.doneWithRun(); await wait(30) { !app.library.isScanning } }
        await step("next-day check") {
            await app.nextDay.runDue(store: store, now: Date().addingTimeInterval(25 * 3600), notify: false)
        }
        expect(app.nextDay.problem == nil && app.nextDay.checks.isEmpty, "the next-day check finds nothing wrong")

        window.close()
    }

    private static func expect(_ ok: Bool, _ what: String) {
        if !ok { failures += 1; lines.append("FAILED: not true that \(what)") }
    }

    // MARK: The gallery

    private static func open(_ app: AppModel) -> NSWindow {
        let size = CGSize(width: 1280, height: 800)
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        show(app, in: w)
        w.setFrameOrigin(CGPoint(x: -20000, y: -20000))
        w.orderFrontRegardless()   // off screen, and without taking the keyboard from what the owner is doing
        return w
    }

    private static func show(_ app: AppModel, in w: NSWindow) {
        w.contentView = NSHostingView(rootView: RootView(app: app).frame(width: 1280, height: 800))
    }

    private static func gallery(_ app: AppModel, _ window: NSWindow) async {
        let order = app.order
        guard order.count > 100 else { lines.append("(too few photos to try the gallery)"); return }
        await step("scroll through the gallery") { await scroll(window) }
        await step("click 10 photos") {
            for i in 0..<10 { app.selection.click(i * 3, in: app.order, shift: false); try? await Task.sleep(for: .milliseconds(100)) }
        }
        await step("select every photo") { app.selection.click(order.count - 1, in: app.order, shift: true) }
        await step("scroll with every photo selected") { await scroll(window) }
        await step("arrow keys with every photo selected") {
            for i in 0..<10 { app.selection.move(to: i, in: app.order, shift: false); try? await Task.sleep(for: .milliseconds(100)) }
        }
        await step("clear the selection") { app.selection.clear() }
    }

    private static func scroll(_ window: NSWindow) async {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView { return s }
            for c in v.subviews { if let s = find(c) { return s } }
            return nil
        }
        guard let s = window.contentView.flatMap(find), let doc = s.documentView else { expect(false, "the gallery scrolls"); return }
        s.contentView.scroll(to: .zero)
        for n in 1...150 {
            let bottom = max(doc.bounds.height - s.contentView.bounds.height, 0)
            s.contentView.scroll(to: CGPoint(x: 0, y: min(CGFloat(n) * 400, bottom)))
            s.reflectScrolledClipView(s.contentView)
            try? await Task.sleep(for: .milliseconds(16))
        }
        expect(s.contentView.bounds.origin.y > 1000, "the gallery scrolls")
    }

    // MARK: The real library, read-only

    private static func real(_ tmp: URL) async {
        let store = PhotoKitStore()
        try? FileManager.default.copyItem(at: AppPaths.root.appendingPathComponent("library-cache-v2.json"),
                                          to: tmp.appendingPathComponent("library-cache-v2.json"))
        let app = AppModel(store: store, root: tmp, defaults: AppSelfTest.scratchDefaults())
        let window = open(app)
        await step("open and scan the real library") { await app.library.start() }
        guard app.library.isAuthorized else { expect(false, "RAW Merger has Photos access"); return }
        await gallery(app, window)
        window.close()

        // What Photos' lookups cost, for `costs`. On a background thread, so they aren't taken for freezes.
        let ids = Array(app.order.shuffled().prefix(100))
        let inConverted = await Task.detached { () -> [String] in
            guard let album = ConvertedAlbum.find() else { return [] }
            var out: [String] = []
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in out.append(a.localIdentifier) }
            return out
        }.value
        let copies = Array(inConverted.shuffled().prefix(100))
        let measured = await Task.detached { () -> [String] in
            func time(_ name: String, _ n: Int, _ body: () -> Void) -> String {
                let t = DispatchTime.now().uptimeNanoseconds
                body()
                return String(format: "info   %@: %.2f ms", name, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 / Double(max(n, 1)))
            }
            return [
                time("the check, per photo", copies.count) { for c in copies { _ = store.check(copyID: c, against: c) } },
                time("edit state, per photo", ids.count) { for i in ids { _ = store.editState(of: i) } },
                time("photos in the keep album", 10) { for _ in 0..<10 { _ = store.keptIDs() } },
                time("title, caption, keywords, per photo", ids.count) { for i in ids { _ = store.needsScriptMetadata(i) } },
                time("whether a copy has a RAW, per photo", copies.count) { for c in copies { _ = store.hasRAW(c) } },
                time("where 2,000 photos are, per photo", min(inConverted.count, 2000)) { _ = store.presence(of: Array(inConverted.prefix(2000))) },
                time("looking for a copy after a crash (\(inConverted.count) copies)", 1) { if let i = ids.first { _ = store.findCopy(of: i, filename: "none") } },
            ]
        }.value
        lines += measured
    }
}
