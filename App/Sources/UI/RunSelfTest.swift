import Foundation

/// The part of `--app-selftest` for runs that keep going (0021) and Stop here (0022), against the in-memory library.
extension AppSelfTest {
    /// A fake library with these photos, and an engine on it. The waits are a few hundredths of a second.
    private static func setUp(_ name: String, _ ids: [String], _ raw: URL, _ tmp: URL) -> (FakePhotoStore, RunEngine) {
        let s = FakePhotoStore(); s.sampleRAW = raw
        for id in ids { s.addOriginal(id) }
        return (s, makeEngine(s, tmp.appendingPathComponent(name)))
    }

    private static func step(_ e: RunEngine, _ id: String) -> RunJournal.Item? {
        (e.finished ?? e.journal)?.items.first { $0.originalID == id }
    }

    static func continuous(_ samples: Samples, _ tmp: URL) async {
        pastRuns(tmp)
        errors()
        guard let raw = samples.raw else { return }
        await rounds(raw, tmp)
        await declinedRound(raw, tmp)
        await waitsForSpace(raw, tmp)
        await fullDisk(raw, tmp)
        await connection(raw, tmp)
        await changedOriginals(raw, tmp)
        await stopWhileConverting(raw, tmp)
        await stopWhenNotConverting(raw, tmp)
        await undoAfterRound(raw, tmp)
    }

    // MARK: S4 #12, #14: low on space, a round

    private static func rounds(_ raw: URL, _ tmp: URL) async {
        let ids = (0..<30).map { "r\($0)" }
        let (s, e) = setUp("round", ids, raw, tmp)
        var free: Int64 = 50_000_000_000
        var told: [Int] = []
        e.freeSpace = { free }
        e.onDeleteDialog = { told.append($0) }
        s.onExport = { id in if id == "r10" { free = 1_500_000_000 } }
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e, until: { $0.waiting == .clearing || $0.journal?.phase == .emptying })
        expect(e.waiting == .clearing && s.deleteCalls.isEmpty, "low on space: macOS first gets time to clear some")
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        let first = s.deleteCalls.first ?? []
        expect(s.deleteCalls.count == 1 && first.count >= 10 && first.count < 30, "low on space halfway: macOS asks to delete the originals done so far (\(first.count) of 30)")
        expect(first.count == e.journal?.converted, "the photos in progress are finished before that")
        expect(told == [first.count], "a notification goes out when the delete dialog opens by itself")
        expect(e.journal?.left == 30 - first.count && e.journal?.skipped == 0, "the photos left are to do, not skipped")
        let made = s.createCalls
        try? await Task.sleep(for: .milliseconds(100))
        expect(e.journal?.phase == .emptying && s.createCalls == made, "nothing is converted while the originals are in Recently Deleted")
        s.emptyRecentlyDeleted()
        await waitIdle(e, until: { $0.waiting == .space })
        expect(e.waiting == .space && e.journal?.phase == .converting, "after that the run waits until there really is room")
        free = 2_500_000_000
        try? await Task.sleep(for: .milliseconds(100))
        expect(s.createCalls == made, "2.5 GB isn't enough to go on")
        free = 3_000_000_000
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(s.createCalls == 30 && s.deleteCalls.count == 2, "at 3 GB it converts the rest by itself, and asks once more at the end")
        expect(Set(s.deleteCalls.flatMap { $0 }) == Set(ids) && s.deleteCalls.flatMap { $0 }.count == 30, "every original is deleted once, in one round or the other")
        expect(e.journal?.inRecentlyDeleted.count == 30 - first.count, "Recently Deleted counts only this round's originals")
        await e.confirmEmptied()
        expect(e.emptyMessage == "\(30 - first.count) are still in Recently Deleted.", "so does I've deleted them")
        s.emptyRecentlyDeleted()
        await waitIdle(e)
        expect(e.finished?.converted == 30 && e.finished?.left == 0, "the run ends when every photo is done")
        e.finish()
        expect(e.nextDay.checks.first?.pairs.count == 30, "the next-day check covers every round")

        // macOS clears enough by itself: no dialog.
        let (s2, e2) = setUp("clears", ids, raw, tmp)
        var free2: Int64 = 1_500_000_000
        e2.freeSpace = { free2 }; e2.clearTime = 60
        s2.declineNextDelete = true
        e2.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e2, until: { $0.waiting != nil })
        free2 = 4_000_000_000
        await waitIdle(e2)
        expect(e2.journal?.converted == 30 && s2.deleteCalls.count == 1, "if macOS clears enough by itself, the run asks only at the end")

        // Nothing left for macOS to clear: asks at once.
        let (s3, e3) = setUp("nothing-to-clear", ids, raw, tmp)
        var free3: Int64 = 50_000_000_000
        e3.freeSpace = { free3 }; e3.clearableSpace = { free3 }; e3.clearTime = 60
        s3.onExport = { id in if id == "r8" { free3 = 1_900_000_000 } }
        e3.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e3, until: { $0.journal?.phase == .emptying })
        expect(s3.deleteCalls.count == 1 && (e3.journal?.left ?? 0) > 0, "when macOS has nothing left to clear, it asks at once")
        e3.pause(); await waitIdle(e3)
    }

    private static func declinedRound(_ raw: URL, _ tmp: URL) async {
        let ids = (0..<20).map { "d\($0)" }
        let (s, e) = setUp("declined", ids, raw, tmp)
        var free: Int64 = 50_000_000_000
        e.freeSpace = { free }; e.clearTime = 0
        s.declineNextDelete = true
        s.onExport = { id in if id == "d6" { free = 1_000_000_000 } }
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e, until: { $0.journal?.deleteDeclined == true })
        let made = s.createCalls
        try? await Task.sleep(for: .milliseconds(100))
        expect(e.isDriving && e.journal?.phase == .deleting && s.deleteCalls.count == 1 && s.createCalls == made,
               "Don't Allow halfway: nothing is deleted, nothing is converted, and it doesn't ask again by itself")
        expect(ids.allSatisfy { s.photos[$0]?.presence == .inLibrary }, "every original is still there")
        s.onExport = nil
        free = 5_000_000_000
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(s.createCalls == 20 && s.deleteCalls.last?.count == 20, "with room again it goes on by itself, and asks for all of them at the end")
        e.pause(); await waitIdle(e)

        // Delete N originals after Don't Allow, long before the next look at the free space.
        let (s2, e2) = setUp("declined-retry", ids, raw, tmp)
        var free2: Int64 = 50_000_000_000
        var told = 0
        e2.freeSpace = { free2 }; e2.clearTime = 0; e2.spacePollInterval = 0.02
        e2.onDeleteDialog = { _ in told += 1 }
        s2.declineNextDelete = true
        s2.onExport = { id in if id == "d6" { free2 = 1_000_000_000; e2.spacePollInterval = 60 } }
        e2.start(ids.map { item($0) }, quality: 90)
        // One look with the short wait is needed before clearTime counts, so give it its chance to get there.
        await waitIdle(e2, until: { $0.journal?.deleteDeclined == true })
        e2.retryDelete()
        await waitIdle(e2, until: { $0.journal?.phase == .emptying })
        expect(e2.journal?.phase == .emptying && s2.deleteCalls.count == 2, "Delete N originals asks again at once")
        expect(told == 1, "no notification for a dialog the owner opened")
        e2.pause(); await waitIdle(e2)
    }

    private static func waitsForSpace(_ raw: URL, _ tmp: URL) async {
        let (s, e) = setUp("no-room", ["l1", "l2", "l3"], raw, tmp)
        var free: Int64 = 500_000_000
        e.freeSpace = { free }
        e.start([item("l1"), item("l2"), item("l3")], quality: 90)
        await waitIdle(e, until: { $0.waiting == .space })
        try? await Task.sleep(for: .milliseconds(300))
        expect(e.waiting == .space && e.lastFree == 500_000_000 && s.exports.isEmpty && s.deleteCalls.isEmpty && e.journal?.skipped == 0,
               "low on space with no photo done: it waits, and nothing is skipped or deleted")
        e.pause(); await waitIdle(e)
        expect(e.journal?.paused == true && e.waiting == nil, "Pause works while waiting for space")
        free = 50_000_000_000
        e.resume()
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(e.journal?.converted == 3, "Continue converts them once there is room")
        e.pause(); await waitIdle(e)
    }

    private static func fullDisk(_ raw: URL, _ tmp: URL) async {
        let (s, e) = setUp("full-disk", ["o1", "o2"], raw, tmp)
        s.outOfSpaceOnExport = ["o1"]
        e.start([item("o1"), item("o2")], quality: 90)
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(e.journal?.converted == 2 && e.journal?.skipped == 0 && s.createCalls == 2, "a photo that hits a full disk is tried again, not skipped")
        e.pause(); await waitIdle(e)
    }

    private static func errors() {
        let photos = { (code: Int) in NSError(domain: "PHPhotosErrorDomain", code: code) }
        expect(RunEngine.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError))
               && RunEngine.isOutOfSpace(NSError(domain: "X", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))]))
               && RunEngine.isOutOfSpace(photos(3305))
               && !RunEngine.isOutOfSpace(PhotoStoreError.missing) && !RunEngine.isOutOfSpace(photos(3169)), "out-of-space errors are recognised, Photos' own too; others aren't")
        expect(RunEngine.isConnectionProblem(photos(3169)) && RunEngine.isConnectionProblem(photos(3164))
               && RunEngine.isConnectionProblem(NSError(domain: "X", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)]))
               && !RunEngine.isConnectionProblem(photos(3305)) && !RunEngine.isConnectionProblem(PhotoStoreError.missing), "network and iCloud errors are recognised, others aren't")
        expect(RunEngine.reason(photos(3169)).hasSuffix("(PHPhotosErrorDomain 3169)"), "a skip records the error's code")
    }

    // MARK: S4 #13: network errors

    private static func connection(_ raw: URL, _ tmp: URL) async {
        let ids = (0..<12).map { "n\($0)" }
        let (s, e) = setUp("network", ids, raw, tmp)
        s.networkErrors = ["n1": 2, "n4": 99]
        s.declineNextDelete = true
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e, until: { $0.journal?.phase == .deleting || $0.waiting == .connection })
        let nextAfterFirstTry = s.exports.lastIndex(of: "n1") ?? 0
        expect(step(e, "n1")?.step != .failed && nextAfterFirstTry >= 11, "a photo with a network error is tried again after the others, not skipped")
        e.stopHere()
        await waitIdle(e)
        expect((e.journal?.converted ?? 0) >= 10, "the others aren't held up by it")

        // Skipped after 3 tries, when others get through in between.
        let (s3, e3) = setUp("network-bad", ids, raw, tmp)
        s3.networkErrors = ["n4": 99]
        var bad = RunJournal(items: ids.map { item($0) }, quality: 90)
        bad.items[4].tries = 2
        try? JournalStore(url: tmp.appendingPathComponent("network-bad/run.json")).save(bad)
        let e3b = makeEngine(s3, tmp.appendingPathComponent("network-bad"))
        _ = e3
        e3b.resume()
        await waitIdle(e3b, until: { $0.journal?.phase == .emptying })
        expect(step(e3b, "n4")?.step == .failed && step(e3b, "n4")?.failure?.contains("3169") == true && s3.photos["n4"]?.presence == .inLibrary,
               "after its third try it is skipped, with the reason, and its original is kept")
        expect(e3b.journal?.converted == 11, "the rest are converted")
        e3b.pause(); await waitIdle(e3b)

        // Offline: waits, skips nothing, and goes on when the connection is back.
        let (s2, e2) = setUp("offline", ids, raw, tmp)
        s2.onExport = { id in if id == "n5" { s2.offline = true } }
        e2.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e2, until: { $0.waiting == .connection })
        try? await Task.sleep(for: .milliseconds(400))
        let tries = e2.journal?.items.compactMap(\.tries).max() ?? 0
        expect(e2.waiting == .connection && e2.journal?.skipped == 0 && tries <= 1, "offline: it waits, and the tries meanwhile don't count")
        s2.onExport = nil; s2.offline = false
        await waitIdle(e2, until: { $0.journal?.phase == .emptying })
        expect(e2.journal?.converted == 12 && s2.createCalls == 12, "back online, it converts the rest by itself, each once")
        e2.pause(); await waitIdle(e2)
    }

    // MARK: S5 #4: originals changed during the run

    private static func changedOriginals(_ raw: URL, _ tmp: URL) async {
        let (s, e) = setUp("edited", ["e1", "e2", "e3", "e4", "e5"], raw, tmp)
        s.sampleEdit = raw
        s.edits = ["e2": 100, "e3": 100]
        s.declineNextDelete = true
        s.onExport = { id in if id == "e4" { s.edits["e4"] = 50; s.photos["e5"]?.presence = .recentlyDeleted } }
        e.start([item("e1"), item("e2", edits: true), item("e3", edits: true), item("e4"), item("e5")], quality: 90)
        await waitIdle(e)
        expect(step(e, "e4")?.step == .checked && step(e, "e4")?.hasEdits == true, "an edit made after Convert but before the photo's turn goes into its copy")
        expect(step(e, "e5")?.step == .failed, "an original deleted in Photos before its turn is skipped")
        s.edits["e1"] = 10     // edited after its copy was made
        s.edits["e2"] = 140    // edited again
        e.retryDelete()
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(Set(s.deleteCalls.last ?? []) == ["e3", "e4"], "an original edited after its copy was made is not deleted")
        expect(step(e, "e1")?.step == .failed && step(e, "e2")?.step == .failed && s.photos["e1"]?.presence == .inLibrary, "it is counted as skipped, and kept")
        let copy = step(e, "e1")?.copyID
        expect(copy.flatMap { s.photos[$0]?.presence } == .inLibrary, "and so is its copy")
        e.pause(); await waitIdle(e)
    }

    // MARK: S4 #15: Stop here

    private static func stopWhileConverting(_ raw: URL, _ tmp: URL) async {
        let ids = (0..<40).map { "s\($0)" }
        let (s, e) = setUp("stop", ids, raw, tmp)
        var told = 0
        e.onDeleteDialog = { _ in told += 1 }
        s.onExport = { [weak e] id in if id == "s12" { Task { @MainActor in e?.stopHere() } } }
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        let done = Set(e.journal?.items.filter { $0.step == .checked }.map(\.originalID) ?? [])
        expect(done.count >= 9 && done.count < 25, "Stop here finishes the photos in progress and converts no more (\(done.count) of 40)")
        expect(s.deleteCalls.count == 1 && Set(s.deleteCalls[0]) == done, "macOS then asks to delete exactly the originals done so far")
        expect(e.journal?.skipped == 0 && e.journal?.left == 40 - done.count, "the rest count as not converted, not as skipped")
        expect(ids.allSatisfy { done.contains($0) || s.photos[$0]?.presence == .inLibrary }, "their originals are untouched")
        expect(s.createCalls == done.count, "and they have no copy")
        expect(told == 0, "no notification: the owner is there")
        expect(!e.canStopHere, "Stop here is offered once")

        // Quit now, and come back later: it goes on with Recently Deleted, not with converting.
        let later = makeEngine(s, tmp.appendingPathComponent("stop"))
        e.pause(); await waitIdle(e)
        later.resume()
        s.emptyRecentlyDeleted()
        await waitIdle(later)
        expect(later.finished?.left == 40 - done.count && s.createCalls == done.count, "after quitting, a stopped run ends without converting more")
        later.finish()
        expect(later.nextDay.checks.first?.pairs.count == done.count, "the next-day check covers the photos done")

        // Power cut right after Stop here, while a copy was being added to Photos: it is found, not left behind.
        let (s2, _) = setUp("stop-cut", ["c1", "c2", "c3"], raw, tmp)
        var cut = RunJournal(items: [item("c1"), item("c2"), item("c3")], quality: 90)
        cut.items[0].step = .creating
        cut.stopped = true
        s2.photos["copy-before"] = .init(date: nil, hasRAW: false, copyOf: "c1", filename: cut.items[0].copyFilename)
        try? JournalStore(url: tmp.appendingPathComponent("stop-cut/run.json")).save(cut)
        let e2 = makeEngine(s2, tmp.appendingPathComponent("stop-cut"))
        e2.resume()
        await waitIdle(e2, until: { $0.journal?.phase == .emptying })
        expect(s2.deleteCalls == [["c1"]] && s2.createCalls == 0 && s2.exports.isEmpty, "Resume after Stop here and a power cut converts nothing more")
        e2.pause(); await waitIdle(e2)
    }

    private static func stopWhenNotConverting(_ raw: URL, _ tmp: URL) async {
        // Paused, then Don't Allow, then on with converting after all.
        let ids = (0..<20).map { "t\($0)" }
        let (s, e) = setUp("stop-paused", ids, raw, tmp)
        s.onExport = { [weak e] id in if id == "t7" { Task { @MainActor in e?.pause() } } }
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e)
        s.onExport = nil
        expect(e.journal?.paused == true && e.canStopHere, "a paused run offers Stop here")
        s.declineNextDelete = true
        e.stopHere()
        await waitIdle(e)
        let done = e.journal?.converted ?? 0
        expect(e.journal?.deleteDeclined == true && done > 0 && done < 20 && s.deleteCalls.count == 1, "Stop here on a paused run goes to the delete dialog")
        expect(e.canKeepConverting && ids.allSatisfy { s.photos[$0]?.presence == .inLibrary }, "after Don't Allow nothing is deleted, and Keep converting is offered")
        e.keepConverting()
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        expect(s.createCalls == 20 && s.deleteCalls.last?.count == 20, "Keep converting does the rest, each once")
        e.pause(); await waitIdle(e)

        // While waiting for space with nothing done, and while a round waits for Recently Deleted.
        let (s2, e2) = setUp("stop-waiting", ids, raw, tmp)
        e2.freeSpace = { 1_000_000_000 }; e2.spacePollInterval = 60
        e2.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e2, until: { $0.waiting == .space })
        e2.stopHere()
        await waitIdle(e2)
        expect(e2.finished?.left == 20 && s2.exports.isEmpty && s2.deleteCalls.isEmpty, "Stop here while waiting for space ends the run at once")

        let (s3, e3) = setUp("stop-round", ids, raw, tmp)
        var free: Int64 = 50_000_000_000
        e3.freeSpace = { free }; e3.clearTime = 0
        s3.onExport = { id in if id == "t6" { free = 1_000_000_000 } }
        e3.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e3, until: { $0.journal?.phase == .emptying })
        let made = s3.createCalls
        e3.stopHere()
        free = 50_000_000_000
        s3.emptyRecentlyDeleted()
        await waitIdle(e3)
        expect(e3.finished?.left == 20 - made && s3.createCalls == made && s3.deleteCalls.count == 1, "Stop here during a round ends the run after Recently Deleted")

        // Offline.
        let (s4, e4) = setUp("stop-offline", ids, raw, tmp)
        s4.offline = true; e4.connectionPollInterval = 60
        e4.start(ids.map { item($0) }, quality: 90)
        // The first look comes after 3 errors; the wait after that is a minute, so Stop here must cut it short.
        await waitIdle(e4, until: { $0.waiting == .connection })
        e4.stopHere()
        await waitIdle(e4)
        expect(e4.finished?.left == 20 && e4.finished?.skipped == 0, "Stop here works while waiting for the connection")
    }

    // MARK: S4 #9: Undo after a round

    private static func undoAfterRound(_ raw: URL, _ tmp: URL) async {
        let ids = (0..<20).map { "u\($0)" }
        let (s, e) = setUp("undo-round", ids, raw, tmp)
        var free: Int64 = 50_000_000_000
        e.freeSpace = { free }; e.clearTime = 0
        s.onExport = { [weak e] id in
            if id == "u6" { free = 1_000_000_000 }
            if id == "u15" { Task { @MainActor in e?.pause() } }
        }
        e.start(ids.map { item($0) }, quality: 90)
        await waitIdle(e, until: { $0.journal?.phase == .emptying })
        let gone = e.journal?.inRecentlyDeleted ?? []
        s.emptyRecentlyDeleted()
        free = 50_000_000_000
        await waitIdle(e)
        let later = (e.journal?.converted ?? 0) - gone.count
        expect(e.journal?.paused == true && later > 0, "paused after the first round, with more photos converted")
        let r = await e.undo()
        expect(r == .undone(copies: later), "Undo deletes the copies whose originals are still there")
        expect(!gone.isEmpty && gone.allSatisfy { $0.copyID.flatMap { s.photos[$0]?.presence } == .inLibrary }, "and never the copy of an original that is gone")
        expect(e.nextDay.checks.first?.pairs.count == gone.count, "those still get their next-day check")
    }

    // MARK: S4 #16: the last 10 journals

    private static func pastRuns(_ tmp: URL) {
        let store = JournalStore(url: tmp.appendingPathComponent("past/run.json"))
        for n in 0..<12 {
            var j = RunJournal(items: [item("p\(n)")], quality: 90)
            j.startedAt = Date(timeIntervalSince1970: 1_700_000_000 + Double(n))
            store.archive(j)
        }
        let kept = ((try? FileManager.default.contentsOfDirectory(at: store.pastRuns, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(RunJournal.self, from: $0) } }
        expect(Set(kept.map { $0.items[0].originalID }) == Set((2..<12).map { "p\($0)" }), "the journals of the last 10 runs are kept")
        // A journal from before 0021 has none of the new fields.
        var old = RunJournal(items: [item("old")], quality: 90)
        old.items[0].step = .checked
        let text = String(decoding: (try? JSONEncoder().encode(old)) ?? Data(), as: UTF8.self)
        let back = try? JSONDecoder().decode(RunJournal.self, from: Data(text.utf8))
        expect(!text.contains("stopped") && !text.contains("emptied") && !text.contains("tries") && back == old, "a run started by an older version can still be resumed")
    }
}
