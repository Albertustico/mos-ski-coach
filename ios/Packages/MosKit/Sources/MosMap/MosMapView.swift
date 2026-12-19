#if os(iOS)
import CoreLocation
import MapLibre
import MosFusion
import MosMapCore
import SwiftUI

/// Finds the map files and writes the final style file.
public enum MapStyleLoader {
    /// Downloaded maps live here, outside of the bundle.
    public static var downloads: URL {
        // not "Application Support": a path without spaces needs no escaping inside the pmtiles address
        let d = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MosMaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    public static func styleURL(bundle: Bundle = .main) -> URL? {
        guard let resources = bundle.resourceURL,
              let template = bundle.url(forResource: "mos_style", withExtension: "json"),
              let data = try? Data(contentsOf: template) else { return nil }
        let maps = resources.appendingPathComponent("Maps")
        func downloaded(_ name: String) -> URL? {
            let f = downloads.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: f.path) ? f : nil
        }
        let files = StyleBuilder.Files(
            base: maps.appendingPathComponent("skiwelt_base.pmtiles"),
            austria: downloaded("at_base.pmtiles"),
            ski: maps.appendingPathComponent("ski_at.pmtiles"),
            contours: downloaded("contours_at.pmtiles") ?? maps.appendingPathComponent("contours_skiwelt.pmtiles"))
        // file:// instead of asset://, so that map files and fonts are loaded in the same way
        let glyphs = resources.absoluteURL.absoluteString + (resources.absoluteString.hasSuffix("/") ? "" : "/") + "Glyphs"
        guard let style = try? StyleBuilder.build(template: data, files: files, glyphs: glyphs) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mos_style_\(files.austria == nil ? "sw" : "at").json")
        do { try style.write(to: out, options: .atomic) } catch { return nil }
        return out
    }
}

public struct MosMapView: UIViewRepresentable {
    public static let attribution = "Daten von OpenSkiData / OpenSkiMap.org, © OpenStreetMap-Mitwirkende (ODbL), Skimap.org, Who's On First, © Mapterhorn · Karten © Protomaps"
    public static let skiwelt = CLLocationCoordinate2D(latitude: 47.475, longitude: 12.22)

    var track: [TrackPoint]
    var tilted: Bool
    var follow: Bool
    var fitTrack: Bool
    var styleVersion: Int

    /// Increase `styleVersion` after a download to load the new map files.
    public init(track: [TrackPoint] = [], tilted: Bool = false, follow: Bool = false, fitTrack: Bool = false, styleVersion: Int = 0) {
        self.track = track; self.tilted = tilted; self.follow = follow; self.fitTrack = fitTrack; self.styleVersion = styleVersion
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> MLNMapView {
        let v = MLNMapView(frame: .zero, styleURL: MapStyleLoader.styleURL())
        v.delegate = context.coordinator
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.logoView.isHidden = true
        v.attributionButton.isHidden = true     // the app shows its own attribution line
        v.minimumZoomLevel = 5
        v.maximumZoomLevel = 17
        v.setCenter(Self.skiwelt, zoomLevel: 11, animated: false)
        context.coordinator.styleVersion = styleVersion
        return v
    }

    public func updateUIView(_ v: MLNMapView, context: Context) {
        let c = context.coordinator
        if c.styleVersion != styleVersion {
            c.styleVersion = styleVersion
            v.styleURL = MapStyleLoader.styleURL()
        }
        if v.showsUserLocation != follow {
            v.showsUserLocation = follow
            v.userTrackingMode = follow ? .follow : .none
        }
        let pitch: CGFloat = tilted ? 45 : 0
        if abs(v.camera.pitch - pitch) > 1, c.tilted != tilted {
            let cam = v.camera
            cam.pitch = pitch
            v.setCamera(cam, animated: true)
        }
        c.tilted = tilted
        c.fitTrack = fitTrack
        c.track = track
        c.draw(on: v)
    }

    @MainActor
    public final class Coordinator: NSObject, MLNMapViewDelegate {
        var track: [TrackPoint] = []
        var fitTrack = false
        var tilted = false
        var styleVersion = 0
        private var drawn = -1
        private var fitted = false

        public func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            drawn = -1
            draw(on: mapView)
        }

        /// One line feature per GPS step with the edge angle as property `ea`. The colours are in mos_style.json.
        func draw(on v: MLNMapView) {
            guard track.count != drawn, let source = v.style?.source(withIdentifier: "track") as? MLNShapeSource else { return }
            drawn = track.count
            var features: [MLNPolylineFeature] = []
            var last: TrackPoint?
            for p in track {
                guard let a = last else { last = p; continue }
                guard a.lat != p.lat || a.lon != p.lon else { continue }    // GPS is slower than the track rate
                last = p
                guard p.t - a.t < 5 else { continue }
                var line = [CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon),
                            CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)]
                let f = MLNPolylineFeature(coordinates: &line, count: UInt(line.count))
                f.attributes = ["ea": max(abs(p.edgeLeft), abs(p.edgeRight))]
                features.append(f)
            }
            source.shape = MLNShapeCollectionFeature(shapes: features)
            guard fitTrack, !fitted, let first = track.first else { return }
            fitted = true       // only once, the replay shows growing parts of the same track
            var sw = CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon), ne = sw
            for p in track {
                sw.latitude = min(sw.latitude, p.lat); sw.longitude = min(sw.longitude, p.lon)
                ne.latitude = max(ne.latitude, p.lat); ne.longitude = max(ne.longitude, p.lon)
            }
            v.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: sw, ne: ne),
                                         edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
                                         animated: false, completionHandler: nil)
        }
    }
}
#endif
