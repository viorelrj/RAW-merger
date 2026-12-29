import Foundation

/// An in-memory Photos library for the self-test and the screenshots. Never touches the real library.
final class FakePhotoStore: PhotoStore {
    struct Photo { var date: Date?; var hasRAW: Bool; var favorite = false; var hidden = false; var presence: PrivatePhotos.Presence = .inLibrary; var copyOf: String?; var filename = "" }

    /// The run looks photos up on other threads than the test that changes them.
    private let lock = NSRecursiveLock()
    private var _photos: [String: Photo] = [:]
    var photos: [String: Photo] {
        get { lock.withLock { _photos } }
        _modify { lock.lock(); defer { lock.unlock() }; yield &_photos }
    }
    /// How long Photos' own lookups take, so the freeze check waits where the real app does. Nil: no time at all.
    struct Costs { var check = 0.0, editState = 0.0, kept = 0.0, script = 0.0, hasRAW = 0.0, find = 0.0, presencePerPhoto = 0.0 }
    var costs: Costs?
    private func spend(_ seconds: Double?) { if let seconds, seconds > 0 { Thread.sleep(forTimeInterval: seconds) } }
    /// A RAW file on disk that every export hands out.
    var sampleRAW: URL?
    var sampleEdit: URL?
    var failExport: Set<String> = []
    /// Exports of these fail the first time with a full-disk error.
    var outOfSpaceOnExport: Set<String> = []
    /// Exports of these fail with Photos' network error, this many times.
    var networkErrors: [String: Int] = [:]
    /// Every export fails with Photos' network error.
    var offline = false
    /// Called at the start of every export, to change something mid-run.
    var onExport: ((String) -> Void)?
    private(set) var exports: [String] = []
    /// The size of each edited original's edit.
    var edits: [String: Int64] = [:]
    func editState(of originalID: String) -> EditState? {
        spend(costs?.editState)
        guard photos[originalID]?.presence == .inLibrary else { return nil }
        return EditState(edited: edits[originalID] != nil, bytes: edits[originalID] ?? 0)
    }
    /// Copies of these originals get their RAW re-linked (the check must catch it).
    var relinkRAW: Set<String> = []
    var declineNextDelete = false
    /// The keep album's photos; nil when there is no keep album.
    var kept: Set<String>?
    func keptIDs() -> Set<String>? { spend(costs?.kept); return kept }
    func createKeepAlbum() async throws { kept = kept ?? [] }
    var scriptMetadata: Set<String> = []
    private(set) var deleteCalls: [[String]] = []
    private(set) var createCalls = 0
    private(set) var scriptCopies: [String] = []
    private var nextID = 1

    func addOriginal(_ id: String, date: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        photos[id] = Photo(date: date, hasRAW: true)
    }

    func needsScriptMetadata(_ originalID: String) -> Bool { spend(costs?.script); return scriptMetadata.contains(originalID) }

    func exportRAW(of originalID: String, to url: URL) async throws {
        lock.withLock { exports.append(originalID) }
        onExport?(originalID)
        guard photos[originalID]?.presence == .inLibrary, !failExport.contains(originalID) else { throw PhotoStoreError.missing }
        if offline { throw NSError(domain: "PHPhotosErrorDomain", code: 3169) }
        if let n = networkErrors[originalID], n > 0 {
            networkErrors[originalID] = n - 1
            throw NSError(domain: "PHPhotosErrorDomain", code: 3169)
        }
        if outOfSpaceOnExport.remove(originalID) != nil { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }
        guard let s = sampleRAW else { throw PhotoStoreError.missing }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: s, to: url)
    }

    func exportRenderedEdit(of originalID: String, to url: URL) async throws {
        guard let s = sampleEdit else { throw PhotoStoreError.notRendered }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: s, to: url)
    }

    func createCopy(of originalID: String, file: URL, filename: String) async throws -> String {
        guard Renderer.hasTag(file) else { throw PhotoStoreError.noPlaceholder }
        createCalls += 1
        let id = "copy-\(nextID)"; nextID += 1
        var copy = Photo(date: photos[originalID]?.date, hasRAW: relinkRAW.contains(originalID), copyOf: originalID, filename: filename)
        copy.favorite = photos[originalID]?.favorite ?? false   // as PhotoKitStore sets req.isFavorite
        copy.hidden = photos[originalID]?.hidden ?? false       // and req.isHidden
        photos[id] = copy
        return id
    }

    private(set) var batchSizes: [Int] = []
    func createCopies(_ requests: [CopyRequest]) async throws -> [String] {
        batchSizes.append(requests.count)
        var ids: [String] = []
        for r in requests { ids.append(try await createCopy(of: r.originalID, file: r.file, filename: r.filename)) }
        return ids
    }

    func findCopy(of originalID: String, filename: String) -> String? {
        spend(costs?.find)
        return photos.first { $0.value.copyOf == originalID && $0.value.filename == filename && $0.value.presence == .inLibrary }?.key
    }

    func copyScriptMetadata(from originalID: String, to copyID: String) { scriptCopies.append(copyID) }

    func check(copyID: String, against originalID: String) -> [String] {
        spend(costs?.check)
        guard let c = photos[copyID], c.presence == .inLibrary else { return ["The copy is missing"] }
        guard photos[originalID]?.presence == .inLibrary else { return ["The original is missing"] }
        var problems: [String] = []
        if c.hasRAW { problems.append("The RAW came back on the copy") }
        if c.favorite != (photos[originalID]?.favorite ?? false) { problems.append("Different favourite") }
        if c.hidden != (photos[originalID]?.hidden ?? false) { problems.append("Different hidden flag") }
        return problems
    }

    func delete(_ ids: [String]) async throws {
        deleteCalls.append(ids)
        if declineNextDelete { declineNextDelete = false; throw PhotoStoreError.declined }
        for id in ids { photos[id]?.presence = .recentlyDeleted }
    }

    func presence(of ids: [String]) -> [String: PrivatePhotos.Presence] {
        spend(costs.map { $0.presencePerPhoto * Double(ids.count) })
        return Dictionary(ids.map { ($0, photos[$0]?.presence ?? .gone) }, uniquingKeysWith: { a, _ in a })
    }

    func hasRAW(_ id: String) -> Bool { spend(costs?.hasRAW); return photos[id]?.hasRAW ?? false }

    /// The owner empties Recently Deleted in Photos.
    func emptyRecentlyDeleted() { for (k, v) in photos where v.presence == .recentlyDeleted { photos[k]?.presence = .gone } }
}
