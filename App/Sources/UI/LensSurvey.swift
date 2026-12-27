import Foundation
import Photos
import ImageIO

/// `--lens-survey` (read-only): which copies in "Converted by RAW Merger" have no lens model in EXIF (what Photos
/// shows), and whether each one's original is still in the library or in Recently Deleted, to restore it from.
/// Reads only copies already on this Mac (no downloads). Originals are matched through the next-day check records.
/// Results: reports/lens-survey.txt and lens-survey.json.
@MainActor
enum LensSurvey {
    nonisolated static var requested: Bool {
        CommandLine.arguments.contains("--lens-survey") || CommandLine.arguments.contains("--lens-survey-download")
    }

    struct Row: Codable { var copyID: String; var file: String; var camera: String; var lens: String?; var xmpLens: String?; var focal: Double?; var fNumber: Double?; var date: String?; var originalID: String?; var original: String }

    static func run(outputDir out: URL) async {
        let work = out.appendingPathComponent("lens-survey-work")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // copy id → original id, from the next-day check records of finished runs.
        var originalOf: [String: String] = [:]
        if let d = try? Data(contentsOf: AppPaths.root.appendingPathComponent("next-day-checks.json")) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            for c in (try? dec.decode([NextDayCheck].self, from: d)) ?? [] { for p in c.pairs { originalOf[p.copyID] = p.originalID } }
        }
        guard let album = ConvertedAlbum.find() else { write(["No converted album"], [], out); return }
        let o = PHFetchOptions(); o.includeHiddenAssets = true
        var copies: [PHAsset] = []
        PHAsset.fetchAssets(in: album, options: o).enumerateObjects { a, _, _ in copies.append(a) }
        let presence = PrivatePhotos.presence(of: Array(Set(originalOf.values)))
        var rows: [Row] = []
        var notLocal = 0
        // --lens-survey-download also downloads copies that are only in iCloud (read-only), while 5 GB stay free.
        let download = CommandLine.arguments.contains("--lens-survey-download")
        let local = PHAssetResourceRequestOptions(); local.isNetworkAccessAllowed = false
        let net = PHAssetResourceRequestOptions(); net.isNetworkAccessAllowed = true
        var downloaded = 0
        for a in copies {
            guard let r = PHAssetResource.assetResources(for: a).first(where: { $0.type == .photo }) else { continue }
            let f = work.appendingPathComponent("c.heic")
            try? FileManager.default.removeItem(at: f)
            if (try? await PHAssetResourceManager.default().writeData(for: r, toFile: f, options: local)) == nil {
                guard download, (SpaceEstimate.macFreeBytes() ?? 0) > 5_000_000_000 else { notLocal += 1; continue }
                try? FileManager.default.removeItem(at: f)
                guard (try? await PHAssetResourceManager.default().writeData(for: r, toFile: f, options: net)) != nil else { notLocal += 1; continue }
                downloaded += 1
            }
            let p = CGImageSourceCreateWithURL(f as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
            let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            let xmp = CGImageSourceCreateWithURL(f as CFURL, nil).flatMap { CGImageSourceCopyMetadataAtIndex($0, 0, nil) }
                .flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "aux:LensModel" as CFString) as String? }
            let orig = originalOf[a.localIdentifier]
            let state: String
            switch orig.flatMap({ presence[$0] }) {
            case .inLibrary?: state = "in library"
            case .recentlyDeleted?: state = "in Recently Deleted"
            case .gone?, .goneOrRecentlyDeleted?: state = "gone"
            case nil: state = "unknown (no record)"
            }
            rows.append(Row(copyID: a.localIdentifier, file: r.originalFilename,
                            camera: "\(tiff[kCGImagePropertyTIFFMake] as? String ?? "?") \(tiff[kCGImagePropertyTIFFModel] as? String ?? "?")",
                            lens: exif[kCGImagePropertyExifLensModel] as? String, xmpLens: xmp,
                            focal: exif[kCGImagePropertyExifFocalLength] as? Double, fNumber: exif[kCGImagePropertyExifFNumber] as? Double,
                            date: a.creationDate.map { "\($0)" }, originalID: orig, original: state))
        }
        try? FileManager.default.removeItem(at: work)
        let missing = rows.filter { $0.lens == nil }
        var L = ["\(copies.count) copies in “\(ConvertedAlbum.title)”; read \(rows.count) (\(downloaded) downloaded from iCloud), \(notLocal) not read",
                 "with a lens model: \(rows.count - missing.count); without: \(missing.count)"]
        L.append("no lens name anywhere (made before #46): \(missing.filter { $0.xmpLens == nil }.count)")
        L.append("without a lens in EXIF but with it in the file's XMP (made after #46, can be fixed from the copy itself): \(missing.filter { $0.xmpLens != nil }.count)")
        let byCam = Dictionary(grouping: missing, by: \.camera).mapValues(\.count).sorted { $0.value > $1.value }
        L.append("without a lens, by camera: " + byCam.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        let byOrig = Dictionary(grouping: missing, by: \.original).mapValues(\.count).sorted { $0.value > $1.value }
        L.append("without a lens, original is: " + byOrig.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        write(L, rows, out)
    }

    static func write(_ L: [String], _ rows: [Row], _ out: URL) {
        try? L.joined(separator: "\n").write(to: out.appendingPathComponent("lens-survey.txt"), atomically: true, encoding: .utf8)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(rows).write(to: out.appendingPathComponent("lens-survey.json"))
    }
}
