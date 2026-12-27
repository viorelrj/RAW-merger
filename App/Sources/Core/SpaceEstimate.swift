import Foundation

/// The numbers on the selection bar (S2 #5): the space a run frees, and the space it needs on the way.
enum SpaceEstimate {
    /// Kept free on this Mac while choosing what fits: room for the few RAWs downloaded and backed up at a time (0018).
    static let reserve: Int64 = 2_000_000_000
    /// Below this before a photo, a run pauses instead of failing photos (0018 item 7, S4 #12).
    static let pauseBelow: Int64 = 1_000_000_000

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
        /// The copies in the library on this Mac, plus the 2 GB kept free for downloads and backups (0018).
        var macNeeded: Int64 = 0
    }

    static func summary(_ items: [LibraryItem], quality: Int) -> Summary {
        var s = Summary()
        for i in items {
            let copy = copyBytes(i, quality: quality)
            s.count += 1
            s.freed += i.originalBytes - copy
            s.iCloudNeeded += copy
            s.macNeeded += copy
        }
        if s.count > 0 { s.macNeeded += reserve }
        return s
    }

    /// The selected photos this Mac has room for (0018 items 1 and 4): oldest first, while their copies plus the 2 GB
    /// kept free stay within `macFree`. All of them when the free space is unknown. Photos with no date count as
    /// newest, so they are the last to be taken.
    static func fitting(_ items: [LibraryItem], quality: Int, macFree: Int64?) -> [LibraryItem] {
        guard let free = macFree else { return items }
        let oldestFirst = items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        var used = reserve
        var out: [LibraryItem] = []
        for i in oldestFirst {
            let c = copyBytes(i, quality: quality)
            if used + c > free { break }
            used += c
            out.append(i)
        }
        return out
    }

    /// Free space on the startup disk for things the user asked for.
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
