import Foundation
import Photos

/// The lens repair (0019), run from the Test Lab. Finds RAW Merger's copies that have no EXIF LensModel but carry the
/// lens name in their XMP, writes it into EXIF without re-encoding, adds the fixed file as a new photo with the old
/// copy's date, place, favourite, hidden flag, albums, title, caption and keywords, checks it, and deletes the old
/// copies after one macOS confirmation. Copies with no lens name anywhere, edited copies, and copies in the Shared
/// Library or the keep album are left alone and listed.
@MainActor
final class LensRepair: ObservableObject {
    struct Candidate: Identifiable { let id: String; let filename: String; let lens: String }

    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var noLens = 0
    @Published private(set) var skipped: [String] = []          // "file: reason"
    @Published private(set) var notRead = 0
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var repaired = 0
    /// Old copies whose fixed photo passed, waiting for macOS's delete (it was cancelled).
    @Published private(set) var pendingOld: [String] = []

    let store: PhotoStore
    init(store: PhotoStore) { self.store = store }

    private var work: URL { FileManager.default.temporaryDirectory.appendingPathComponent("rawmerger-lens-repair") }

    private func file(for r: PHAssetResource, to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        let local = PHAssetResourceRequestOptions(); local.isNetworkAccessAllowed = false
        if (try? await PHAssetResourceManager.default().writeData(for: r, toFile: url, options: local)) != nil { return true }
        guard (SpaceEstimate.macFreeBytes() ?? 0) > 5_000_000_000 else { return false }
        let net = PHAssetResourceRequestOptions(); net.isNetworkAccessAllowed = true
        return (try? await PHAssetResourceManager.default().writeData(for: r, toFile: url, options: net)) != nil
    }

    /// Reads every copy in the converted album (downloading those only in iCloud while 5 GB stay free).
    func find() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        candidates = []; noLens = 0; skipped = []; notRead = 0
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        guard let album = ConvertedAlbum.find() else { status = "No “\(ConvertedAlbum.title)” album."; return }
        let o = PHFetchOptions(); o.includeHiddenAssets = true
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: album, options: o).enumerateObjects { a, _, _ in assets.append(a) }
        let kept = store.keptIDs() ?? []
        for (n, a) in assets.enumerated() {
            if n % 50 == 0 { status = "Reading copies… \(n) of \(assets.count)" }
            let res = PHAssetResource.assetResources(for: a)
            guard let r = res.first(where: { $0.type == .photo }) else { continue }
            if ResourceKinds.isEdited(res) { skipped.append("\(r.originalFilename): edited in Photos"); continue }
            if PrivatePhotos.isInSharedLibrary(a) != false { skipped.append("\(r.originalFilename): Shared Library or unknown"); continue }
            if kept.contains(a.localIdentifier) { skipped.append("\(r.originalFilename): in the keep album"); continue }
            let f = work.appendingPathComponent("read.heic")
            guard await file(for: r, to: f) else { notRead += 1; continue }
            let lens = Renderer.lensFields(f)
            guard lens.tagged, lens.exif == nil else { continue }
            if let x = lens.xmp, !x.isEmpty { candidates.append(Candidate(id: a.localIdentifier, filename: r.originalFilename, lens: x)) }
            else { noLens += 1 }
        }
        try? FileManager.default.removeItem(at: work)
        status = "\(candidates.count) copies can be repaired; \(noLens) have no lens name anywhere (left alone); \(skipped.count) skipped; \(notRead) not read (only in iCloud, disk too full to download)."
    }

    /// Repairs up to `limit` copies: new photos first, all checked, then one macOS dialog deletes the old copies.
    func repair(limit: Int?) async {
        guard !busy, !candidates.isEmpty else { return }
        busy = true; defer { busy = false }
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let batch = limit.map { Array(candidates.prefix($0)) } ?? candidates
        var passed: [String] = []
        var failed: [String] = []
        for (n, c) in batch.enumerated() {
            status = "Repairing \(n + 1) of \(batch.count)…"
            let o = PHFetchOptions(); o.includeHiddenAssets = true
            guard let old = PHAsset.fetchAssets(withLocalIdentifiers: [c.id], options: o).firstObject,
                  let r = PHAssetResource.assetResources(for: old).first(where: { $0.type == .photo }) else { failed.append("\(c.filename): gone"); continue }
            let src = work.appendingPathComponent("old-\(n).heic"), dst = work.appendingPathComponent("new-\(n).heic")
            guard await file(for: r, to: src) else { failed.append("\(c.filename): couldn't read"); continue }
            do {
                try Renderer.addLensLossless(src, lens: c.lens, to: dst)
                guard Renderer.lensFields(dst).exif == c.lens else { failed.append("\(c.filename): lens not written"); continue }
                // The old copy plays the original here: its date, place, favourite, hidden flag and albums carry over.
                let newID = try await store.createCopy(of: c.id, file: dst, filename: c.filename)
                if store.needsScriptMetadata(c.id) { store.copyScriptMetadata(from: c.id, to: newID) }
                let problems = store.check(copyID: newID, against: c.id)
                if problems.isEmpty { passed.append(c.id) } else { failed.append("\(c.filename): " + problems.joined(separator: "; ")) }
            } catch { failed.append("\(c.filename): \(error.localizedDescription)") }
            try? FileManager.default.removeItem(at: src); try? FileManager.default.removeItem(at: dst)
        }
        candidates.removeAll { passed.contains($0.id) }
        skipped += failed
        pendingOld += passed
        try? FileManager.default.removeItem(at: work)
        busy = false
        await deleteOld()
        if !failed.isEmpty { status += " \(failed.count) couldn't be repaired (listed)." }
    }

    /// One macOS dialog for the old copies whose fixed photo passed its check.
    func deleteOld() async {
        guard !pendingOld.isEmpty else { return }
        status = "macOS asks to delete \(pendingOld.count) old copies…"
        do {
            try await store.delete(pendingOld)
            repaired += pendingOld.count
            status = "Repaired \(pendingOld.count). The old copies are in Recently Deleted. Check the lens in Photos (Info)."
            pendingOld = []
        } catch {
            status = "The old copies weren't deleted; the fixed ones are next to them. Press Delete old copies to try again."
        }
    }
}
