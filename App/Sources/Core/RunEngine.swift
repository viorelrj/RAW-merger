import Foundation

/// Runs one conversion from Convert to Done (0011 item 3): per photo, RAW backup → HEIC → copy in Photos → check →
/// backup deleted; then every copy checked again (no wait, 0017); then macOS's delete dialog for the checked originals; then
/// waiting for Recently Deleted to be emptied. When the Mac gets low on space halfway, it does those last three steps
/// for the photos done so far (a round) and then goes on converting (0021). Every step goes through the journal first,
/// so Resume picks up where a crash or quit left off without converting anything twice (0008, S4).
///
/// Safety (0004): only originals in this run's journal are ever deleted, only after their copy passed both checks,
/// and only through `PhotoStore.delete`, which shows macOS's confirmation.
@MainActor
final class RunEngine: ObservableObject {
    @Published private(set) var journal: RunJournal?
    @Published private(set) var isDriving = false
    /// Seconds left of the conversion, estimated from the photos done so far.
    @Published private(set) var secondsLeft: TimeInterval?
    /// The copies are being checked once more, right before macOS's delete dialog.
    @Published private(set) var checkingBeforeDelete = false
    /// One line under the delete step when macOS's dialog was cancelled or failed.
    @Published private(set) var deleteMessage: String?
    /// One line under the Recently Deleted step after "I've deleted them".
    @Published private(set) var emptyMessage: String?
    /// The run just finished; the Done screen shows it until the owner presses Done.
    @Published private(set) var finished: RunJournal?

    let store: PhotoStore
    let journals: JournalStore
    let workRoot: URL
    let nextDay: NextDayStore
    var emptyPollInterval: TimeInterval = 10

    /// Test lab: what the run just did and what comes next, when it stopped in step mode.
    @Published private(set) var stoppedAt: String?
    /// Test lab: quit the app right after the next copy is added to Photos, before the journal records it, as a
    /// power cut would. Resume must then find that copy instead of making a second one.
    var quitAfterNextCopy = false

    /// The run paused because its journal can't be written: it must not go on without it (0008). Continue tries again.
    @Published private(set) var journalFailed = false

    /// What the run waits for by itself, before it converts the next photo (0021).
    enum Waiting: Equatable {
        /// macOS gets a few minutes to clear space by itself.
        case clearing
        /// Low on space, and no finished photo whose original could be deleted to make room.
        case space
        /// Network or iCloud errors, photo after photo.
        case connection
    }
    @Published private(set) var waiting: Waiting?
    /// Space really free on this Mac when the run last looked, while it waits for space.
    @Published private(set) var lastFree: Int64?

    /// Space really free on this Mac, and the same plus what macOS says it can clear (0021 item 4). Replaced in the
    /// self-test, as are the waits below.
    var freeSpace: () -> Int64? = SpaceEstimate.macReallyFreeBytes
    var clearableSpace: () -> Int64? = SpaceEstimate.macFreeBytes
    var clearTime: TimeInterval = 5 * 60
    var spacePollInterval: TimeInterval = 30
    var connectionPollInterval: TimeInterval = 60
    /// Told when macOS's delete dialog opens by itself, so an unattended run isn't left waiting unnoticed (0021 item 3).
    var onDeleteDialog: ((_ originals: Int) -> Void)?

    /// Makes the HEIC from the RAW backup. Replaced in the freeze check, which only cares about everything around it.
    var renderRAW: @Sendable (_ raw: URL, _ quality: Int, _ capturedAt: Date?, _ out: URL) throws -> Void = {
        try Renderer.renderRAW($0, quality: $1, capturedAt: $2, to: $3)
    }

    static let maxTries = 3

    /// A photo hit a full disk since the last wait for space.
    private var diskFull = false
    /// Waits for space in a row that began with a full disk, without a photo finished in between.
    private var fullInARow = 0
    /// After a round, the run looks for room before it goes on.
    private var needsRoom = false
    /// Network or iCloud errors in a row.
    private var connectionErrors = 0
    /// While waiting for the connection, tries don't count.
    private var probing = false
    /// The owner just pressed the button that opens the delete dialog, so no notification.
    private var ownerIsHere = false
    private var sleeper: Task<Void, Never>?

    private var pauseRequested = false
    /// Undo is looking up or deleting copies: the run can't be resumed meanwhile.
    private var undoing = false
    private var durations: [TimeInterval] = []
    private var activity: NSObjectProtocol?

    init(store: PhotoStore, journals: JournalStore, workRoot: URL, nextDay: NextDayStore) {
        self.store = store
        self.journals = journals
        self.workRoot = workRoot
        self.nextDay = nextDay
        journal = journals.load()
        if journal?.phase == .done { finish() }
    }

    /// A run that hasn't reached Done and isn't being driven right now: the gallery shows the banner (S4 #8).
    var needsBanner: Bool { journal != nil && !isDriving && finished == nil }
    var isPausing: Bool { pauseRequested }
    /// Stop here was pressed, and the photos in progress are being finished.
    var isStopping: Bool { journal?.stopped == true && journal?.phase == .converting }
    /// Stop here is offered while there are photos it would leave out (0022).
    var canStopHere: Bool { finished == nil && journal?.willConvertMore == true }
    /// After Stop here and Don't Allow, the run can go on converting instead (0022).
    var canKeepConverting: Bool {
        guard let j = journal, j.phase == .deleting, j.deleteDeclined, j.stopped == true else { return false }
        return j.left > 0
    }

    // MARK: - Starting, pausing, resuming

    func start(_ items: [LibraryItem], quality: Int, stepMode: Bool = false) {
        let kept = store.keptIDs() ?? []
        let items = items.filter { !kept.contains($0.id) }
        guard journal == nil, !items.isEmpty else { return }
        journal = RunJournal(items: items, quality: quality)
        if stepMode { journal?.stepMode = true }
        saveSoon()
        drive()
    }

    func resume() {
        guard let phase = journal?.phase else { return }
        if phase != .converting { ownerIsHere = true }   // the delete dialog, if any, comes right after this press
        journal?.paused = false
        journal?.deleteDeclined = false
        deleteMessage = nil
        stoppedAt = nil
        diskFull = false
        fullInARow = 0
        connectionErrors = 0
        journalFailed = false
        saveSoon()
        drive()
        wake()
    }

    /// Stops after the photo being converted now.
    func pause() { if journal != nil { pauseRequested = true; objectWillChange.send(); wake() } }

    /// Stop here (0022, 0021 item 7): finishes the photos in progress, converts no more, and goes on to Check and
    /// Delete originals for the photos done so far. The rest are left alone. Works while converting, paused or waiting.
    func stopHere() {
        guard canStopHere else { return }
        journal?.stopped = true
        journal?.paused = false
        journal?.deleteDeclined = false
        deleteMessage = nil
        stoppedAt = nil
        pauseRequested = false
        journalFailed = false
        ownerIsHere = true
        saveSoon()
        drive()
        wake()
    }

    /// Takes Stop here back, after Don't Allow in macOS's dialog.
    func keepConverting() {
        guard canKeepConverting else { return }
        journal?.stopped = nil
        journal?.phase = .converting
        resume()
    }

    /// "Delete N originals" after macOS's dialog was cancelled.
    func retryDelete() { resume() }

    func drive() {
        guard !isDriving, !undoing, journal != nil else { return }
        Task { await run() }
    }

    /// Sleeps until the time is up, or until the owner presses something (`wake`).
    private func nap(_ seconds: TimeInterval) async {
        let t = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        sleeper = t
        await t.value
        sleeper = nil
    }

    private func wake() { sleeper?.cancel() }

    // MARK: - The run

    func run() async {
        guard !isDriving, !undoing else { return }
        isDriving = true
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Converting photos")   // S4 #5
        defer {
            if let a = activity { ProcessInfo.processInfo.endActivity(a) }
            activity = nil
            isDriving = false
            pauseRequested = false
            secondsLeft = nil
            waiting = nil
        }
        while let j = journal {
            switch j.phase {
            case .converting:
                switch await convertPhotos() {
                case .finished:
                    secondsLeft = nil
                    journal?.phase = .checking
                    await save()
                    if await stopForStep("All photos converted. Next: every copy is checked again.") { return }
                case .again: break
                case .paused: return
                case .lowOnSpace:
                    switch await waitForSpace() {
                    case .enough: break
                    case .deleteFirst: journal?.phase = .checking; await save()
                    case .paused: return
                    }
                case .offline:
                    guard await waitForConnection() else { return }
                }
            case .checking:
                // No wait (0017): every copy is checked again right away. A run started by an older build that
                // waited resumes here and checks at once.
                await secondCheck()
                journal?.phase = .deleting
                await save()
                if await stopForStep("Checked again. Next: macOS asks to delete \(journal?.deletable.count ?? 0) originals.") { return }
            case .deleting:
                if j.deleteDeclined {
                    // Waits for "Delete N originals". Halfway through a run it goes on converting by itself if there
                    // is room again (0021 item 4).
                    guard j.willConvertMore, j.stepMode != true else { return }
                    if pauseRequested { return }
                    lastFree = freeSpace()
                    if let free = lastFree, free >= SpaceEstimate.continueAbove {
                        journal?.deleteDeclined = false
                        journal?.phase = .converting
                        deleteMessage = nil
                        await save()
                    } else {
                        await nap(spacePollInterval)
                    }
                } else {
                    await requestDelete()
                }
            case .emptying:
                let emptied = await allEmptied(confirmed: false)
                guard journal?.phase == .emptying else { continue }   // "I've deleted them" got there first
                if emptied {
                    endRound()
                } else {
                    await nap(emptyPollInterval)
                    if journal?.phase == .emptying, pauseRequested { return }
                }
            case .done:
                return
            }
        }
    }

    // MARK: - Converting

    private enum PassEnd { case finished, again, paused, lowOnSpace, offline }

    /// Converts the photos still to do, once each: a pipeline where the next few are backed up and rendered at once,
    /// while the ones already rendered are added to Photos in small batches, in order, then checked. Step mode: one
    /// at a time. A photo that hit a network error waits for the next pass, after all the others (0021 item 6).
    private func convertPhotos() async -> PassEnd {
        if isStopping { await finishInProgress(); return .finished }
        guard let j = journal else { return .paused }
        let todo = j.items.indices.filter { j.items[$0].isUnfinished }
            .sorted { (j.items[$0].tries ?? 0, $0) < (j.items[$1].tries ?? 0, $1) }
        guard !todo.isEmpty else { return .finished }
        if needsRoom { return .lowOnSpace }
        let stepping = j.stepMode == true
        let window = stepping ? 1 : Self.lookahead
        let batchSize = stepping ? 1 : Self.batchSize
        var prepared: [Int: Task<Void, Never>] = [:]
        var ready = Set<Int>()
        func launch(_ k: Int) {
            guard k < todo.count, prepared[todo[k]] == nil else { return }
            let i = todo[k]
            prepared[i] = Task { await self.prepare(i); ready.insert(i) }
        }
        func drain() async { for t in prepared.values { await t.value } }
        let started = Date()
        var batch: [Int] = []
        func flush() async {
            guard !batch.isEmpty else { return }
            await finish(batch)
            batch = []
            let left = journal!.left
            let done = todo.count - left
            if done > 0 { secondsLeft = Date().timeIntervalSince(started) / Double(done) * Double(left) }
        }
        /// Why no new photo may be started now, if there is a reason. Photos in progress are finished first.
        func halt() async -> PassEnd? {
            if pauseRequested {
                await flush(); await drain()
                if !isStopping { journal?.paused = true; await save(); return .paused }   // Stop here meanwhile wins
            }
            let low = isLowOnSpace
            guard isStopping || journalFailed || low || isOffline else { return nil }
            await drain()
            await finishInProgress()
            if isStopping { return .finished }
            if journalFailed { journal?.paused = true; return .paused }
            return low ? .lowOnSpace : .offline
        }
        if let end = await halt() { return end }
        for k in 0..<min(window, todo.count) { launch(k) }
        for (k, idx) in todo.enumerated() {
            if let end = await halt() { return end }
            await prepared[idx]?.value
            if !stepping, !isLowOnSpace, !isOffline, !isStopping { launch(k + window) }
            batch.append(idx)
            let nextReady = k + 1 < todo.count && ready.contains(todo[k + 1])
            if batch.count >= batchSize || !nextReady {
                await flush()
                if let end = await halt() { return end }
                if journal!.left > 0, await stopForStep(stepText(idx) + " Next: the next photo.") { await drain(); return .paused }
            }
            if stepping { launch(k + 1) }
        }
        return journal!.left == 0 ? .finished : .again
    }

    /// Finishes the photos that were already on their way: rendered ones get their copy and check, and one that was
    /// being added to Photos when the app quit is looked up first, so no copy is left behind unrecorded.
    private func finishInProgress() async {
        guard let j = journal else { return }
        for i in j.items.indices where j.items[i].step == .creating { await prepare(i) }
        let rest = j.items.indices.filter { [.rendered, .created].contains(journal!.items[$0].step) }
        for n in stride(from: 0, to: rest.count, by: Self.batchSize) { await finish(Array(rest[n..<min(n + Self.batchSize, rest.count)])) }
    }

    private var isOffline: Bool { connectionErrors >= Self.maxTries }

    private var isLowOnSpace: Bool {
        if diskFull { return true }
        guard let free = freeSpace() else { return false }
        return free < SpaceEstimate.stopBelow
    }

    // MARK: - Waiting by itself (0021 items 3, 4 and 6)

    private enum Room { case enough, deleteFirst, paused }

    /// Low on space: gives macOS up to 5 minutes to clear some by itself, if it says it can. If that doesn't help, the
    /// originals of the finished photos are deleted first; without any, the run waits here until there is room.
    private func waitForSpace() async -> Room {
        defer { waiting = nil }
        secondsLeft = nil
        // A photo just hit a full disk, whatever the numbers say: wait at least once before the next try.
        var justFull = diskFull
        if justFull { fullInARow += 1 }
        let started = Date()
        while true {
            if isStopping { return .enough }   // back to convertPhotos, which ends the run
            if pauseRequested { journal?.paused = true; await save(); return .paused }
            lastFree = freeSpace()
            let enough = lastFree.map { $0 >= SpaceEstimate.continueAbove } ?? true
            if enough, !justFull { diskFull = false; needsRoom = false; return .enough }
            let canDelete = journal?.items.contains { $0.step == .checked && !$0.originalDeleted } == true
            if canDelete {
                let clearable = clearableSpace() ?? .max
                if clearable < SpaceEstimate.stopBelow || fullInARow >= 3 || Date().timeIntervalSince(started) >= clearTime {
                    diskFull = false
                    fullInARow = 0
                    return .deleteFirst
                }
            }
            waiting = canDelete ? .clearing : .space
            justFull = false
            await nap(spacePollInterval)
        }
    }

    /// Tries one photo every minute until one gets through, a different one each time, in case one of them is the
    /// problem and not the connection. False when the run must stop here (Pause).
    private func waitForConnection() async -> Bool {
        waiting = .connection
        secondsLeft = nil
        probing = true
        defer { waiting = nil; probing = false }
        var n = 0
        while true {
            await nap(connectionPollInterval)
            if isStopping { return true }
            if pauseRequested { journal?.paused = true; await save(); return false }
            if isLowOnSpace { return true }
            let todo = journal!.items.indices.filter { [.pending, .backingUp, .backedUp].contains(journal!.items[$0].step) }
            guard !todo.isEmpty else { connectionErrors = 0; return true }
            await prepare(todo[n % todo.count])
            n += 1
            if !isOffline { return true }
        }
    }

    /// This round's originals are gone from Recently Deleted, or there was nothing to delete: the run goes on
    /// converting if photos are left (0021 item 4), and is done otherwise.
    private func endRound() {
        change { j in for i in j.items.indices where j.items[i].originalDeleted { j.items[i].emptied = true } }
        guard let j = journal else { return }
        emptyMessage = nil
        guard j.willConvertMore else { complete(); return }
        needsRoom = true
        journal?.phase = .converting
        saveSoon()
    }

    /// In step mode, stops the run here and says what happened and what's next.
    private func stopForStep(_ what: String) async -> Bool {
        guard journal?.stepMode == true else { return false }
        journal?.paused = true
        await save()
        stoppedAt = what
        return true
    }

    private func workDir(_ j: RunJournal) -> URL { workRoot.appendingPathComponent(j.id.uuidString) }

    /// How many photos are downloaded, backed up and rendered at once, ahead of the ones being added to Photos. Four:
    /// iCloud downloads, the slow step, reach about 40–49 MB/s at 3–4 at once and no more at 6–8 (--profile-parallel,
    /// 2026-12-27). With `batchSize`, at most 9 RAW backups (about 180 MB) are on disk at once: still "a few photos'
    /// worth" (0011 item 5a, S4 #1).
    static let lookahead = 4
    /// How many copies are added to Photos in one change.
    static let batchSize = 5

    private func paths(_ idx: Int) -> (dir: URL, raw: URL, heic: URL)? {
        guard let j = journal else { return nil }
        let dir = workDir(j)
        let item = j.items[idx]
        return (dir, dir.appendingPathComponent("\(idx)-\(item.rawFilename)"), dir.appendingPathComponent("\(idx)-\(item.copyFilename)"))
    }

    private func set(_ idx: Int, _ change: (inout RunJournal.Item) -> Void) async {
        guard journal != nil else { return }
        change(&journal!.items[idx])
        await save()
    }

    /// Removes a photo's RAW backup and HEIC.
    private func cleanUp(_ idx: Int) {
        guard let p = paths(idx) else { return }
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: p.dir, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix("\(idx)-") {
            try? fm.removeItem(at: u)
        }
    }

    /// Steps 1–2 of one photo, from wherever the journal says it got to: the RAW backup (0011 item 5a), then the
    /// HEIC (Apple render, or Photos' rendered edit; 0009, 0011 item 2a). Several photos can be here at once.
    private func prepare(_ idx: Int) async {
        guard let j = journal, let p = paths(idx) else { return }
        try? FileManager.default.createDirectory(at: p.dir, withIntermediateDirectories: true)
        let item = j.items[idx]
        let fm = FileManager.default
        let store = store
        if item.copyID == nil, item.step != .creating, await offMain({ store.keptIDs()?.contains(item.originalID) == true }) {
            await set(idx) { $0.step = .failed; $0.failure = Self.keptReason }
            cleanUp(idx)
            return
        }
        do {
            // An interrupted add to Photos: adopt the copy it made, or make it again. Never two copies.
            if journal!.items[idx].step == .creating {
                if let found = await offMain({ store.findCopy(of: item.originalID, filename: item.copyFilename) }) {
                    await set(idx) { $0.copyID = found; $0.step = .created }
                    return
                }
                await set(idx) { $0.step = .backedUp }
            }
            if [.pending, .backingUp].contains(journal!.items[idx].step) || (journal!.items[idx].step == .backedUp && !fm.fileExists(atPath: p.raw.path)) {
                await set(idx) { $0.step = .backingUp }
                try await store.exportRAW(of: item.originalID, to: p.raw)
                let needs = await offMain { store.needsScriptMetadata(item.originalID) }
                await set(idx) { $0.step = .backedUp; $0.needsScriptMetadata = needs }
            }
            if journal!.items[idx].step == .rendered && !fm.fileExists(atPath: p.heic.path) { await set(idx) { $0.step = .backedUp } }
            if journal!.items[idx].step == .backedUp {
                if !fm.fileExists(atPath: p.raw.path) { try await store.exportRAW(of: item.originalID, to: p.raw) }
                // How the original is now, before its copy is made: an edit after this keeps it from being deleted, and
                // one made since Convert goes into the copy (0021 item 8).
                let edits = await offMain { store.editState(of: item.originalID) }
                await set(idx) { $0.editState = edits; if let edits { $0.hasEdits = edits.edited } }
                let q = journal!.quality
                let heic = p.heic, raw = p.raw, capturedAt = item.creationDate, renderRAW = renderRAW
                if journal!.items[idx].hasEdits {
                    let edit = p.dir.appendingPathComponent("\(idx)-edit")
                    try await store.exportRenderedEdit(of: item.originalID, to: edit)
                    try await Task.detached(priority: .userInitiated) { try Renderer.encodeRenderedEdit(edit, quality: q, capturedAt: capturedAt, to: heic) }.value
                } else {
                    try await Task.detached(priority: .userInitiated) { try renderRAW(raw, q, capturedAt, heic) }.value
                }
                await set(idx) { $0.step = .rendered }
            }
            connectionErrors = 0
        } catch {
            await failed(idx, error, retryFrom: .pending)
            cleanUp(idx)
        }
    }

    /// What an error means for its photo (S4 #6, #12, #13): a full disk and a dropped connection aren't the photo's
    /// fault, so it is tried again from `step`; anything else skips it.
    private func failed(_ idx: Int, _ error: Error, retryFrom step: RunJournal.Step) async {
        // A render that fails on a nearly full disk doesn't always say why.
        if Self.isOutOfSpace(error) || freeSpace().map({ $0 < SpaceEstimate.stopBelow }) == true {
            diskFull = true
            await set(idx) { $0.step = step }
        } else if Self.isConnectionProblem(error) {
            connectionErrors += 1
            // The third in a row looks like the connection, not the photo: the run waits, and that try doesn't count.
            let tries = (journal?.items[idx].tries ?? 0) + (probing || isOffline ? 0 : 1)
            await set(idx) {
                $0.tries = tries
                $0.step = tries >= Self.maxTries ? .failed : step
                $0.failure = tries >= Self.maxTries ? Self.reason(error) : nil
            }
        } else {
            connectionErrors = 0
            await set(idx) { $0.step = .failed; $0.failure = Self.reason(error) }
        }
    }

    /// Steps 3–4 of a few photos, in order: the copies in Photos in one change (the journal says "creating" first,
    /// so a crash here is found on resume), then for each: title, caption and keywords, and the first check; its
    /// backup goes once it passes.
    private func finish(_ idxs: [Int]) async {
        guard journal != nil else { return }
        let toCreate = idxs.filter { journal!.items[$0].step == .rendered }
        if !toCreate.isEmpty {
            for i in toCreate { journal!.items[i].step = .creating }
            await save()
            let requests = toCreate.compactMap { i -> CopyRequest? in
                guard let p = paths(i) else { return nil }
                let it = journal!.items[i]
                return CopyRequest(originalID: it.originalID, file: p.heic, filename: it.copyFilename)
            }
            var ids: [String]?
            do { ids = try await store.createCopies(requests) } catch {
                // One change failed as a whole: add them one at a time, so one bad photo doesn't skip the others.
                ids = nil
            }
            if quitAfterNextCopy { exit(0) }   // Test lab: a power cut before the journal records the copies
            for (n, i) in toCreate.enumerated() {
                var id = ids?[n]
                if id == nil {
                    do { id = try await store.createCopy(of: requests[n].originalID, file: requests[n].file, filename: requests[n].filename) }
                    catch {
                        await failed(i, error, retryFrom: .rendered)
                        if journal!.items[i].step == .failed { cleanUp(i) }
                        continue
                    }
                }
                let bytes = ((try? FileManager.default.attributesOfItem(atPath: requests[n].file.path)[.size]) as? NSNumber)?.int64Value
                journal!.items[i].copyID = id
                journal!.items[i].copyBytes = bytes
                journal!.items[i].step = .created
            }
            journal!.lastCopyAt = Date()
            await save()
        }
        for i in idxs where journal!.items[i].step == .created {
            guard let copyID = journal!.items[i].copyID else { continue }
            fullInARow = 0
            let it = journal!.items[i]
            if it.needsScriptMetadata { store.copyScriptMetadata(from: it.originalID, to: copyID) }
            let store = store
            let problems = await offMain { store.check(copyID: copyID, against: it.originalID) }
            if problems.isEmpty {
                await set(i) { $0.step = .checked }
            } else {
                await set(i) { $0.step = .failed; $0.failure = problems.joined(separator: "; ") }
            }
            cleanUp(i)
        }
    }

    /// Why an original can't be deleted: its copy doesn't pass the check, or it was edited after the copy was made
    /// (S5 #4). Empty when it can.
    private nonisolated static func whyKept(_ it: RunJournal.Item, _ store: PhotoStore) -> [String] {
        guard let copyID = it.copyID else { return ["The copy is missing"] }
        var problems = store.check(copyID: copyID, against: it.originalID)
        if let now = store.editState(of: it.originalID),
           (it.editState ?? EditState(edited: it.hasEdits)).differs(from: now) {
            problems.append("Edited in Photos after its copy was made")
        }
        return problems
    }

    /// `whyKept` for each of these photos, without holding up the window: thousands of them take minutes.
    private func checkAll(_ idxs: [Int], _ j: RunJournal) async -> [Int: [String]] {
        let store = store
        var out: [Int: [String]] = [:]
        for idx in idxs {
            let it = j.items[idx]
            out[idx] = await offMain { Self.whyKept(it, store) }
        }
        return out
    }

    /// Changes the journal in one go. Changing a long run's photos one by one copies the whole list each time.
    private func change(_ edit: (inout RunJournal) -> Void) {
        guard var j = journal else { return }
        edit(&j)
        journal = j
    }

    /// The check again, after the last copy, so anything that changed during the run is caught (S5 #2, 0017).
    private func secondCheck() async {
        guard let j = journal else { return }
        let found = await checkAll(j.items.indices.filter { j.items[$0].step == .checked && !j.items[$0].secondCheckPassed }, j)
        change { j in
            for (idx, problems) in found {
                if problems.isEmpty {
                    j.items[idx].secondCheckPassed = true
                } else {
                    j.items[idx].step = .failed
                    j.items[idx].failure = problems.joined(separator: "; ")
                }
            }
        }
        await save()
    }

    /// "Delete N originals" can wait for hours after the second check, and a copy can be deleted in Photos meanwhile.
    /// An original still in the library is only offered if its copy passes now (0004 item 2).
    private func recheckBeforeDelete() async {
        guard let j = journal else { return }
        let store = store
        let presence = await offMain { store.presence(of: j.deletable.map(\.originalID)) }
        let found = await checkAll(j.items.indices.filter { presence[j.items[$0].originalID] == .inLibrary }, j)
        change { j in
            for (idx, problems) in found where !problems.isEmpty {
                j.items[idx].step = .failed
                j.items[idx].failure = problems.joined(separator: "; ")
            }
        }
        await save()
    }

    static let keptReason = "In your “\(KeepAlbum.title)” album, so it’s kept"

    /// A photo can join the keep album after its copy was made. Its original is never offered for deletion.
    private func dropKept() async {
        let store = store
        guard let kept = await offMain({ store.keptIDs() }) else { return }
        change { j in
            for idx in j.items.indices where !j.items[idx].originalDeleted && kept.contains(j.items[idx].originalID) {
                j.items[idx].step = .failed
                j.items[idx].failure = Self.keptReason
            }
        }
        await save()
    }

    /// Asks once per round, at once, for every checked original. macOS's dialog is the only confirmation (S6 #1).
    private func requestDelete() async {
        let unattended = !ownerIsHere
        ownerIsHere = false
        checkingBeforeDelete = true
        // The keep album last: the check takes minutes on a long run, and a photo can join the album meanwhile.
        await recheckBeforeDelete()
        await dropKept()
        checkingBeforeDelete = false
        guard let j = journal else { return }
        let ids = j.deletable.map(\.originalID)
        guard !ids.isEmpty else {
            if j.inRecentlyDeleted.isEmpty { endRound() } else { journal?.phase = .emptying; await save() }
            return
        }
        if unattended, j.stepMode != true { onDeleteDialog?(ids.count) }
        do {
            try await store.delete(ids)
            let set = Set(ids)
            change { j in for i in j.items.indices where set.contains(j.items[i].originalID) { j.items[i].originalDeleted = true } }
            journal?.deletedAt = Date()
            journal?.deleteDeclined = false
            journal?.phase = .emptying
            deleteMessage = nil
        } catch PhotoStoreError.declined {
            journal?.deleteDeclined = true
            deleteMessage = nil
        } catch {
            journal?.deleteDeclined = true
            deleteMessage = error.localizedDescription
        }
        await save()
    }

    /// Whether every deleted original has left Recently Deleted. When this macOS can't see into Recently Deleted,
    /// only the owner's "I've deleted them" can say so.
    private func allEmptied(confirmed: Bool) async -> Bool {
        guard let j = journal else { return false }
        let store = store
        let p = await offMain { store.presence(of: j.inRecentlyDeleted.map(\.originalID)) }.values
        return p.allSatisfy { $0 == .gone || (confirmed && $0 == .goneOrRecentlyDeleted) }
    }

    /// "I've deleted them" (S6 #3): checks the originals are gone, or says how many are still there.
    func confirmEmptied() async {
        guard let j = journal, j.phase == .emptying else { return }
        let store = store
        let p = await offMain { store.presence(of: j.inRecentlyDeleted.map(\.originalID)) }.values
        let waiting = p.filter { $0 == .recentlyDeleted }.count
        let back = p.filter { $0 == .inLibrary }.count
        let emptied = await allEmptied(confirmed: true)
        guard journal?.phase == .emptying else { return }   // the run noticed by itself meanwhile
        if emptied {
            endRound()
            if journal?.phase == .converting { journal?.paused = false; drive(); wake() }
        } else if back > 0 {
            emptyMessage = "\(back) \(back == 1 ? "original is" : "originals are") back in your library. Delete \(back == 1 ? "it" : "them") again in Photos, or keep \(back == 1 ? "it" : "them")."
        } else {
            emptyMessage = "\(waiting) \(waiting == 1 ? "is" : "are") still in Recently Deleted."
        }
    }

    private func complete() {
        journal?.phase = .done
        journal?.doneAt = Date()
        saveSoon()
        finished = journal
    }

    /// Done on the last screen: the run is over. Its pairs are kept for the next-day check (S7), then the journal
    /// and its work folder go.
    func finish() {
        if let j = journal {
            checkNextDay(j, j.deletedOriginals)
            journals.archiveSoon(j)
            try? FileManager.default.removeItem(at: workDir(j))
        }
        journals.remove()
        journal = nil
        finished = nil
        emptyMessage = nil
        deleteMessage = nil
    }

    private func checkNextDay(_ j: RunJournal, _ items: [RunJournal.Item]) {
        let pairs = items.compactMap { i in i.copyID.map { NextDayCheck.Pair(originalID: i.originalID, copyID: $0) } }
        guard !pairs.isEmpty else { return }
        nextDay.add(NextDayCheck(runID: j.id, due: (j.doneAt ?? Date()).addingTimeInterval(24 * 3600), pairs: pairs))
    }

    private func stepText(_ idx: Int) -> String {
        guard let it = journal?.items[idx] else { return "" }
        let n = (journal?.processed ?? 0)
        return it.step == .checked ? "Photo \(n) of \(journal?.total ?? 0) (\(it.rawFilename)) converted and checked; its RAW backup is deleted."
            : "Photo \(n) of \(journal?.total ?? 0) (\(it.rawFilename)) skipped: \(it.failure ?? "")."
    }

    // MARK: - Undo (0008's roll back, 0011 item 5c)

    enum UndoOutcome: Equatable { case undone(copies: Int), needsRecovery(originals: Int), declined, failed(String) }

    /// Deletes the copies this run made (macOS confirms; they go to Recently Deleted) and leaves the originals as
    /// they were. If originals are in Recently Deleted, they must be recovered in Photos first. Photos from an earlier
    /// round, whose originals are gone for good, keep their copies: those are all that's left of them.
    func undo() async -> UndoOutcome {
        guard let j = journal, !isDriving, !undoing else { return .failed("The run is still going") }
        undoing = true
        defer { undoing = false }
        let store = store
        let presence = await offMain { store.presence(of: j.items.map(\.originalID)) }
        let missing = j.inRecentlyDeleted.filter { presence[$0.originalID] != .inLibrary }.count
        if missing > 0 { return .needsRecovery(originals: missing) }
        // Never the copy of an original that is no longer in the library, however it left.
        var copies = j.items.filter { presence[$0.originalID] == .inLibrary }.compactMap(\.copyID)
        for it in j.items where it.step == .creating && it.copyID == nil {
            if let found = await offMain({ store.findCopy(of: it.originalID, filename: it.copyFilename) }) { copies.append(found) }
        }
        if copies.isEmpty { discard(); return .undone(copies: 0) }
        do {
            try await store.delete(copies)
            discard()
            return .undone(copies: copies.count)
        } catch PhotoStoreError.declined {
            return .declined
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func discard() {
        if let j = journal {
            checkNextDay(j, j.emptied)
            journals.archiveSoon(j)
            try? FileManager.default.removeItem(at: workDir(j))
        }
        journals.remove()
        journal = nil
    }

    // MARK: -

    /// Writes the journal and returns once it is on disk. A step never goes on before that (0008 item 2).
    private func save() async {
        guard let j = journal else { return }
        let store = journals
        let failure: Error? = await withCheckedContinuation { c in store.enqueue(j) { c.resume(returning: $0) } }
        if let failure { saveFailed(failure) }
    }

    /// Writes the journal without waiting, for buttons. The next step's `save` waits for this one too.
    private func saveSoon() {
        guard let j = journal else { return }
        journals.enqueue(j) { [weak self] failure in
            if let failure { Task { @MainActor in self?.saveFailed(failure) } }
        }
    }

    /// On a full disk the run must not go on without its journal (0008): pause at the next photo.
    private func saveFailed(_ error: Error) {
        NSLog("RAW Merger: journal not saved: \(error)")
        journalFailed = true
    }

    /// The message, plus the error's domain and code, so a skip can be traced from the journal afterwards.
    nonisolated static func reason(_ error: Error) -> String {
        if error is PhotoStoreError { return error.localizedDescription }
        let n = error as NSError
        return "\(n.localizedDescription) (\(n.domain) \(n.code))"
    }

    /// PhotoKit's error domain (`PHPhotosErrorDomain`) and the codes the run tells apart.
    private nonisolated static let photosDomain = "PHPhotosErrorDomain"
    private nonisolated static let photosNotEnoughSpace = 3305
    private nonisolated static let photosConnection: Set<Int> = [3164, 3169]   // network access required, network error

    /// The network or iCloud, not the photo.
    nonisolated static func isConnectionProblem(_ error: Error) -> Bool {
        contains(error) { n in
            if n.domain == photosDomain { return photosConnection.contains(n.code) }
            if n.domain == NSURLErrorDomain { return n.code != NSURLErrorCancelled }
            // CloudKit: network unavailable or failed, service unavailable, rate limited, zone busy.
            return n.domain == "CKErrorDomain" && [3, 4, 6, 7, 23].contains(n.code)
        }
    }

    /// A full disk, however the error says it: Cocoa's out-of-space error, POSIX ENOSPC, or Photos' own (from an
    /// export or an add).
    nonisolated static func isOutOfSpace(_ error: Error) -> Bool {
        contains(error) { n in
            (n.domain == NSCocoaErrorDomain && n.code == NSFileWriteOutOfSpaceError)
                || (n.domain == NSPOSIXErrorDomain && n.code == Int(ENOSPC))
                || (n.domain == photosDomain && n.code == photosNotEnoughSpace)
        }
    }

    /// Whether an error, or one it was caused by, matches.
    private nonisolated static func contains(_ error: Error, _ matches: (NSError) -> Bool) -> Bool {
        var e: NSError? = error as NSError
        while let n = e {
            if matches(n) { return true }
            e = n.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// For the screenshot mode: shows a run in a given state without driving it.
    func show(_ j: RunJournal?, finished f: RunJournal? = nil, secondsLeft s: TimeInterval? = nil, driving: Bool = false,
              waiting w: Waiting? = nil, free: Int64? = nil) {
        journal = j; finished = f; secondsLeft = s; isDriving = driving; waiting = w; lastFree = free
    }
}
