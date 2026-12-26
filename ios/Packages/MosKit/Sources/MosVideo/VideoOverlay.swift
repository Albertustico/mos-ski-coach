#if os(iOS)
import AVFoundation
import MosFusion
import MosMapCore
import Photos
import UIKit

/// Data of one run for the video HUD.
public struct HUDData: Sendable {
    public var track: [TrackPoint]
    public var turnEnds: [Double]       // same clock as the track
    public var turnStarts: [Double] = []
    /// Score of the turns, the same line as in the preview.
    public var line: ScoreLine?
    /// While the app filmed: the score of the window at each row of the track.
    public var scores: [Int?] = []
    /// What the score belongs to: single turns, or the 8-turn window while the app filmed.
    public var scoreTitle = VideoLabel.turnQuality.uppercased()
    public var focus: String
    public var focusProgress: Double?   // 0...1, nil if it was not measured
    public init(track: [TrackPoint], turnEnds: [Double], focus: String, focusProgress: Double?) {
        self.track = track; self.turnEnds = turnEnds
        self.focus = focus; self.focusProgress = focusProgress
    }
}

public enum VideoOverlay {
    public enum Failure: LocalizedError {
        case noVideo, noOverlap, estimatedTimes, format, export(String), photos
        public var errorDescription: String? {
            switch self {
            case .noVideo: return "This file contains no video."
            case .noOverlap: return "The video was not recorded during this run. Check the run and the matched turns."
            case .estimatedTimes: return "The picture times of this video could not be read, so no video with values is made."
            case .format: return "This iPhone cannot make an MP4 from this video, so no video with values is made. The original is unchanged."
            case .export(let t): return "Export failed: \(t)"
            case .photos: return "Alto may not save to Photos. You can allow it in the iPhone settings."
            }
        }
    }

    /// Recording time from the file.
    public static func creationDate(of url: URL) async -> Date? {
        guard let item = try? await AVURLAsset(url: url).load(.creationDate) else { return nil }
        return try? await item.load(.dateValue)
    }

    /// Reads when the pictures of a video are really shown. Decodes nothing, so it is quick for long videos too.
    public static func frames(of url: URL) async throws -> FrameClock {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let duration = try await asset.load(.duration).seconds
        let times = await Task.detached(priority: .userInitiated) { () -> [Double] in
            guard let reader = try? AVAssetReader(asset: asset) else { return [] }
            let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }
            var times: [Double] = []
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                let t = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                if t.isNumeric { times.append(t.seconds) }
            }
            // half a list would freeze the values in the rest of the video
            return reader.status == .completed ? times : []
        }.value
        guard let clock = FrameClock(times: times, duration: duration) ?? FrameClock(gridFor: duration) else { throw Failure.noVideo }
        return clock
    }

    /// Renders the HUD into the video and returns the new file.
    @MainActor
    public static func render(video url: URL, sync: VideoSync, data: HUDData,
                              progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let clock = try await frames(of: url)
        guard !clock.estimated else { throw Failure.estimatedTimes }
        let telemetry = VideoTelemetry(frames: clock.times, sync: sync, track: data.track, turnStarts: data.turnStarts, turnEnds: data.turnEnds)
        guard !telemetry.isEmpty else { throw Failure.noOverlap }

        let composition = AVMutableVideoComposition(propertiesOf: asset)
        // keeps the variable frame rate of the recording instead of an even one
        composition.sourceTrackIDForFrameTiming = source.trackID
        // HDR recordings (HLG, Dolby Vision) become standard colour, in which the values drawn over them are made
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let size = composition.renderSize
        let parent = CALayer(), videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        parent.addSublayer(HUDLayer.make(size: size, clock: clock, rows: telemetry.rows, data: data))
        composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)

        // H.264 1080p works on every device, HEVC is smaller
        let presets = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080]
        var session: AVAssetExportSession?
        for p in presets where session == nil {
            guard let candidate = AVAssetExportSession(asset: asset, presetName: p) else { continue }
            candidate.videoComposition = composition
            // a session that exists need not be able to write MP4 for this video and these pictures
            if candidate.supportedFileTypes.contains(.mp4) { session = candidate }
        }
        guard let session else { throw Failure.format }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mos_\(UUID().uuidString).mp4")
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in progress(Double(session.progress)) }
        }
        defer { timer.invalidate() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        // no second try with another preset: a full phone or a cancelled export would fail the same way
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw Failure.export(session.error?.localizedDescription ?? "unknown reason")
        }
        progress(1)
        return out
    }

    public static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.photos }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}

/// Text cannot be animated in an export, so every distinct text becomes one image. The images are
/// switched at the times of the video's own pictures.
@MainActor
private enum HUDLayer {
    static let iceBlue = UIColor(red: 0x38 / 255, green: 0xBD / 255, blue: 0xF8 / 255, alpha: 1)
    static let panel = UIColor(red: 0x09 / 255, green: 0x0B / 255, blue: 0x0E / 255, alpha: 0.72)

    /// Layout is written top-down, Core Animation in an export counts from the bottom.
    static var height: CGFloat = 0
    static func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }

    static func make(size: CGSize, clock: FrameClock, rows: [VideoTelemetry.Row], data: HUDData) -> CALayer {
        let u = min(size.width, size.height) / 1080      // layout unit
        height = size.height
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        let none = "–"

        // speech bubble with the focus and the progress ring
        let bubble = CGRect(x: 48 * u, y: 48 * u, width: 470 * u, height: 150 * u)
        root.addSublayer(box(bubble, radius: 40 * u))
        root.addSublayer(still("RUN FOCUS", 26 * u, iceBlue, CGRect(x: bubble.minX + 150 * u, y: bubble.minY + 26 * u, width: 300 * u, height: 36 * u)))
        root.addSublayer(still(data.focus.uppercased(), 46 * u, .white, CGRect(x: bubble.minX + 150 * u, y: bubble.minY + 66 * u, width: 310 * u, height: 60 * u)))
        // the ring is a value of the run too, so it shows only while measured values do
        let shown = clock.runs(rows.map { $0.point != nil })
        let rings = data.focusProgress.map { [(1.0, UIColor.white.withAlphaComponent(0.15)), (min(max($0, 0), 1), iceBlue)] } ?? []
        for (end, color) in rings {
            let ring = CAShapeLayer()
            ring.frame = up(CGRect(x: bubble.minX + 30 * u, y: bubble.minY + 30 * u, width: 90 * u, height: 90 * u))
            ring.path = UIBezierPath(arcCenter: CGPoint(x: 45 * u, y: 45 * u), radius: 38 * u, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: false).cgPath
            ring.fillColor = nil
            ring.strokeColor = color.cgColor
            ring.lineWidth = 12 * u
            ring.lineCap = .round
            ring.strokeEnd = end
            ring.opacity = shown.values.first == true ? 1 : 0
            if shown.values.count > 1 {
                ring.add(switching("opacity", shown.values.map { $0 ? 1 : 0 }, shown.keyTimes, clock.duration), forKey: "opacity")
            }
            root.addSublayer(ring)
        }

        // two rows of four values at the bottom. What was not measured is a dash and never 0.
        func angle(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? none }
        func measured(_ v: Double?, _ text: (Double) -> String) -> String { v.flatMap { $0.isFinite ? text($0) : nil } ?? none }
        var values: [(title: String, color: UIColor, texts: [String])] = []
        func texts(_ f: (VideoTelemetry.Row) -> String) -> [String] { rows.map(f) }
        // phone only, no reliable turn or a gap in the data: there are no edge angles at all
        if data.track.contains(where: { $0.strongestEdge() != nil }) {
            values += [("EDGE LEFT", iceBlue, texts { angle($0.edges.left) }),
                       ("EDGE RIGHT", iceBlue, texts { angle($0.edges.right) })]
        }
        values += [("KM/H", .white, texts { measured($0.point?.knownSpeed) { "\(Int(($0 * 3.6).rounded()))" } }),
                   ("G", .white, texts { measured($0.point?.knownG) { String(format: "%.1f", $0) } })]
        if let line = data.line, !line.isEmpty {
            values.append((data.scoreTitle, .white, clock.times.map { line.score(at: $0).map(String.init) ?? none }))
        } else if !data.scores.isEmpty {
            values.append((data.scoreTitle, .white, texts { $0.score(in: data.scores).map(String.init) ?? none }))
        }
        values += [("TURNS", .white, texts { $0.turns.map(String.init) ?? none }), ("DISTANCE M", .white, texts { measured($0.distance) { "\(Int($0 / 10) * 10)" } })]
        let columns = 4, w = (size.width - 96 * u) / CGFloat(columns), h = 150 * u
        let area = CGRect(x: 48 * u, y: size.height - 48 * u - 2 * h, width: size.width - 96 * u, height: 2 * h)
        root.addSublayer(box(area, radius: 40 * u))
        for (n, v) in values.enumerated() {
            let cell = CGRect(x: area.minX + CGFloat(n % columns) * w, y: area.minY + CGFloat(n / columns) * h, width: w, height: h)
            root.addSublayer(still(v.title, 22 * u, UIColor.white.withAlphaComponent(0.7), CGRect(x: cell.minX + 24 * u, y: cell.minY + 18 * u, width: w - 30 * u, height: 30 * u)))
            root.addSublayer(animated(v.texts, 64 * u, v.color,
                                      CGRect(x: cell.minX + 24 * u, y: cell.minY + 50 * u, width: w - 30 * u, height: 80 * u), clock))
        }
        return root
    }

    private static func box(_ r: CGRect, radius: CGFloat) -> CALayer {
        let l = CALayer()
        l.frame = up(r)
        l.backgroundColor = panel.cgColor
        l.cornerRadius = radius
        return l
    }

    private static func image(_ text: String, _ size: CGFloat, _ color: UIColor, _ box: CGSize) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return UIGraphicsImageRenderer(size: box, format: f).image { _ in
            (text as NSString).draw(at: .zero, withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold), .foregroundColor: color,
            ])
        }.cgImage
    }

    private static func still(_ text: String, _ size: CGFloat, _ color: UIColor, _ r: CGRect) -> CALayer {
        let l = CALayer()
        l.frame = up(r)
        // a long title gets smaller instead of being cut off
        let width = (text as NSString).size(withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)]).width
        l.contents = image(text, size * min(1, r.width / max(width, 1)), color, r.size)
        return l
    }

    private static func animated(_ texts: [String], _ size: CGFloat, _ color: UIColor, _ r: CGRect, _ clock: FrameClock) -> CALayer {
        var cache: [String: CGImage] = [:]
        let l = CALayer()
        l.frame = up(r)
        let changes = clock.runs(texts)
        var images: [CGImage] = []
        for t in changes.values {
            if cache[t] == nil { cache[t] = image(t, size, color, r.size) }
            if let i = cache[t] { images.append(i) }
        }
        guard images.count == changes.values.count, let firstImage = images.first else { return l }
        l.contents = firstImage
        l.add(switching("contents", images, changes.keyTimes, clock.duration), forKey: "contents")
        return l
    }

    private static func switching(_ key: String, _ values: [Any], _ keyTimes: [Double], _ duration: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        // discrete mode needs one more key time than values
        a.keyTimes = keyTimes.map { NSNumber(value: $0) }
        a.calculationMode = .discrete
        a.duration = duration
        a.beginTime = AVCoreAnimationBeginTimeAtZero
        a.isRemovedOnCompletion = false
        a.fillMode = .forwards
        return a
    }
}
#endif
