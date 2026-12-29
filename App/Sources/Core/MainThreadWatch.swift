import Foundation
import Darwin

/// Notices when the app freezes: a background thread asks the main thread to answer every few milliseconds, and an
/// answer that takes longer than `threshold` is a freeze. For each one it keeps how long it took, what the app was
/// doing (`context`) and where the main thread was stuck. Used by `--freeze-check`, and by the app itself, which
/// writes freezes to a log on this Mac. It reads no photo, name or place, so neither does the log.
final class MainThreadWatch: @unchecked Sendable {
    struct Freeze {
        let at: Date
        var seconds: Double
        let context: String
        /// The main thread's calls when the freeze was noticed, innermost first.
        let stack: [String]
    }

    /// From a quarter of a second on, Apple counts a delay as a hang.
    static let hang = 0.25

    private let threshold: Double
    private let interval: Double
    private let lock = NSLock()
    private var _context = ""
    private var freezes: [Freeze] = []
    private var worst = 0.0
    private var running = false
    private let main: thread_t
    private let stackLow: UInt
    private let stackHigh: UInt
    /// Called on the watching thread when a freeze ends, and once with `ended` false when one has lasted 2 seconds, in
    /// case the app is force-quit before it ends.
    var onFreeze: ((_ f: Freeze, _ ended: Bool) -> Void)?

    /// Make it on the main thread.
    init(threshold: Double = MainThreadWatch.hang, interval: Double = 0.05) {
        dispatchPrecondition(condition: .onQueue(.main))
        self.threshold = threshold
        self.interval = interval
        main = mach_thread_self()
        stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
        stackLow = stackHigh - UInt(pthread_get_stacksize_np(pthread_self()))
    }

    /// What the app is doing, for the report.
    var context: String {
        get { lock.withLock { _context } }
        set { lock.withLock { _context = newValue } }
    }

    func start() {
        guard !running else { return }
        running = true
        let t = Thread { [weak self] in
            // Once without stopping anything, so Swift's one-time setup never happens while the main thread is held.
            _ = self?.mainStack(hold: false)
            while let self, self.lock.withLock({ self.running }) {
                self.ping()
                Thread.sleep(forTimeInterval: self.interval)
            }
        }
        t.name = "Main thread watch"
        t.qualityOfService = .userInteractive
        t.start()
    }

    func stop() { lock.withLock { running = false } }

    /// The longest wait and the freezes since the last call.
    func collect() -> (worst: Double, freezes: [Freeze]) {
        lock.withLock {
            defer { worst = 0; freezes = [] }
            return (worst, freezes)
        }
    }

    /// Uptime doesn't count the time the Mac is asleep.
    private static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func ping() {
        let answered = DispatchSemaphore(value: 0)
        let asked = Self.now()
        DispatchQueue.main.async { answered.signal() }
        if answered.wait(timeout: .now() + threshold) == .success {
            let took = Self.now() - asked
            lock.withLock { worst = max(worst, took) }
            return
        }
        var f = Freeze(at: Date().addingTimeInterval(-threshold), seconds: threshold, context: context, stack: mainStack(hold: true))
        if answered.wait(timeout: .now() + 2 - threshold) == .timedOut {
            f.seconds = Self.now() - asked
            onFreeze?(f, false)
            answered.wait()
        }
        f.seconds = Self.now() - asked
        lock.withLock { worst = max(worst, f.seconds); freezes.append(f) }
        onFreeze?(f, true)
    }

    // MARK: Where the main thread is

    private static let maxFrames = 128
    private let frames = UnsafeMutablePointer<UInt>.allocate(capacity: MainThreadWatch.maxFrames)
    deinit { frames.deallocate() }

    private func mainStack(hold: Bool) -> [String] {
        let n = walk(hold: hold)
        return (0..<n).compactMap { Self.name(frames[$0], isReturnAddress: $0 > 0) }
    }

    /// Follows the main thread's frame pointers while it is held for an instant. Nothing here may allocate or lock: the
    /// main thread could be holding that very lock.
    private func walk(hold: Bool) -> Int {
        #if arch(arm64)
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        let words = Int(count)
        if hold, thread_suspend(main) != KERN_SUCCESS { return 0 }
        let ok = withUnsafeMutablePointer(to: &state) { p in
            p.withMemoryRebound(to: natural_t.self, capacity: words) { thread_get_state(main, ARM_THREAD_STATE64, $0, &count) }
        }
        var n = 0
        if ok == KERN_SUCCESS {
            let mask: UInt = 0x0000_007F_FFFF_FFFF   // drops pointer signing and Swift's async-frame mark
            frames[0] = UInt(state.__pc) & mask
            n = 1
            var fp = UInt(state.__fp) & mask
            while n < Self.maxFrames, fp >= stackLow, fp <= stackHigh - 16, fp % 8 == 0,
                  let frame = UnsafePointer<UInt>(bitPattern: fp) {
                frames[n] = frame[1] & mask
                n += 1
                let next = frame[0] & mask
                if next <= fp { break }
                fp = next
            }
        }
        if hold { thread_resume(main) }
        return n
        #else
        return 0
        #endif
    }

    private static func name(_ address: UInt, isReturnAddress: Bool) -> String? {
        guard address > 1 else { return nil }
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: isReturnAddress ? address - 1 : address), &info) != 0 else { return nil }
        let image = info.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?"
        guard let raw = info.dli_sname else { return image }
        let symbol = String(cString: raw)
        guard let demangled = swiftDemangle(raw, strlen(raw), nil, nil, 0) else { return "\(image)  \(symbol)" }
        defer { free(demangled) }
        return "\(image)  \(String(cString: demangled))"
    }
}

@_silgen_name("swift_demangle")
private func swiftDemangle(_ name: UnsafePointer<CChar>, _ length: Int, _ out: UnsafeMutablePointer<CChar>?,
                           _ outSize: UnsafeMutablePointer<Int>?, _ flags: UInt32) -> UnsafeMutablePointer<CChar>?

/// The app's own log of freezes, next to its journal: `freezes.log`. Kept short; nothing leaves this Mac.
final class FreezeLog: @unchecked Sendable {
    let url: URL
    static let maxBytes = 200_000
    init(url: URL) { self.url = url }

    /// Called on the watching thread, one freeze at a time.
    func write(_ f: MainThreadWatch.Freeze, ended: Bool) {
        let when = f.at.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false))
        var text = "\(when)  \(String(format: "%.2f", f.seconds)) s\(ended ? "" : " and still frozen")  \(f.context)\n"
        // One that lasted long already has its calls in the log, from when it was still going on.
        if !ended || f.seconds < 2 { text += Self.short(f.stack).map { "    \($0)\n" }.joined() }
        var all = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        all += text
        if all.utf8.count > Self.maxBytes { all = String(all.suffix(Self.maxBytes / 2)) }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? all.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The innermost calls, and the app's own calls further out.
    static func short(_ stack: [String]) -> [String] {
        Array(stack.prefix(6)) + stack.dropFirst(6).filter { $0.hasPrefix("RAWMerger") }.prefix(14)
    }
}
