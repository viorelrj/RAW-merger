import Foundation
import Photos
import AVFoundation
import VideoToolbox
import ImageIO
import UniformTypeIdentifiers

/// `--video-probe` (development tool): explores shrinking videos. Reads what Photos knows about the largest video
/// without downloading it, picks one short 4K 60 fps clip (not edited, slow motion or in the Shared Library), exports
/// it to reports/video-work, and re-encodes it with HEVC on the hardware encoder at 50, 35 and 20 Mbit/s, same size
/// and frame rate, audio copied, 10-bit and colour tags kept. Measures size, time, quality (PSNR and SSIM on sampled
/// frames), what metadata survives, and whether Photos kept a local copy after the export. Saves one full-size still
/// per file from a moving scene. Nothing is added to or deleted from the library. Results: reports/video-probe.txt.
@MainActor
enum VideoProbe {
    nonisolated static var requested: Bool { CommandLine.arguments.contains("--video-probe") }

    static func run(outputDir out: URL) async {
        var L: [String] = []
        let work = out.appendingPathComponent("video-work")
        try? FileManager.default.removeItem(at: work)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        L.append("Free on this Mac: \((SpaceEstimate.macFreeBytes() ?? 0).bytesText)")

        let o = PHFetchOptions(); o.includeHiddenAssets = true
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        let all = PHAsset.fetchAssets(with: o)
        var vids: [(a: PHAsset, r: PHAssetResource, size: Int64, edited: Bool)] = []
        all.enumerateObjects { a, _, _ in
            let res = PHAssetResource.assetResources(for: a)
            guard let r = res.first(where: { $0.type == .video }) else { return }
            let edited = res.contains { $0.type == .fullSizeVideo || $0.type == .adjustmentData }
            vids.append((a, r, PrivatePhotos.size(r) ?? 0, edited))
        }
        L.append("\(vids.count) videos, \(Int64(vids.reduce(0) { $0 + $1.size }).bytesText) in all")

        // 5. The largest video: what Photos knows, no download.
        let big = vids.max(by: { $0.size < $1.size })
        if let b = big {
            let local = await isLocal(b.r, work)
            L.append("Largest video: \(b.r.originalFilename), \(b.size) bytes (\(b.size.bytesText)), \(b.a.pixelWidth)×\(b.a.pixelHeight), \(String(format: "%.1f", b.a.duration)) s, "
                     + "about \(Int(Double(b.size) * 8 / max(b.a.duration, 1) / 1e6)) Mbit/s, \(b.r.uniformTypeIdentifier), "
                     + "slow motion: \(b.a.mediaSubtypes.contains(.videoHighFrameRate) ? "yes" : "no"), edited: \(b.edited ? "yes" : "no"), "
                     + "Shared Library: \(PrivatePhotos.isInSharedLibrary(b.a).map { $0 ? "yes" : "no" } ?? "unknown"), "
                     + "on this Mac: \(local ? "yes" : "no (iCloud only)"), created \(b.a.creationDate.map { "\($0)" } ?? "?")")
        }

        // The clip: 4K, 10–60 s, not edited, slow motion or shared; same file type and name style as the largest.
        func style(_ n: String) -> String { String(n.prefix { $0.isLetter || $0 == "_" }) + "." + (n as NSString).pathExtension.uppercased() }
        let bigStyle = big.map { style($0.r.originalFilename) }
        let ok = vids.filter { v in
            v.a.duration >= 10 && v.a.duration <= 60 && max(v.a.pixelWidth, v.a.pixelHeight) >= 3840 && !v.edited
                && !v.a.mediaSubtypes.contains(.videoHighFrameRate) && PrivatePhotos.isInSharedLibrary(v.a) == false
        }
        let sameCam = ok.filter { style($0.r.originalFilename) == bigStyle }
        guard let pick = (sameCam.isEmpty ? ok : sameCam).min(by: { $0.size < $1.size }) else {
            L.append("No 4K clip of 10–60 s found"); write(L, out); return
        }
        let localBefore = await isLocal(pick.r, work)
        let src = work.appendingPathComponent("source." + (pick.r.originalFilename as NSString).pathExtension.lowercased())
        let net = PHAssetResourceRequestOptions(); net.isNetworkAccessAllowed = true
        let t0 = Date()
        do { try await PHAssetResourceManager.default().writeData(for: pick.r, toFile: src, options: net) }
        catch { L.append("Export failed: \(error.localizedDescription)"); write(L, out); return }
        let localAfter = await isLocal(pick.r, work)
        L.append("Clip: \(pick.r.originalFilename) \(sameCam.isEmpty ? "(no clip with the largest one's name style; another camera)" : "(same name style as the largest)"), "
                 + "exported in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s. "
                 + "On this Mac before: \(localBefore ? "yes" : "no"); after the export: \(localAfter ? "yes" : "no")")

        // 1. The source.
        let srcAsset = AVURLAsset(url: src)
        let s = await describe(srcAsset, file: src)
        L.append("Source: " + s.summary)
        L.append("Source audio: " + s.audio)

        // A moving scene for the stills: the biggest change between sampled frames.
        let stillTime = await movingMoment(srcAsset, duration: s.duration)
        L.append(String(format: "Stills taken at %.2f s", stillTime.seconds))
        let refFrames = await frames(srcAsset, duration: s.duration, count: 8)
        saveStill(srcAsset, at: stillTime, to: work.appendingPathComponent("still-source.jpg"))

        // 2–3. The encodes.
        L.append("encode | MB | % of source | encode s | × clip length | PSNR dB | SSIM | frames | duration | date | place | camera | colour | audio")
        for mbps in [50, 35, 20] {
            let dst = work.appendingPathComponent("hevc-\(mbps)mbps.mov")
            let t = Date()
            do { try await transcode(srcAsset, s, to: dst, bitrate: mbps * 1_000_000) }
            catch { L.append("\(mbps) Mbit/s | failed: \(error.localizedDescription)"); continue }
            let secs = Date().timeIntervalSince(t)
            let e = AVURLAsset(url: dst)
            let d = await describe(e, file: dst)
            let (psnr, ssim) = compare(refFrames, await frames(e, duration: s.duration, count: 8))
            saveStill(e, at: stillTime, to: work.appendingPathComponent("still-hevc-\(mbps)mbps.jpg"))
            func same(_ a: String?, _ b: String?) -> String { a == b ? "same" : "differs (\(b ?? "none"))" }
            L.append([
                "HEVC \(mbps) Mbit/s", String(format: "%.1f", d.mb), String(format: "%.0f", d.mb / max(s.mb, 0.001) * 100),
                String(format: "%.1f", secs), String(format: "%.2f", secs / max(s.duration, 0.001)),
                psnr.map { String(format: "%.1f", $0) } ?? "–", ssim.map { String(format: "%.4f", $0) } ?? "–",
                d.frameCount == s.frameCount ? "same (\(d.frameCount))" : "\(d.frameCount) vs \(s.frameCount)",
                abs(d.duration - s.duration) < 0.05 ? "same" : String(format: "%.2f vs %.2f s", d.duration, s.duration),
                same(s.date, d.date), same(s.place, d.place), same(s.camera, d.camera), same(s.colour, d.colour), same(s.audio, d.audio),
            ].joined(separator: " | ") + " | \(d.summary)")
        }
        L.append("Source metadata keys: " + s.keys.joined(separator: ", "))
        write(L, out)
    }

    // MARK: - Reading a file

    struct Info {
        var summary = "", audio = "none", colour = "", camera: String?, date: String?, place: String?
        var mb = 0.0, duration = 0.0, fps: Float = 0, bitDepth = 8, frameCount = 0
        var size = CGSize.zero, transform = CGAffineTransform.identity
        var primaries: String?, transfer: String?, matrix: String?
        var keys: [String] = []
    }

    nonisolated static func describe(_ asset: AVURLAsset, file: URL) async -> Info {
        var i = Info()
        i.mb = Double(((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0) / 1e6
        i.duration = (try? await asset.load(.duration).seconds) ?? 0
        if let v = try? await asset.loadTracks(withMediaType: .video).first {
            i.fps = (try? await v.load(.nominalFrameRate)) ?? 0
            i.size = (try? await v.load(.naturalSize)) ?? .zero
            i.transform = (try? await v.load(.preferredTransform)) ?? .identity
            let rate = (try? await v.load(.estimatedDataRate)) ?? 0
            var codec = "?"
            if let fd = (try? await v.load(.formatDescriptions))?.first {
                let sub = CMFormatDescriptionGetMediaSubType(fd)
                codec = fourCC(sub)
                let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
                i.primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String
                i.transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String
                i.matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String
                i.bitDepth = (ext[kCMFormatDescriptionExtension_BitsPerComponent as String] as? Int) ?? (codec == "dvh1" || codec == "dvhe" ? 10 : 8)
            }
            i.colour = "\(i.primaries ?? "?")/\(i.transfer ?? "?")/\(i.matrix ?? "?")"
            let hdr = (i.transfer ?? "").contains("HLG") ? "HDR (HLG)" : (i.transfer ?? "").contains("2084") ? "HDR (PQ)" : "SDR"
            i.frameCount = countFrames(asset, v)
            i.summary = "\(Int(i.size.width))×\(Int(i.size.height)), \(String(format: "%.2f", i.fps)) fps, \(codec), \(i.bitDepth)-bit, \(hdr), colour \(i.colour), "
                + "\(String(format: "%.1f", i.duration)) s, \(i.frameCount) frames, \(String(format: "%.1f", i.mb)) MB, \(Int(rate / 1e6)) Mbit/s"
        }
        if let a = try? await asset.loadTracks(withMediaType: .audio).first, let fd = (try? await a.load(.formatDescriptions))?.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
            let rate = (try? await a.load(.estimatedDataRate)) ?? 0
            i.audio = "\(fourCC(CMFormatDescriptionGetMediaSubType(fd))), \(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch, \(Int(rate / 1000)) kbit/s"
        }
        var cam: [String] = []
        for item in (try? await asset.load(.metadata)) ?? [] {
            let key = item.identifier?.rawValue ?? item.commonKey?.rawValue ?? "?"
            i.keys.append(key)
            var v = try? await item.load(.stringValue)
            if v == nil, let d = try? await item.load(.dateValue) { v = "\(d)" }
            let k = key.lowercased()
            if k.contains("creationdate") { i.date = v }
            if k.contains("location") || k.contains("iso6709") { i.place = v }
            if k.contains("make") || k.contains("model") || k.contains("software") { cam.append("\(key)=\(v ?? "")") }
        }
        i.keys.sort()
        i.camera = cam.isEmpty ? nil : cam.sorted().joined(separator: "; ")
        return i
    }

    nonisolated static func fourCC(_ c: FourCharCode) -> String {
        String(bytes: [UInt8(c >> 24 & 255), UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255)], encoding: .ascii) ?? "?"
    }

    /// Counts video samples without decoding them.
    nonisolated static func countFrames(_ asset: AVAsset, _ track: AVAssetTrack) -> Int {
        guard let r = try? AVAssetReader(asset: asset) else { return 0 }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        out.alwaysCopiesSampleData = false
        r.add(out)
        guard r.startReading() else { return 0 }
        var n = 0
        while let s = out.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s) }
        return n
    }

    /// Whether Photos has this resource on the Mac: asking without the network fails when it doesn't.
    static func isLocal(_ r: PHAssetResource, _ work: URL) async -> Bool {
        let probe = work.appendingPathComponent("local-probe")
        try? FileManager.default.removeItem(at: probe)
        let o = PHAssetResourceRequestOptions(); o.isNetworkAccessAllowed = false
        let ok = (try? await PHAssetResourceManager.default().writeData(for: r, toFile: probe, options: o)) != nil
        try? FileManager.default.removeItem(at: probe)
        return ok
    }

    // MARK: - Encoding

    /// HEVC on the hardware encoder at `bitrate`, same size, frame rate, orientation, bit depth and colour tags;
    /// audio copied as is; the source's metadata carried over.
    nonisolated static func transcode(_ asset: AVURLAsset, _ s: Info, to dst: URL, bitrate: Int) async throws {
        try? FileManager.default.removeItem(at: dst)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: dst, fileType: .mov)
        writer.metadata = (try? await asset.load(.metadata)) ?? []
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let tenBit = s.bitDepth > 8
        let vOut = AVAssetReaderTrackOutput(track: vt, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        vOut.alwaysCopiesSampleData = false
        reader.add(vOut)
        var colour: [String: Any] = [:]
        if let p = s.primaries, let t = s.transfer, let m = s.matrix {
            colour = [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m]
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(s.size.width), AVVideoHeightKey: Int(s.size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: Int(s.fps.rounded()),
                AVVideoProfileLevelKey: tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : kVTProfileLevel_HEVC_Main_AutoLevel as String,
                kVTCompressionPropertyKey_RealTime as String: false,
            ] as [String: Any],
        ]
        if !colour.isEmpty { settings[AVVideoColorPropertiesKey] = colour }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        vIn.transform = s.transform
        vIn.expectsMediaDataInRealTime = false
        writer.add(vIn)
        var aOut: AVAssetReaderTrackOutput?
        var aIn: AVAssetWriterInput?
        if let at = try await asset.loadTracks(withMediaType: .audio).first, let fd = try await at.load(.formatDescriptions).first {
            let o = AVAssetReaderTrackOutput(track: at, outputSettings: nil)
            reader.add(o)
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: fd)
            i.expectsMediaDataInRealTime = false
            writer.add(i)
            aOut = o; aIn = i
        }
        guard reader.startReading(), writer.startWriting() else { throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await pump(vOut, vIn, label: "v") }
            if let aOut, let aIn { g.addTask { await pump(aOut, aIn, label: "a") } }
        }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    nonisolated static func pump(_ out: AVAssetReaderTrackOutput, _ input: AVAssetWriterInput, label: String) async {
        let q = DispatchQueue(label: "rawmerger.video.\(label)")
        nonisolated(unsafe) let o = out, i = input
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            i.requestMediaDataWhenReady(on: q) {
                while i.isReadyForMoreMediaData {
                    if let s = o.copyNextSampleBuffer() { i.append(s) } else { i.markAsFinished(); c.resume(); return }
                }
            }
        }
    }

    // MARK: - Quality and stills

    nonisolated static func generator(_ a: AVAsset, maxWidth: CGFloat?) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        if let w = maxWidth { g.maximumSize = CGSize(width: w, height: w) }
        return g
    }

    /// Luma frames at 1920 wide, evenly spread.
    nonisolated static func frames(_ a: AVAsset, duration: Double, count: Int) async -> [[UInt8]] {
        let g = generator(a, maxWidth: 1920)
        var out: [[UInt8]] = []
        for k in 1...count {
            if let cg = try? await g.image(at: CMTime(seconds: duration * Double(k) / Double(count + 1), preferredTimescale: 600)).image,
               let px = gray(cg, width: 1920) { out.append(px) }
        }
        return out
    }

    static func movingMoment(_ a: AVAsset, duration: Double) async -> CMTime {
        let g = generator(a, maxWidth: 320)
        var best = (CMTime(seconds: duration / 2, preferredTimescale: 600), -1.0)
        var prev: [UInt8]?
        for k in 1...20 {
            let t = CMTime(seconds: duration * Double(k) / 21, preferredTimescale: 600)
            guard let cg = try? await g.image(at: t).image, let px = gray(cg, width: 320) else { continue }
            if let p = prev, p.count == px.count {
                let d = zip(p, px).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) }
                if d > best.1 { best = (t, d) }
            }
            prev = px
        }
        return best.0
    }

    nonisolated static func gray(_ cg: CGImage, width w: Int) -> [UInt8]? {
        let h = Int(Double(cg.height) * Double(w) / Double(cg.width))
        var px = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { b in
            guard let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }

    /// PSNR over all frames, and SSIM averaged over 8×8 blocks.
    nonisolated static func compare(_ a: [[UInt8]], _ b: [[UInt8]]) -> (Double?, Double?) {
        guard a.count == b.count, !a.isEmpty else { return (nil, nil) }
        var mse = 0.0, n = 0.0, ssimSum = 0.0, blocks = 0.0
        let c1: Double = 6.5025, c2: Double = 58.5225   // (0.01·255)², (0.03·255)²
        let w = 1920
        for (x, y) in zip(a, b) where x.count == y.count {
            for i in 0..<x.count { let d = Double(x[i]) - Double(y[i]); mse += d * d }
            n += Double(x.count)
            let h = x.count / w
            for by in stride(from: 0, to: h - 8, by: 8) {
                for bx in stride(from: 0, to: w - 8, by: 8) {
                    var mx = 0.0, my = 0.0
                    for yy in 0..<8 { for xx in 0..<8 { let i = (by + yy) * w + bx + xx; mx += Double(x[i]); my += Double(y[i]) } }
                    mx /= 64; my /= 64
                    var vx = 0.0, vy = 0.0, cov = 0.0
                    for yy in 0..<8 { for xx in 0..<8 {
                        let i = (by + yy) * w + bx + xx; let dx = Double(x[i]) - mx, dy = Double(y[i]) - my
                        vx += dx * dx; vy += dy * dy; cov += dx * dy
                    } }
                    vx /= 63; vy /= 63; cov /= 63
                    ssimSum += ((2 * mx * my + c1) * (2 * cov + c2)) / ((mx * mx + my * my + c1) * (vx + vy + c2))
                    blocks += 1
                }
            }
        }
        guard n > 0 else { return (nil, nil) }
        mse /= n
        return (mse == 0 ? 99 : 10 * log10(255 * 255 / mse), blocks > 0 ? ssimSum / blocks : nil)
    }

    static func saveStill(_ a: AVAsset, at t: CMTime, to url: URL) {
        let g = generator(a, maxWidth: nil)
        guard let cg = try? g.copyCGImage(at: t, actualTime: nil),
              let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        CGImageDestinationFinalize(d)
    }

    static func write(_ L: [String], _ out: URL) {
        try? L.joined(separator: "\n").write(to: out.appendingPathComponent("video-probe.txt"), atomically: true, encoding: .utf8)
    }
}
