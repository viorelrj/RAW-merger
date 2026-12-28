import Foundation

/// The numbers on the selection bar (S2 #5): the space a run frees, and the space it needs on the way.
enum SpaceEstimate {
    /// Below this much really free, a run starts no more photos and makes room first (0021 item 3).
    static let stopBelow: Int64 = 2_000_000_000
    /// With this much really free, it goes on by itself.
    static let continueAbove: Int64 = 3_000_000_000
    /// Photos converted per minute, measured in a run of 2,261 photos on 2026-12-27 (docs/TEST-LOG.md).
    static let photosPerMinute = 28.0

    /// HEIC bytes per pixel of the Apple render at each quality: medians of the seven render-test samples
    /// (reports/render-lab, 2026-11-29). An estimate; a run reports the real sizes.
    static func bytesPerPixel(quality: Int) -> Double {
        switch quality {
        case ..<68: return 0.08
        case ..<83: return 0.11
        case ..<95: return 0.22
        default: return 0.9
        }
    }

    static func copyBytes(_ item: LibraryItem, quality: Int) -> Int64 {
        Int64(Double(item.pixelWidth * item.pixelHeight) * bytesPerPixel(quality: quality))
    }

    struct Summary: Equatable {
        var count = 0
        /// The originals' size minus the copies' size: what's freed once Recently Deleted is emptied.
        var freed: Int64 = 0
        /// The copies, which use iCloud next to the originals until Recently Deleted is emptied.
        var iCloudNeeded: Int64 = 0
    }

    static func summary(_ items: [LibraryItem], quality: Int) -> Summary {
        var s = Summary()
        for i in items {
            let copy = copyBytes(i, quality: quality)
            s.count += 1
            s.freed += i.originalBytes - copy
            s.iCloudNeeded += copy
        }
        return s
    }

    /// The order a run converts in (0021 item 2). Photos with no date count as newest, so they are the last.
    static func oldestFirst(_ items: [LibraryItem]) -> [LibraryItem] {
        items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    /// About how long converting this many photos takes: "About 25 min", "About 1 h 50 min".
    static func timeText(photos: Int) -> String {
        let minutes = Double(photos) / photosPerMinute
        if minutes < 1.5 { return "About a minute" }
        if minutes.rounded() < 60 { return "About \(Int(minutes.rounded())) min" }
        let m = Int((minutes / 10).rounded()) * 10   // to 10 minutes: the pace varies more than that
        return m % 60 == 0 ? "About \(m / 60) h" : "About \(m / 60) h \(m % 60) min"
    }

    /// The space on the startup disk that is really free. This is the number that keeps a disk from filling up.
    static func macReallyFreeBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return v?.volumeAvailableCapacity.map(Int64.init)
    }

    /// The same plus what macOS says it can clear for things the user asked for. A promise, not room (0021).
    static func macFreeBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }
}

extension Int {
    /// "1,160", grouped as the system does.
    var countText: String { NumberFormatter.localizedString(from: NSNumber(value: self), number: .decimal) }
}

extension Int64 {
    /// "6.9 GB", in the style Finder uses.
    var bytesText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
