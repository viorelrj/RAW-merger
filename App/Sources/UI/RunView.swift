import SwiftUI

/// M6 Progress (S4, S5, S6): Convert → Check → Delete originals → Empty Recently Deleted → Done. Only the current
/// step has words and a button (0011 item 3).
struct RunView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var engine: RunEngine

    init(app: AppModel) {
        self.app = app
        self.engine = app.engine
    }

    var body: some View {
        if let j = engine.finished ?? engine.journal {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Converting \(j.total) \(j.total == 1 ? "photo" : "photos")")
                        .font(.system(size: 22, weight: .bold))
                        .padding(.bottom, 20)
                    StepRow(number: 1, title: "Convert", state: state(.converting, j), meta: convertMeta(j)) { convertPanel(j) }
                    StepRow(number: 2, title: "Check", state: state(.checking, j), meta: checkMeta(j)) { checkPanel(j) }
                    StepRow(number: 3, title: "Delete originals", state: state(.deleting, j), meta: deleteMeta(j)) { deletePanel(j) }
                    StepRow(number: 4, title: "Empty Recently Deleted", state: state(.emptying, j), meta: j.phase == .done && j.anyOriginalDeleted ? "Done" : nil) { emptyPanel(j) }
                    if j.phase == .done { donePanel(j).padding(.top, 36) }
                }
                .frame(width: 480, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.top, 110)
                .padding(.bottom, 40)
            }
        }
    }

    // MARK: Step states

    private static let order: [RunJournal.Phase] = [.converting, .checking, .deleting, .emptying, .done]

    private func state(_ step: RunJournal.Phase, _ j: RunJournal) -> StepState {
        let a = Self.order.firstIndex(of: step)!, b = Self.order.firstIndex(of: j.phase)!
        if j.phase == .done, step == .emptying, !j.anyOriginalDeleted { return .skipped }
        if j.phase == .done, step == .deleting, !j.anyOriginalDeleted { return .skipped }
        return a < b ? .done : a == b ? .current : .todo
    }

    private func convertMeta(_ j: RunJournal) -> String? {
        guard j.phase != .converting else { return nil }
        var parts = ["\(j.converted) converted"]
        if j.left > 0 { parts.append("\(j.left) \(j.stopped == true ? "not converted" : "to do")") }
        if j.skipped > 0 { parts.append("\(j.skipped) skipped") }
        return parts.joined(separator: " · ")
    }

    private func checkMeta(_ j: RunJournal) -> String? {
        guard Self.order.firstIndex(of: j.phase)! > 1 else { return nil }
        let ok = j.items.filter(\.secondCheckPassed).filter { $0.step == .checked }.count
        return ok == j.total && j.left == 0 ? "All \(ok) OK" : "\(ok) OK"
    }

    private func deleteMeta(_ j: RunJournal) -> String? {
        guard j.anyOriginalDeleted, j.phase != .deleting else { return nil }
        return j.phase == .emptying ? "\(j.inRecentlyDeleted.count) in Recently Deleted" : "\(j.deletedOriginals.count) deleted"
    }

    // MARK: Panels

    @ViewBuilder private func convertPanel(_ j: RunJournal) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(j.processed)").font(.system(size: 34, weight: .bold)).monospacedDigit()
            Text("of \(j.total)").font(.system(size: 15)).foregroundStyle(.secondary)
        }
        ProgressView(value: Double(j.processed), total: Double(max(j.total, 1)))
            .accessibilityLabel("Photos converted")
        Text(convertStatus(j)).font(.system(size: 13)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
            stopHereButton(j)
            Spacer()
            if engine.waiting == .space {
                Button("Storage Settings…") { AppModel.openStorageSettings() }.prominentAction()
            } else if engine.isDriving {
                Button(engine.isPausing ? "Pausing…" : "Pause") { engine.pause() }.secondaryAction()
                    .disabled(engine.isPausing || engine.isStopping)
            } else {
                Button("Continue") { engine.resume() }.prominentAction()
            }
        }
    }

    /// Stop here (0022): ends the run with the photos done so far.
    @ViewBuilder private func stopHereButton(_ j: RunJournal) -> some View {
        if engine.canStopHere || engine.isStopping {
            Button(engine.isStopping ? "Stopping…" : "Stop here") { engine.stopHere() }.secondaryAction()
                .disabled(engine.isStopping)
                .help("Converts no more photos. macOS then asks to delete the originals of the photos done so far. The rest stay as they are.")
        }
    }

    private func convertStatus(_ j: RunJournal) -> String {
        if engine.isStopping { return "Finishing the photos in progress. Then macOS asks to delete the originals done so far." }
        var parts: [String] = []
        let free = engine.lastFree?.bytesText ?? "too little"
        if !engine.isDriving {
            parts.append(engine.journalFailed ? "Paused: this Mac is low on space. Free some space, then Continue" : "Paused")
        } else {
            switch engine.waiting {
            case .clearing: parts.append("Low on space: \(free) free. Giving macOS a few minutes to clear some")
            case .space: parts.append("Waiting for space: \(free) free. Continues by itself at \(SpaceEstimate.continueAbove.bytesText)")
            case .connection: parts.append("Waiting for the connection to iCloud. Tries again every minute")
            case nil: parts.append(engine.secondsLeft.map(Self.duration) ?? "Starting…")
            }
        }
        if j.left > 0 { parts.append("\(j.left) to do") }
        if j.skipped > 0 { parts.append("\(j.skipped) skipped") }
        return parts.joined(separator: " · ")
    }

    static func duration(_ s: TimeInterval) -> String {
        if s < 60 { return "Less than a minute left" }
        let m = Int((s / 60).rounded())
        if m < 60 { return "About \(m) min left" }
        return "About \(m / 60) h \(m % 60) min left"
    }

    @ViewBuilder private func checkPanel(_ j: RunJournal) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Checking the copies.").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func deletePanel(_ j: RunJournal) -> some View {
        let n = j.deletable.count
        if j.deleteDeclined {
            Text(engine.deleteMessage ?? "Nothing was deleted. Your originals are as they were.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            if j.willConvertMore {
                Text("Converting \(j.left) more needs room on this Mac: \(engine.lastFree?.bytesText ?? "too little") is free. It continues by itself at \(SpaceEstimate.continueAbove.bytesText).")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                stopHereButton(j)
                if engine.canKeepConverting {
                    Button("Keep converting") { engine.keepConverting() }.secondaryAction()
                }
                Button("Delete \(n) \(n == 1 ? "original" : "originals")") { engine.retryDelete() }.prominentAction()
            }
        } else if engine.checkingBeforeDelete {
            checkPanel(j)
        } else {
            Text("Confirm in the macOS dialog. They move to Recently Deleted.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func emptyPanel(_ j: RunJournal) -> some View {
        let n = j.inRecentlyDeleted.count
        Text("In Photos, open Recently Deleted and delete the newest \(n) \(n == 1 ? "item" : "items"). That frees \(RunJournal.freed(j.inRecentlyDeleted).bytesText).")
            .font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
        if j.willConvertMore {
            Text("Then it converts the \(j.left) \(j.left == 1 ? "photo" : "photos") left by itself.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        } else if j.stopped == true {
            Text("You can quit now and do this later: RAW Merger remembers where it stopped.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
        HStack(spacing: 10) {
            stopHereButton(j)
            Button("Open Photos") { AppModel.openPhotos() }.secondaryAction()
            Button("I’ve deleted them") { Task { await engine.confirmEmptied() } }.prominentAction()
        }
        if let m = engine.emptyMessage {
            Text(m).font(.system(size: 13)).foregroundStyle(.orange)
        }
        Text("Apple doesn’t let apps delete from Recently Deleted. Confirming checks they’re gone.")
            .font(.system(size: 12)).foregroundStyle(.secondary)
    }

    @ViewBuilder private func donePanel(_ j: RunJournal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(j.anyOriginalDeleted ? "\(j.freedBytes.bytesText) freed" : "Nothing was freed")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(j.anyOriginalDeleted ? Color.green : Color.primary)
            Text(doneNote(j)).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Done") { app.doneWithRun() }.prominentAction()
        }
    }

    private func doneNote(_ j: RunJournal) -> String {
        var s = ""
        if j.skipped > 0 { s += "\(j.skipped) \(j.skipped == 1 ? "photo was" : "photos were") skipped and kept as they were. " }
        if j.left > 0 { s += "\(j.left) \(j.left == 1 ? "photo wasn’t" : "photos weren’t") converted: \(j.left == 1 ? "it’s" : "they’re") selected again in the gallery. " }
        if j.copiesMade > 0 { s += "The copies are in the album “\(ConvertedAlbum.title)”." }
        return s
    }
}

/// One step: a dot (done, current, to do), its name, and a short result once done. The current step shows its panel.
struct StepRow<Panel: View>: View {
    typealias State = StepState
    let number: Int
    let title: String
    let state: State
    let meta: String?
    @ViewBuilder let panel: () -> Panel

    init(number: Int, title: String, state: StepState, meta: String?, @ViewBuilder panel: @escaping () -> Panel) {
        self.number = number
        self.title = title
        self.state = state
        self.meta = meta
        self.panel = panel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                dot
                Text(title)
                    .font(.system(size: 14, weight: state == .current ? .semibold : .regular))
                    .foregroundStyle(state == .todo || state == .skipped ? .secondary : .primary)
                Spacer()
                if let meta { Text(meta).font(.system(size: 13)).foregroundStyle(.secondary) }
            }
            .frame(height: 44)
            if state == .current {
                VStack(alignment: .leading, spacing: 12) { panel() }
                    .padding(.leading, 34)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(state == .current ? .isSelected : [])
    }

    @ViewBuilder private var dot: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(Color.green)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            case .current:
                Circle().fill(Color.accentColor)
                Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            case .todo, .skipped:
                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5)
                Text(state == .skipped ? "–" : "\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

enum StepState { case done, current, todo, skipped }
