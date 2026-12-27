import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Turns a RAW (or Photos' rendered edit) into the copy's HEIC file. Works on files only; never touches Photos.
enum Renderer {
    /// The tag every copy carries (0011 item 5b). It also makes sure no copy is byte-identical to a file Photos has
    /// already seen, so Photos can't re-link the RAW (FINDINGS.md, S4 #4).
    static let creatorTool = "RAW Merger"

    /// One Core Image context for every render: making one per photo costs time, and a context is safe to share
    /// between threads. Intermediates aren't cached, since each RAW is rendered once.
    static let context = CIContext(options: [.cacheIntermediates: false])

    enum Failure: LocalizedError {
        case cannotRender, cannotRead, cannotWrite
        var errorDescription: String? {
            switch self {
            case .cannotRender: return "Apple's RAW engine couldn't render this RAW"
            case .cannotRead: return "Couldn't read the edited photo"
            case .cannotWrite: return "Couldn't write the HEIC"
            }
        }
    }

    /// Apple render (0009): `CIRAWFilter` defaults, Display P3, HEIC at `quality`, with the RAW's EXIF, GPS and TIFF.
    static func renderRAW(_ rawURL: URL, quality: Int, capturedAt: Date? = nil, to out: URL) throws {
        guard let f = CIRAWFilter(imageURL: rawURL), let img = f.outputImage,
              let cg = context.createCGImage(img, from: img.extent, format: .RGBA8,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.displayP3)) else {
            throw Failure.cannotRender
        }
        try writeHEIC(cg, metadataFrom: rawURL, quality: quality, capturedAt: capturedAt, to: out)
    }

    /// An edited photo's copy is Photos' rendered edit, saved as HEIC at `quality` (0011 item 2a).
    static func encodeRenderedEdit(_ imageURL: URL, quality: Int, capturedAt: Date? = nil, to out: URL) throws {
        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 100_000] as CFDictionary) else { throw Failure.cannotRead }
        try writeHEIC(cg, metadataFrom: imageURL, quality: quality, capturedAt: capturedAt, to: out)
    }

    /// The UTC offset, such as "+03:00", that puts the camera's local time at the moment Photos has for the photo.
    /// Some RAWs (Fujifilm's) don't give their offset to ImageIO, and without one Photos can't tell the copy's time
    /// zone. nil when the two don't line up on a quarter hour within 14 hours: a wrong zone is worse than none.
    static func exifOffset(local: String?, capturedAt: Date?) -> String? {
        guard let local, let capturedAt else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let asUTC = f.date(from: local) else { return nil }
        let diff = asUTC.timeIntervalSince(capturedAt)
        let quarter = 15.0 * 60
        let rounded = (diff / quarter).rounded() * quarter
        guard abs(diff - rounded) <= 1.5, abs(rounded) <= 14 * 3600 else { return nil }
        let minutes = Int(abs(rounded)) / 60
        return String(format: "%@%02d:%02d", rounded < 0 ? "-" : "+", minutes / 60, minutes % 60)
    }

    /// Adds the missing offset to each EXIF time that shows the same local time. Never changes a time or an offset
    /// that is already there.
    static func addOffset(_ exif: inout [CFString: Any], tiffDate: String?, capturedAt: Date?) {
        let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        guard exif[kCGImagePropertyExifOffsetTimeOriginal] == nil,
              let offset = exifOffset(local: original, capturedAt: capturedAt) else { return }
        exif[kCGImagePropertyExifOffsetTimeOriginal] = offset
        if exif[kCGImagePropertyExifOffsetTimeDigitized] == nil, exif[kCGImagePropertyExifDateTimeDigitized] as? String == original {
            exif[kCGImagePropertyExifOffsetTimeDigitized] = offset
        }
        if exif[kCGImagePropertyExifOffsetTime] == nil, tiffDate == original { exif[kCGImagePropertyExifOffsetTime] = offset }
    }


    /// Where the copy keeps the camera's own settings that have no standard place, such as Fujifilm's film simulation.
    static let cameraNamespace = "https://github.com/viorelrj/RAW-merger/ns/camera/1.0/"
    static let cameraPrefix = "rawmerger"
    /// The body's serial number stays out: copies get shared, and it identifies the owner's camera.
    static let skippedFields: Set<String> = ["SerialNumber"]

    /// ImageIO reads these from a camera's maker notes but doesn't write them to a HEIC, so they go in as XMP: lens and
    /// focus fields under `aux`, picture settings under the app's own namespace.
    static func addCameraFields(to m: CGMutableImageMetadata, from meta: [CFString: Any]) {
        func text(_ v: Any) -> String { (v as? [Any])?.map { "\($0)" }.joined(separator: " ") ?? "\(v)" }
        for (k, v) in meta[kCGImagePropertyExifAuxDictionary] as? [String: Any] ?? [:] where !skippedFields.contains(k) {
            // Always under aux: ImageIO accepts some fields (LensModel) through the matching call but its HEIC writer
            // then drops them (self-test on a Panasonic RW2, 2026-12-27).
            CGImageMetadataSetValueWithPath(m, nil, "aux:\(k)" as CFString, text(v) as CFString)
        }
        let style = meta["{PictureStyle}" as CFString] as? [String: Any] ?? [:]
        guard !style.isEmpty, CGImageMetadataRegisterNamespaceForPrefix(m, cameraNamespace as CFString, cameraPrefix as CFString, nil) else { return }
        for (k, v) in style {
            CGImageMetadataSetValueWithPath(m, nil, "\(cameraPrefix):\(k)" as CFString, text(v) as CFString)
        }
    }

    /// The names of the camera fields in a file's XMP, for the self-test. ImageIO files some aux fields, such as
    /// LensModel, under exifEX when it has a standard place for them.
    static func cameraFields(_ url: URL) -> Set<String> {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
              let tags = CGImageMetadataCopyTags(m) as? [CGImageMetadataTag] else { return [] }
        return Set(tags.filter { ["aux", "exifEX", cameraPrefix].contains(CGImageMetadataTagCopyPrefix($0) as String? ?? "") }
            .compactMap { CGImageMetadataTagCopyName($0) as String? })
    }

    /// Photos shows the lens from EXIF's LensModel. Some RAWs (Panasonic's) keep it only in ExifAux, which a HEIC
    /// doesn't carry, so the copy showed "No lens information". The lens model is copied into EXIF when EXIF has none.
    static func addLensModel(_ exif: inout [CFString: Any], from meta: [CFString: Any]) {
        guard exif[kCGImagePropertyExifLensModel] == nil,
              let aux = meta[kCGImagePropertyExifAuxDictionary] as? [String: Any],
              let lens = aux["LensModel"] as? String, !lens.isEmpty else { return }
        exif[kCGImagePropertyExifLensModel] = lens
    }

    static func writeHEIC(_ cg: CGImage, metadataFrom source: URL, quality: Int, capturedAt: Date? = nil, to out: URL) throws {
        let meta = CGImageSourceCreateWithURL(source as CFURL, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        var p: [CFString: Any] = [:]
        for k in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary,
                  kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary] { if let v = meta[k] { p[k] = v } }
        if var exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let tiffDate = (p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFDateTime] as? String
            addOffset(&exif, tiffDate: tiffDate, capturedAt: capturedAt)
            addLensModel(&exif, from: meta)
            p[kCGImagePropertyExifDictionary] = exif
        }
        // The pixels are already upright.
        p[kCGImagePropertyOrientation] = 1
        if var t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            t[kCGImagePropertyTIFFOrientation] = 1
            t[kCGImagePropertyTIFFSoftware] = creatorTool
            p[kCGImagePropertyTIFFDictionary] = t
        } else {
            p[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFOrientation: 1, kCGImagePropertyTIFFSoftware: creatorTool]
        }
        p[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100

        let tagged = CGImageMetadataCreateMutable()
        CGImageMetadataSetValueWithPath(tagged, nil, "xmp:CreatorTool" as CFString, creatorTool as CFString)
        addCameraFields(to: tagged, from: meta)

        try? FileManager.default.removeItem(at: out)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw Failure.cannotWrite
        }
        // Pixels and properties first, then the XMP tag merged in by the same destination.
        CGImageDestinationAddImageAndMetadata(dest, cg, tagged, p as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.cannotWrite }
    }

    /// The lens name into EXIF LensModel without touching the pixels (0019): the file's whole metadata is copied and
    /// `exifEX:LensModel` added, then the image is copied over as is.
    static func addLensLossless(_ src: URL, lens: String, to dst: URL) throws {
        guard let s = CGImageSourceCreateWithURL(src as CFURL, nil), let type = CGImageSourceGetType(s),
              let old = CGImageSourceCopyMetadataAtIndex(s, 0, nil), let m = CGImageMetadataCreateMutableCopy(old) else { throw Failure.cannotRead }
        guard CGImageMetadataRegisterNamespaceForPrefix(m, "http://cipa.jp/exif/1.0/" as CFString, "exifEX" as CFString, nil),
              CGImageMetadataSetValueWithPath(m, nil, "exifEX:LensModel" as CFString, lens as CFString) else { throw Failure.cannotWrite }
        try? FileManager.default.removeItem(at: dst)
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, type, 1, nil) else { throw Failure.cannotWrite }
        var err: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(d, s, [kCGImageDestinationMetadata: m, kCGImageDestinationMergeMetadata: false] as CFDictionary, &err) else {
            throw err?.takeRetainedValue() ?? Failure.cannotWrite
        }
    }

    /// EXIF LensModel and the XMP lens name of a file, for the lens repair and its checks.
    static func lensFields(_ url: URL) -> (exif: String?, xmp: String?, tagged: Bool) {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, nil, false) }
        let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] ?? [:]
        let exif = (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifLensModel] as? String
        let m = CGImageSourceCopyMetadataAtIndex(s, 0, nil)
        let xmp = m.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "aux:LensModel" as CFString) as String? }
        let tag = m.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "xmp:CreatorTool" as CFString) as String? }
        return (exif, xmp, tag == creatorTool)
    }

    /// Reads back the tag, for the check and the self-test.
    static func hasTag(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
              let v = CGImageMetadataCopyStringValueWithPath(m, nil, "xmp:CreatorTool" as CFString) else { return false }
        return (v as String) == creatorTool
    }
}
