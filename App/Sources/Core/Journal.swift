import Foundation

/// The journal (glossary): the app's record on disk of one run, each photo in it and how far it got. Written before
/// and after every step of every photo and flushed to disk, so it is true after a power cut (0008 item 2, S4 #7).
struct RunJournal: Codable, Equatable {
    enum Phase: String, Codable {
        case converting       // backup → copy → first check, photo by photo
        case checking         // every copy checked again before deleting (S5 #2, 0017)
        case deleting         // macOS asks to delete the checked originals (S6 #1)
        case emptying         // waiting for Recently Deleted to be emptied in Photos (S6 #2–3)
        case done
    }

    enum Step: String, Codable {
        case pending
        case backingUp        // the RAW backup is being written
        case backedUp
        case rendered         // the HEIC is on disk, not yet in Photos
        case creating         // the copy is being added to Photos: on resume, look for it before making another
        case created          // the copy is in Photos
        case checked          // the copy passed its check; the backup is deleted
        case failed           // skipped; its original is left alone (S4 #6)
    }

    struct Item: Codable, Equatable, Identifiable {
        var id: String { originalID }
        let originalID: String
        let rawFilename: String
        let kind: LibraryItem.Kind
        /// Read again just before the copy is made: the photo may have been edited since Convert.
        var hasEdits: Bool
        let rawBytes: Int64
        let lossyBytes: Int64
        let creationDate: Date?
        var needsScriptMetadata = false
        var step: Step = .pending
        var copyID: String?
        var copyBytes: Int64?
        var failure: String?
        var secondCheckPassed = false
        var originalDeleted = false
        /// The original's edits when its copy was made; an original edited since is not deleted (0021 item 8). Nil in
        /// journals from before 0021.
        var editState: EditState?
        /// Tries that ended in a network or iCloud error (0021 item 6). Nil means none.
        var tries: Int?
        /// The deleted original has left Recently Deleted. Nil means not yet.
        var emptied: Bool?

        var isUnfinished: Bool { step != .checked && step != .failed }
        /// Deleted, and still taking space until Recently Deleted is emptied.
        var isInRecentlyDeleted: Bool { originalDeleted && emptied != true }
        /// The file name the copy gets in Photos: the RAW's name with .HEIC.
        var copyFilename: String { (rawFilename as NSString).deletingPathExtension + ".HEIC" }
        var originalBytes: Int64 { rawBytes + lossyBytes }
    }

    var id = UUID()
    var startedAt = Date()
    /// The quality this run converts with (0009: a run records it; changing the setting doesn't touch it).
    var quality: Int
    var phase: Phase = .converting
    var paused = false
    var items: [Item]
    /// When the last copy was made.
    var lastCopyAt: Date?
    /// macOS's delete dialog was cancelled; the step waits with a button (S6 #1).
    var deleteDeclined = false
    var deletedAt: Date?
    var doneAt: Date?
    /// Test lab: stop after every photo and before every step, so the owner can look in Photos at each state.
    var stepMode: Bool?
    /// Stop here (0022): no more photos are converted; the run goes on to Check and Delete originals. Kept in the
    /// journal, so quitting right after doesn't start converting again. Nil means no.
    var stopped: Bool?

    init(items: [LibraryItem], quality: Int) {
        self.quality = quality
        self.items = items.map {
            Item(originalID: $0.id, rawFilename: $0.rawFilename, kind: $0.kind, hasEdits: $0.hasEdits,
                 rawBytes: $0.rawBytes, lossyBytes: $0.lossyBytes, creationDate: $0.date)
        }
    }

    // MARK: Counts the screens show

    var total: Int { items.count }
    var processed: Int { items.filter { $0.step == .checked || $0.step == .failed }.count }
    var converted: Int { items.filter { $0.step == .checked }.count }
    var skipped: Int { items.filter { $0.step == .failed }.count }
    /// Photos still to do: neither converted nor skipped (0021 item 10).
    var left: Int { items.filter(\.isUnfinished).count }
    /// The run goes on converting after the current delete (0021): photos are left and the owner didn't stop it.
    var willConvertMore: Bool { stopped != true && items.contains(where: \.isUnfinished) }
    var copiesMade: Int { items.filter { $0.copyID != nil }.count }
    /// Originals whose copy passed both checks: the only ones ever offered for deletion (S5 #3).
    var deletable: [Item] { items.filter { $0.step == .checked && $0.secondCheckPassed && !$0.originalDeleted } }
    var deletedOriginals: [Item] { items.filter(\.originalDeleted) }
    var anyOriginalDeleted: Bool { items.contains(where: \.originalDeleted) }
    /// The originals waiting in Recently Deleted: this round's (glossary), not those of earlier rounds.
    var inRecentlyDeleted: [Item] { items.filter(\.isInRecentlyDeleted) }
    var emptied: [Item] { items.filter { $0.emptied == true } }
    /// Space freed once the deleted originals leave Recently Deleted: their size minus their copies'.
    var freedBytes: Int64 { Self.freed(deletedOriginals) }
    static func freed(_ items: [Item]) -> Int64 { items.reduce(0) { $0 + $1.originalBytes - ($1.copyBytes ?? 0) } }
}

/// Whether a photo has edits, and how big they are, so a later edit can be noticed.
struct EditState: Codable, Equatable {
    var edited: Bool
    /// The size of the edit's files; nil when Photos doesn't say.
    var bytes: Int64?

    /// Whether the photo was edited between `self` and `later`. Unknown sizes don't count as a change.
    func differs(from later: EditState) -> Bool {
        if edited != later.edited { return true }
        guard let a = bytes, let b = later.bytes else { return false }
        return a != b
    }
}

/// Reads and writes the journal of the current run. One run at a time (0011 item 4), so one file.
///
/// A long run's journal takes a while to write, so the app never does it on the main thread: `write` returns once
/// this journal, or a newer one, is flushed to disk. Changes made while one is being written go out together.
final class JournalStore: @unchecked Sendable {
    let url: URL
    init(url: URL) { self.url = url }

    private let queue = DispatchQueue(label: "RAW Merger journal", qos: .userInitiated)
    private let lock = NSLock()
    private var waiting: RunJournal?
    private var waiters: [(Error?) -> Void] = []

    /// Queues the journal and returns at once. `done` is called on another thread when it is on disk, or can't be.
    /// Calls from one thread are written in order: an older journal never replaces a newer one.
    func enqueue(_ j: RunJournal, done: @escaping (Error?) -> Void) {
        lock.withLock { waiting = j; waiters.append(done) }
        queue.async { self.writeWaiting() }
    }

    private func writeWaiting() {
        let (j, done) = lock.withLock { () -> (RunJournal?, [(Error?) -> Void]) in
            defer { waiting = nil; waiters = [] }
            return (waiting, waiters)
        }
        guard let j else { return }
        var failure: Error?
        do { try save(j) } catch { failure = error }
        for d in done { d(failure) }
    }

    /// Returns when everything queued so far is on disk. For when the app quits.
    func flush() { queue.sync { writeWaiting() } }

    func load() -> RunJournal? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RunJournal.self, from: d)
    }

    /// Writes to a temporary file, flushes it to the disk, then swaps it in, so a power cut leaves either the old
    /// journal or the new one, never half of one.
    func save(_ j: RunJournal) throws {
        let data = try JSONEncoder().encode(j)   // compact: a long run writes it many thousands of times
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let h = try FileHandle(forWritingTo: tmp)
        try h.write(contentsOf: data)
        try h.synchronize()
        try h.close()
        if rename(tmp.path, url.path) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Could not save the journal"])
        }
    }

    /// Removes the journal, and drops one still waiting to be written so it can't come back.
    func remove() {
        let dropped = lock.withLock { () -> [(Error?) -> Void] in
            defer { waiting = nil; waiters = [] }
            return waiters
        }
        queue.sync { try? FileManager.default.removeItem(at: url) }
        for d in dropped { d(nil) }
    }

    /// `archive`, off the main thread.
    func archiveSoon(_ j: RunJournal) { queue.async { self.archive(j) } }

    /// The journals of the last runs, so a skipped photo can be explained later (0021 item 10). No screen shows them.
    var pastRuns: URL { url.deletingLastPathComponent().appendingPathComponent("Past runs") }
    static let pastRunsKept = 10

    /// Keeps a finished or undone run's journal, and drops all but the last 10.
    func archive(_ j: RunJournal) {
        let fm = FileManager.default
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? fm.createDirectory(at: pastRuns, withIntermediateDirectories: true)
        // The start time in front, so the names sort by age.
        let name = String(format: "%012.0f-%@.json", j.startedAt.timeIntervalSince1970, j.id.uuidString)
        try? enc.encode(j).write(to: pastRuns.appendingPathComponent(name), options: .atomic)
        let all = ((try? fm.contentsOfDirectory(atPath: pastRuns.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        for old in all.dropLast(Self.pastRunsKept) { try? fm.removeItem(at: pastRuns.appendingPathComponent(old)) }
    }
}
