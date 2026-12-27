import Foundation
import Photos
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Where a conversion's time goes, measured on real photos (development tool).
///
/// `--profile-read`: picks up to 10 random photos with a RAW (not in the Shared Library or the keep album) and, for
/// each, times: reading its resources, whether the RAW is already on this Mac, downloading it from iCloud, the RAW
/// decode, the develop (Core Image), the HEIC encode, and for an edited photo Photos' rendered edit. Then renders all
/// of them again three at a time. Read-only on the library. The chosen ids are saved and reused, so a rerun or the
/// write phase never touches another photo.
///
/// `--profile-write`: for the same photos, times adding the copies to Photos (half one change each, half in one
/// change), copying title/caption/keywords where there are some, and the check. Adds copies to the library (they join
/// "Converted by RAW Merger"); deletes nothing.
///
/// Results: reports/profile-read.json/.txt, reports/profile-write.json/.txt.
@MainActor
enum ConvertProfile {
    nonisolated static var readRequested: Bool { CommandLine.arguments.contains("--profile-read") }
    nonisolated static var writeRequested: Bool { CommandLine.arguments.contains("--profile-write") }
    static let limit = 10

    struct PhotoTiming: Codable {
        var id: String
        var file = ""
        var kind = ""
        var camera = ""
        var edited = false
        var pixels = ""
        var rawMB = 0.0
        var resourcesMs = 0.0
        var rawWasLocal = false
        var exportLocalMs: Double?
        var downloadMs: Double?
        var scriptCheckMs = 0.0
        var decodeMs = 0.0         // CIRAWFilter(imageURL:) + outputImage
        var developMs = 0.0        // createCGImage (the Core Image work)
        var encodeMs = 0.0         // HEIC encode + write
        var renderedEditMs: Double?
        var heicMB = 0.0
        var error: String?
    }

    struct WriteTiming: Codable {
        var id: String
        var mode = ""              // "one change" or "batch of N"
        var createMs = 0.0         // this photo's share of the change
        var copyID: String?
        var scriptMs: Double?
        var checkMs = 0.0
        var problems: [String] = []
    }

    static func ms(_ t: Date) -> Double { (Date().timeIntervalSince(t) * 1000).rounded() }

    static func workDir(_ out: URL) -> URL { out.appendingPathComponent("profile-work") }
    static func idsURL(_ out: URL) -> URL { out.appendingPathComponent("profile-ids.json") }

    /// The photos to profile: the saved ones, or up to `limit` random photos with a RAW.
    static func pick(_ out: URL) -> [PHAsset] {
        let o = PHFetchOptions(); o.includeHiddenAssets = true
        if let d = try? Data(contentsOf: idsURL(out)), let ids = try? JSONDecoder().decode([String].self, from: d), !ids.isEmpty {
            var found: [PHAsset] = []
            PHAsset.fetchAssets(withLocalIdentifiers: Array(ids.prefix(limit)), options: o).enumerateObjects { a, _, _ in found.append(a) }
            return found
        }
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let all = PHAsset.fetchAssets(with: o)
        let kept = PhotoKitStore().keptIDs() ?? []
        var picked: [PHAsset] = []
        var tried = Set<Int>()
        while picked.count < limit, tried.count < min(all.count, 20_000) {
            let i = Int.random(in: 0..<all.count)
            guard tried.insert(i).inserted else { continue }
            let a = all.object(at: i)
            guard PrivatePhotos.isInSharedLibrary(a) == false, !kept.contains(a.localIdentifier) else { continue }
            guard PHAssetResource.assetResources(for: a).contains(where: { ResourceKinds.isImageOriginal($0) && ResourceKinds.isRAW($0) }) else { continue }
            picked.append(a)
        }
        try? JSONEncoder().encode(picked.map(\.localIdentifier)).write(to: idsURL(out))
        return picked
    }

    // MARK: - Read phase

    static func runRead(outputDir out: URL) async {
        let work = workDir(out)
        try? FileManager.default.removeItem(at: work)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let assets = pick(out)
        var rows: [PhotoTiming] = []
        let store = PhotoKitStore()
        for (n, a) in assets.enumerated() {
            var r = PhotoTiming(id: a.localIdentifier)
            r.pixels = "\(a.pixelWidth)×\(a.pixelHeight)"
            var t = Date()
            let res = PHAssetResource.assetResources(for: a)
            r.resourcesMs = ms(t)
            guard let raw = res.first(where: { ResourceKinds.isImageOriginal($0) && ResourceKinds.isRAW($0) }) else { continue }
            r.file = raw.originalFilename
            r.kind = res.contains(where: { ResourceKinds.isImageOriginal($0) && !ResourceKinds.isRAW($0) }) ? "pair" : "RAW-only"
            r.edited = ResourceKinds.isEdited(res)
            r.rawMB = Double(PrivatePhotos.size(raw) ?? 0) / 1_000_000
            let rawURL = work.appendingPathComponent("\(n)-" + raw.originalFilename)
            // Is the RAW already on this Mac? Ask without the network first.
            let local = PHAssetResourceRequestOptions(); local.isNetworkAccessAllowed = false
            t = Date()
            do {
                try await PHAssetResourceManager.default().writeData(for: raw, toFile: rawURL, options: local)
                r.rawWasLocal = true
                r.exportLocalMs = ms(t)
            } catch {
                try? FileManager.default.removeItem(at: rawURL)
                let net = PHAssetResourceRequestOptions(); net.isNetworkAccessAllowed = true
                t = Date()
                do { try await PHAssetResourceManager.default().writeData(for: raw, toFile: rawURL, options: net); r.downloadMs = ms(t) }
                catch { r.error = "download: \(error.localizedDescription)"; rows.append(r); continue }
            }
            t = Date(); _ = store.needsScriptMetadata(a.localIdentifier); r.scriptCheckMs = ms(t)
            let props = CGImageSourceCreateWithURL(rawURL as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            r.camera = ((props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String) ?? ""
            let heic = work.appendingPathComponent("\(n).HEIC")
            let q = AppModel.quality
            let timed = await Task.detached { () -> (Double, Double, Double, String?) in
                var t = Date()
                guard let f = CIRAWFilter(imageURL: rawURL), let img = f.outputImage else { return (0, 0, 0, "decode failed") }
                let dec = (Date().timeIntervalSince(t) * 1000).rounded()
                t = Date()
                guard let cg = Renderer.context.createCGImage(img, from: img.extent, format: .RGBA8,
                                                             colorSpace: CGColorSpace(name: CGColorSpace.displayP3)) else { return (dec, 0, 0, "develop failed") }
                let dev = (Date().timeIntervalSince(t) * 1000).rounded()
                t = Date()
                do { try Renderer.writeHEIC(cg, metadataFrom: rawURL, quality: q, to: heic) } catch { return (dec, dev, 0, "encode failed") }
                return (dec, dev, (Date().timeIntervalSince(t) * 1000).rounded(), nil)
            }.value
            (r.decodeMs, r.developMs, r.encodeMs) = (timed.0, timed.1, timed.2)
            if let e = timed.3 { r.error = e }
            if r.edited {
                t = Date()
                let edit = work.appendingPathComponent("\(n)-edit")
                do {
                    try await store.exportRenderedEdit(of: a.localIdentifier, to: edit)
                    r.renderedEditMs = ms(t)
                    try? Renderer.encodeRenderedEdit(edit, quality: AppModel.quality, to: heic)
                } catch { r.error = "rendered edit: \(error.localizedDescription)" }
            }
            r.heicMB = Double(((try? FileManager.default.attributesOfItem(atPath: heic.path)[.size]) as? NSNumber)?.int64Value ?? 0) / 1_000_000
            rows.append(r)
        }
        // The same renders, three at a time, from the RAWs now on disk.
        let raws = ((try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [])
            .filter { ResourceKinds.isRAWFile($0) }
        let t3 = Date()
        await withTaskGroup(of: Void.self) { g in
            var next = 0
            func add() {
                guard next < raws.count else { return }
                let r = raws[next]; let out = work.appendingPathComponent("par-\(next).HEIC"); next += 1
                g.addTask { try? Renderer.renderRAW(r, quality: 90, to: out) }
            }
            for _ in 0..<3 { add() }
            while await g.next() != nil { add() }
        }
        let parallelMs = ms(t3)
        write(rows, parallelMs: parallelMs, count: raws.count, out: out)
    }

    static func write(_ rows: [PhotoTiming], parallelMs: Double, count: Int, out: URL) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(rows).write(to: out.appendingPathComponent("profile-read.json"))
        var lines = ["photo | kind | camera | edited | pixels | RAW MB | local | download ms | decode | develop | encode | rendered edit | HEIC MB"]
        for r in rows {
            lines.append([r.file, r.kind, r.camera, r.edited ? "yes" : "", r.pixels, String(format: "%.1f", r.rawMB),
                          r.rawWasLocal ? "yes" : "no", r.downloadMs.map { String(Int($0)) } ?? "–",
                          String(Int(r.decodeMs)), String(Int(r.developMs)), String(Int(r.encodeMs)),
                          r.renderedEditMs.map { String(Int($0)) } ?? "–", String(format: "%.1f", r.heicMB)].joined(separator: " | ")
                         + (r.error.map { " | ERROR \($0)" } ?? ""))
        }
        lines.append(String(format: "three renders at a time: %d photos in %.1f s (%.2f s each)", count, parallelMs / 1000, parallelMs / 1000 / Double(max(count, 1))))
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("profile-read.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: - Write phase

    static func runWrite(outputDir out: URL) async {
        let assets = pick(out)
        let work = workDir(out)
        let store = PhotoKitStore()
        var rows: [WriteTiming] = []
        let items: [(PHAsset, URL, String)] = assets.enumerated().compactMap { n, a in
            let heic = work.appendingPathComponent("\(n).HEIC")
            guard FileManager.default.fileExists(atPath: heic.path),
                  let raw = PHAssetResource.assetResources(for: a).first(where: { ResourceKinds.isImageOriginal($0) && ResourceKinds.isRAW($0) }) else { return nil }
            return (a, heic, (raw.originalFilename as NSString).deletingPathExtension + ".HEIC")
        }
        let half = items.count / 2
        // First half: one change to the library per copy, as the app did before batching.
        for (a, heic, name) in items.prefix(half) {
            var w = WriteTiming(id: a.localIdentifier, mode: "one change")
            let t = Date()
            do { w.copyID = try await store.createCopy(of: a.localIdentifier, file: heic, filename: name); w.createMs = ms(t) }
            catch { w.problems = ["create: \(error.localizedDescription)"] }
            rows.append(w)
        }
        // Second half: one change for all of them.
        let rest = Array(items.dropFirst(half))
        if !rest.isEmpty {
            let t = Date()
            let ids = try? await store.createCopies(rest.map { CopyRequest(originalID: $0.0.localIdentifier, file: $0.1, filename: $0.2) })
            let each = ms(t) / Double(rest.count)
            for (n, it) in rest.enumerated() {
                rows.append(WriteTiming(id: it.0.localIdentifier, mode: "batch of \(rest.count)", createMs: each.rounded(), copyID: ids?[n],
                                        problems: ids == nil ? ["batch create failed"] : []))
            }
        }
        for i in rows.indices {
            guard let c = rows[i].copyID else { continue }
            if store.needsScriptMetadata(rows[i].id) {
                let t = Date(); store.copyScriptMetadata(from: rows[i].id, to: c); rows[i].scriptMs = ms(t)
            }
            let t = Date(); rows[i].problems += store.check(copyID: c, against: rows[i].id); rows[i].checkMs = ms(t)
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(rows).write(to: out.appendingPathComponent("profile-write.json"))
        var lines = ["original | mode | create ms | script ms | check ms | problems"]
        for r in rows {
            lines.append([r.id, r.mode, String(Int(r.createMs)), r.scriptMs.map { String(Int($0)) } ?? "–", String(Int(r.checkMs)),
                          r.problems.joined(separator: "; ")].joined(separator: " | "))
        }
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("profile-write.txt"), atomically: true, encoding: .utf8)
    }
}

/// `--profile-parallel` (read-only): does iCloud get faster with several RAW downloads at once? Picks up to 20 random
/// photos whose RAW is not on this Mac (never the ones in profile-ids.json), downloads them in rounds of 1, 2, 4 and 8
/// at once, and reports each round's total MB/s. The downloaded files are deleted; nothing in the library changes
/// except that Photos now has those originals on the Mac. Results: reports/profile-parallel.txt.
extension ConvertProfile {
    nonisolated static var parallelRequested: Bool {
        CommandLine.arguments.contains("--profile-parallel") || CommandLine.arguments.contains("--profile-parallel-50")
            || CommandLine.arguments.contains("--profile-parallel-rounds")
    }

    static func runParallel(outputDir out: URL) async {
        let work = out.appendingPathComponent("profile-parallel-work")
        try? FileManager.default.removeItem(at: work)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        func ids(_ name: String) -> [String] {
            (try? Data(contentsOf: out.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        }
        // Never a photo an earlier profile used: those RAWs are on the Mac now.
        let used = Set(ids("profile-ids.json") + ids("profile-parallel-ids.json") + ids("profile-parallel-2-ids.json") + ids("profile-parallel-3-ids.json"))
        let big = CommandLine.arguments.contains("--profile-parallel-50")
        // --profile-parallel-rounds 4x12,16x32,50x50: custom rounds (at once x photos), written as profile-parallel-3.
        var custom: [(Int, Int)] = []
        if let i = CommandLine.arguments.firstIndex(of: "--profile-parallel-rounds"), i + 1 < CommandLine.arguments.count {
            custom = CommandLine.arguments[i + 1].split(separator: ",").compactMap { r in
                let p = r.split(separator: "x").compactMap { Int($0) }; return p.count == 2 ? (p[0], p[1]) : nil
            }
        }
        // (at once, photos). The first test used 20 photos; the larger one 50, with 6+ photos per round.
        let rounds = !custom.isEmpty ? custom : big ? [(1, 6), (2, 6), (3, 6), (4, 8), (6, 12), (8, 12)] : [(1, 4), (2, 4), (4, 4), (8, 8)]
        let tag = !custom.isEmpty ? "profile-parallel-3" : big ? "profile-parallel-50" : "profile-parallel"
        let wanted = rounds.reduce(0) { $0 + $1.1 }
        let o = PHFetchOptions(); o.includeHiddenAssets = true
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let all = PHAsset.fetchAssets(with: o)
        var picked: [(String, PHAssetResource)] = []
        var tried = Set<Int>()
        let localOnly = PHAssetResourceRequestOptions(); localOnly.isNetworkAccessAllowed = false
        while picked.count < wanted, tried.count < min(all.count, 20_000) {
            let i = Int.random(in: 0..<all.count)
            guard tried.insert(i).inserted else { continue }
            let a = all.object(at: i)
            guard !used.contains(a.localIdentifier), PrivatePhotos.isInSharedLibrary(a) == false,
                  let raw = PHAssetResource.assetResources(for: a).first(where: { ResourceKinds.isImageOriginal($0) && ResourceKinds.isRAW($0) })
            else { continue }
            // Only RAWs that are not on the Mac: asking without the network fails for those.
            let probe = work.appendingPathComponent("probe")
            try? FileManager.default.removeItem(at: probe)
            if (try? await PHAssetResourceManager.default().writeData(for: raw, toFile: probe, options: localOnly)) != nil { continue }
            picked.append((a.localIdentifier, raw))
        }
        try? JSONEncoder().encode(picked.map(\.0)).write(to: out.appendingPathComponent(!custom.isEmpty ? "profile-parallel-3-ids.json" : big ? "profile-parallel-2-ids.json" : "profile-parallel-ids.json"))
        var lines = ["\(picked.count) RAWs not on the Mac, downloaded in rounds", "at once | photos | MB | seconds | MB/s total | s per photo"]
        var start = 0
        for (width, count) in rounds {
            let batch = Array(picked.dropFirst(start).prefix(count))
            start += count
            guard !batch.isEmpty else { break }
            let mb = batch.reduce(0.0) { $0 + Double(PrivatePhotos.size($1.1) ?? 0) / 1_000_000 }
            let t = Date()
            var failed = 0
            await withTaskGroup(of: Bool.self) { g in
                var next = 0
                func add() {
                    guard next < batch.count else { return }
                    let (id, raw) = batch[next]; let dst = work.appendingPathComponent("\(start)-\(next)-" + raw.originalFilename); next += 1
                    g.addTask {
                        let net = PHAssetResourceRequestOptions(); net.isNetworkAccessAllowed = true
                        _ = id
                        return (try? await PHAssetResourceManager.default().writeData(for: raw, toFile: dst, options: net)) != nil
                    }
                }
                for _ in 0..<width { add() }
                while let ok = await g.next() { if !ok { failed += 1 }; add() }
            }
            let s = Date().timeIntervalSince(t)
            lines.append(String(format: "%d | %d | %.0f | %.1f | %.1f | %.2f", width, batch.count, mb, s, mb / s, s / Double(batch.count))
                         + (failed > 0 ? " | \(failed) failed" : ""))
            for f in (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: f) }
            try? lines.joined(separator: "\n").write(to: out.appendingPathComponent(tag + ".txt"), atomically: true, encoding: .utf8)
            // iCloud refusing or failing downloads: don't push harder.
            if failed * 5 > batch.count { lines.append("stopped: more than 1 in 5 downloads failed at \(width) at once"); break }
        }
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent(tag + ".txt"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: work)
    }
}

/// `--profile-cleanup`: deletes the copies `--profile-write` made, and only those: each copy id comes from
/// reports/profile-write.json. A copy is deleted only if it is still in the library with no RAW, carries the app's
/// file name pattern, and its original is still in the library with its RAW. macOS asks to confirm; the copies go to
/// Recently Deleted. Results: reports/profile-cleanup.txt.
extension ConvertProfile {
    nonisolated static var cleanupRequested: Bool { CommandLine.arguments.contains("--profile-cleanup") }

    static func runCleanup(outputDir out: URL) async {
        let store = PhotoKitStore()
        let rows = (try? Data(contentsOf: out.appendingPathComponent("profile-write.json")))
            .flatMap { try? JSONDecoder().decode([WriteTiming].self, from: $0) } ?? []
        let presence = store.presence(of: rows.flatMap { [$0.id] + ($0.copyID.map { [$0] } ?? []) })
        var ok: [String] = []
        var lines: [String] = []
        let o = PHFetchOptions(); o.includeHiddenAssets = true
        for r in rows {
            guard let c = r.copyID else { lines.append("\(r.id): no copy recorded, left alone"); continue }
            let copy = PHAsset.fetchAssets(withLocalIdentifiers: [c], options: o).firstObject
            let original = PHAsset.fetchAssets(withLocalIdentifiers: [r.id], options: o).firstObject
            let copyRes = copy.map { PHAssetResource.assetResources(for: $0) } ?? []
            let origRes = original.map { PHAssetResource.assetResources(for: $0) } ?? []
            let rawName = origRes.first { ResourceKinds.isImageOriginal($0) && ResourceKinds.isRAW($0) }?.originalFilename
            let expected = rawName.map { ($0 as NSString).deletingPathExtension + ".HEIC" }
            var why: [String] = []
            if presence[c] != .inLibrary || copy == nil { why.append("copy not in the library") }
            if copyRes.contains(where: ResourceKinds.isRAW) { why.append("copy has a RAW") }
            if presence[r.id] != .inLibrary || original == nil { why.append("original not in the library") }
            if rawName == nil { why.append("original has no RAW") }
            if expected == nil || !copyRes.contains(where: { $0.originalFilename == expected }) { why.append("copy's file name doesn't match") }
            if why.isEmpty { ok.append(c); lines.append("\(c): will delete (copy of \(rawName!))") }
            else { lines.append("\(c): left alone: " + why.joined(separator: "; ")) }
        }
        if !ok.isEmpty {
            do { try await store.delete(ok); lines.append("deleted \(ok.count) copies (now in Recently Deleted)") }
            catch { lines.append("not deleted: \(error.localizedDescription)") }
        }
        let after = store.presence(of: ok + rows.map(\.id))
        lines.append("originals still in the library: \(rows.filter { after[$0.id] == .inLibrary }.count) of \(rows.count)")
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("profile-cleanup.txt"), atomically: true, encoding: .utf8)
    }
}
