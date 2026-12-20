#if os(iOS)
import AVFoundation
import MosFusion
import Photos
import UIKit

/// Data of one run for the video HUD. `start` is the wall-clock time of track time `t0`.
public struct HUDData: Sendable {
    public var track: [TrackPoint]
    public var turnEnds: [Double]       // same clock as the track
    public var t0: Double
    public var start: Date
    public var scores: [Int?] = []
    public var msi: Int?
    public var focus: String
    public var focusProgress: Double    // 0...1
    public init(track: [TrackPoint], turnEnds: [Double], t0: Double, start: Date, msi: Int?, focus: String, focusProgress: Double) {
        self.track = track; self.turnEnds = turnEnds; self.t0 = t0; self.start = start
        self.msi = msi; self.focus = focus; self.focusProgress = focusProgress
    }
}

public enum VideoOverlay {
    public enum Failure: LocalizedError {
        case noVideo, noOverlap, export(String), photos
        public var errorDescription: String? {
            switch self {
            case .noVideo: return "Die Datei enthält kein Video."
            case .noOverlap: return "Das Video passt zeitlich nicht zu diesem Lauf. Prüfe Lauf und Aufnahmezeit."
            case .export(let t): return "Export fehlgeschlagen: \(t)"
            case .photos: return "Speichern in Fotos ist nicht erlaubt."
            }
        }
    }

    /// Recording time from the file.
    public static func creationDate(of url: URL) async -> Date? {
        guard let item = try? await AVURLAsset(url: url).load(.creationDate) else { return nil }
        return try? await item.load(.dateValue)
    }

    /// Renders the HUD into the video and returns the new file. `offset` moves the data in seconds.
    @MainActor
    public static func render(video url: URL, recorded: Date, offset: Double, data: HUDData,
                              progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw Failure.noVideo }
        let seconds = try await asset.load(.duration).seconds
        let first = recorded.timeIntervalSince(data.start) + data.t0 + offset   // track time of video second 0
        guard let a = data.track.first, let b = data.track.last, first < b.t, first + seconds > a.t else { throw Failure.noOverlap }

        let composition = AVMutableVideoComposition(propertiesOf: asset)
        let size = composition.renderSize
        let parent = CALayer(), videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        parent.addSublayer(HUDLayer.make(size: size, seconds: seconds, first: first, data: data))
        composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)

        // H.264 1080p works on every device, HEVC is smaller
        let presets = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080]
        var session: AVAssetExportSession?
        for p in presets where session == nil { session = AVAssetExportSession(asset: asset, presetName: p) }
        guard let session else { throw Failure.export("Format wird nicht unterstützt") }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mos_\(UUID().uuidString).mp4")
        session.outputURL = out
        session.outputFileType = .mp4
        session.videoComposition = composition
        session.shouldOptimizeForNetworkUse = true
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in progress(Double(session.progress)) }
        }
        defer { timer.invalidate() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        guard session.status == .completed else { throw Failure.export(session.error?.localizedDescription ?? "unbekannt") }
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

/// Text cannot be animated in an export, so every distinct text becomes one image and the images are switched at 10 Hz.
@MainActor
private enum HUDLayer {
    static let iceBlue = UIColor(red: 0x38 / 255, green: 0xBD / 255, blue: 0xF8 / 255, alpha: 1)
    static let panel = UIColor(red: 0x09 / 255, green: 0x0B / 255, blue: 0x0E / 255, alpha: 0.72)

    /// Layout is written top-down, Core Animation in an export counts from the bottom.
    static var height: CGFloat = 0
    static func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }

    static func make(size: CGSize, seconds: Double, first: Double, data: HUDData) -> CALayer {
        let u = min(size.width, size.height) / 1080      // layout unit
        height = size.height
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        let count = max(Int(seconds * 10), 1)
        var row = 0
        var rows: [TrackPoint?] = []
        var scoreFrames: [String] = []
        var distance: [Double] = []
        var sum = 0.0
        var last: TrackPoint?
        for i in 0..<count {
            let t = first + Double(i) / 10
            while row + 1 < data.track.count, abs(data.track[row + 1].t - t) <= abs(data.track[row].t - t) { row += 1 }
            let p = data.track[row]
            if abs(p.t - t) < 1 {
                if let l = last { sum += min(p.speed, 45) * min(max(p.t - l.t, 0), 1) }
                last = p
                rows.append(p)
            } else {
                rows.append(nil)
            }
            let iq = data.scores.indices.contains(row) ? data.scores[row] : data.msi
            scoreFrames.append(abs(p.t-t) < 1 ? iq.map(String.init) ?? "–" : "–")
            distance.append(sum)
        }

        // speech bubble with the focus and the progress ring
        let bubble = CGRect(x: 48 * u, y: 48 * u, width: 470 * u, height: 150 * u)
        root.addSublayer(box(bubble, radius: 40 * u))
        root.addSublayer(still("ECHTZEIT", 26 * u, iceBlue, CGRect(x: bubble.minX + 150 * u, y: bubble.minY + 26 * u, width: 300 * u, height: 36 * u)))
        root.addSublayer(still(data.focus.uppercased(), 46 * u, .white, CGRect(x: bubble.minX + 150 * u, y: bubble.minY + 66 * u, width: 310 * u, height: 60 * u)))
        for (end, color) in [(1.0, UIColor.white.withAlphaComponent(0.15)), (min(max(data.focusProgress, 0), 1), iceBlue)] {
            let ring = CAShapeLayer()
            ring.frame = up(CGRect(x: bubble.minX + 30 * u, y: bubble.minY + 30 * u, width: 90 * u, height: 90 * u))
            ring.path = UIBezierPath(arcCenter: CGPoint(x: 45 * u, y: 45 * u), radius: 38 * u, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: false).cgPath
            ring.fillColor = nil
            ring.strokeColor = color.cgColor
            ring.lineWidth = 12 * u
            ring.lineCap = .round
            ring.strokeEnd = end
            root.addSublayer(ring)
        }

        // two rows of four values at the bottom
        var values: [(String, (Int) -> String)] = [
            ("KANTE LINKS", { i in rows[i].map { "\(Int(abs($0.edgeLeft).rounded()))°" } ?? "–" }),
            ("KANTE RECHTS", { i in rows[i].map { "\(Int(abs($0.edgeRight).rounded()))°" } ?? "–" }),
            ("KM/H", { i in rows[i].map { "\(Int(($0.speed * 3.6).rounded()))" } ?? "–" }),
            ("G", { i in rows[i].map { String(format: "%.1f", $0.g) } ?? "–" }),
            ("Ski:IQ", { i in scoreFrames[i] }),
            ("TURNS", { i in "\(data.turnEnds.filter { $0 <= first + Double(i) / 10 }.count)" }),
            ("DISTANZ M", { i in "\(Int(distance[i] / 10) * 10)" }),
        ]
        // recorded with the phone only: there are no edge angles, and 0° would be an invented value
        if data.track.allSatisfy({ $0.edgeLeft == 0 && $0.edgeRight == 0 }) { values.removeFirst(2) }
        let columns = 4, w = (size.width - 96 * u) / CGFloat(columns), h = 150 * u
        let area = CGRect(x: 48 * u, y: size.height - 48 * u - 2 * h, width: size.width - 96 * u, height: 2 * h)
        root.addSublayer(box(area, radius: 40 * u))
        for (n, v) in values.enumerated() {
            let cell = CGRect(x: area.minX + CGFloat(n % columns) * w, y: area.minY + CGFloat(n / columns) * h, width: w, height: h)
            root.addSublayer(still(v.0, 22 * u, UIColor.white.withAlphaComponent(0.7), CGRect(x: cell.minX + 24 * u, y: cell.minY + 18 * u, width: w - 30 * u, height: 30 * u)))
            root.addSublayer(animated((0..<count).map(v.1), 64 * u, n < 2 ? iceBlue : .white,
                                      CGRect(x: cell.minX + 24 * u, y: cell.minY + 50 * u, width: w - 30 * u, height: 80 * u), seconds))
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
        l.contents = image(text, size, color, r.size)
        return l
    }

    private static func animated(_ texts: [String], _ size: CGFloat, _ color: UIColor, _ r: CGRect, _ seconds: Double) -> CALayer {
        var cache: [String: CGImage] = [:]
        let l = CALayer()
        l.frame = up(r)
        var images: [CGImage] = []
        for t in texts {
            if cache[t] == nil { cache[t] = image(t, size, color, r.size) }
            if let i = cache[t] { images.append(i) }
        }
        guard images.count == texts.count, let firstImage = images.first else { return l }
        l.contents = firstImage
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = images
        // discrete mode needs one more key time than values
        a.keyTimes = (0...images.count).map { NSNumber(value: Double($0) / Double(images.count)) }
        a.calculationMode = .discrete
        a.duration = max(seconds, 0.1)
        a.beginTime = AVCoreAnimationBeginTimeAtZero
        a.isRemovedOnCompletion = false
        a.fillMode = .forwards
        l.add(a, forKey: "contents")
        return l
    }
}
#endif
