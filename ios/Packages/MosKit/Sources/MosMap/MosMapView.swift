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

    public static func styleURL(bundle: Bundle = .main, daylight: Bool = false) -> URL? {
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
            ski: downloaded("ski_alps.pmtiles") ?? maps.appendingPathComponent("ski_at.pmtiles"),
            contours: downloaded("contours_at.pmtiles") ?? maps.appendingPathComponent("contours_skiwelt.pmtiles"))
        // file:// instead of asset://, so that map files and fonts are loaded in the same way
        let glyphs = resources.absoluteURL.absoluteString + (resources.absoluteString.hasSuffix("/") ? "" : "/") + "Glyphs"
        var templateData = data
        if daylight, var text = String(data:data,encoding:.utf8) {
            let colors = ["#0F141B":"#F9FAFC","#12201A":"#E3EDF0","#0A2A3A":"#9DDFF7",
                          "#2A3646":"#E5E9EC","#3C4B60":"#CEDCE4","#232B36":"#D9D5C9",
                          "#1B222C":"#EAE5E1","#FFFFFF":"#384657","#090B0E":"#FEFEFE","#AAB7C5":"#677888"]
            for (from,to) in colors { text = text.replacingOccurrences(of:from,with:to) }
            templateData = Data(text.utf8)
        }
        guard let style = try? StyleBuilder.build(template: templateData, files: files, glyphs: glyphs) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mos_style_\(daylight ? "day" : "night")_\(files.austria == nil ? "sw" : "at").json")
        do { try style.write(to: out, options: .atomic) } catch { return nil }
        return out
    }
}

/// A place on the map. `color` is 0xRRGGBB, `symbol` an SF Symbol.
public struct MapPin: Equatable, Sendable, Identifiable {
    public var id: String, title: String, lat: Double, lon: Double, color: UInt32, symbol: String
    public init(id: String, title: String, lat: Double, lon: Double, color: UInt32 = 0x38BDF8, symbol: String = "mappin") {
        self.id = id; self.title = title; self.lat = lat; self.lon = lon; self.color = color; self.symbol = symbol
    }
}

/// What the colour of the track shows.
public enum TrackColour: Sendable { case edge, speed }

final class PinAnnotation: MLNPointAnnotation { var pin = MapPin(id: "", title: "", lat: 0, lon: 0) }

public struct MosMapView: UIViewRepresentable {
    public static let attribution = "Daten von OpenSkiData / OpenSkiMap.org, © OpenStreetMap-Mitwirkende (ODbL), Skimap.org, Who's On First, © Mapterhorn · Höhen AWS Terrain Tiles · Karten © Protomaps"
    public static let skiwelt = CLLocationCoordinate2D(latitude: 47.475, longitude: 12.22)

    var track: [TrackPoint]
    var tilted: Bool
    var follow: Bool
    var fitTrack: Bool
    private var daylight = false
    public func dayStyle(_ enabled:Bool) -> MosMapView { var v = self; v.daylight = enabled; return v }
    var styleVersion: Int
    var pins: [MapPin] = []
    var colour = TrackColour.edge
    var onPress: ((Double, Double) -> Void)?
    var selection: ((String) -> Void)?
    public func onSelection(_ action: ((String) -> Void)?) -> Self {
        var copy = self; copy.selection = action; return copy
    }
    var center: CLLocationCoordinate2D?

    /// Increase `styleVersion` after a download to load the new map files.
    public init(track: [TrackPoint] = [], tilted: Bool = false, follow: Bool = false, fitTrack: Bool = false, styleVersion: Int = 0) {
        self.track = track; self.tilted = tilted; self.follow = follow; self.fitTrack = fitTrack; self.styleVersion = styleVersion
    }

    /// Long press on the map gives the coordinate back.
    public func pins(_ p: [MapPin], onPress f: ((Double, Double) -> Void)? = nil) -> MosMapView {
        var v = self
        v.pins = p; v.onPress = f
        return v
    }
    public func colour(_ c: TrackColour) -> MosMapView { var v = self; v.colour = c; return v }
    public func center(lat: Double, lon: Double) -> MosMapView { var v = self; v.center = CLLocationCoordinate2D(latitude: lat, longitude: lon); return v }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> MLNMapView {
        let v = MLNMapView(frame: .zero, styleURL: MapStyleLoader.styleURL(daylight:daylight))
        v.delegate = context.coordinator
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.logoView.isHidden = true
        v.attributionButton.isHidden = true     // the app shows its own attribution line
        v.minimumZoomLevel = 5
        v.maximumZoomLevel = 17
        v.setCenter(center ?? Self.skiwelt, zoomLevel: center == nil ? 11 : 13, animated: false)
        v.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:))))
        context.coordinator.styleVersion = styleVersion
        return v
    }

    public func updateUIView(_ v: MLNMapView, context: Context) {
        let c = context.coordinator
        if c.styleVersion != styleVersion {
            c.styleVersion = styleVersion
            v.styleURL = MapStyleLoader.styleURL(daylight:daylight)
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
        c.onPress = onPress
        c.selection = selection
        if c.colour != colour { c.colour = colour; c.redraw() }
        c.show(pins, on: v)
        c.track = track
        c.draw(on: v)
    }

    @MainActor
    public final class Coordinator: NSObject, MLNMapViewDelegate {
        var track: [TrackPoint] = []
        var fitTrack = false
        var tilted = false
        var styleVersion = 0
        var colour = TrackColour.edge
        var onPress: ((Double, Double) -> Void)?
        var selection: ((String) -> Void)?
        public func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            guard let pin = annotation as? PinAnnotation, let selection else { return }
            mapView.deselectAnnotation(annotation, animated:false)
            selection(pin.pin.id)
        }
        private var drawn = -1
        private var fitted = false
        private var shown: [MapPin] = []

        func redraw() { drawn = -1 }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let v = g.view as? MLNMapView, let onPress else { return }
            let c = v.convert(g.location(in: v), toCoordinateFrom: v)
            onPress(c.latitude, c.longitude)
        }

        func show(_ pins: [MapPin], on v: MLNMapView) {
            guard pins != shown else { return }
            shown = pins
            v.removeAnnotations((v.annotations ?? []).filter { $0 is PinAnnotation })
            v.addAnnotations(pins.map {
                let a = PinAnnotation()
                a.pin = $0
                a.title = $0.title
                a.coordinate = CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
                return a
            })
        }

        public func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let p = (annotation as? PinAnnotation)?.pin else { return nil }
            let v = MLNAnnotationView(annotation: annotation, reuseIdentifier: nil)
            v.frame = CGRect(x: 0, y: 0, width: 34, height: 34)
            v.layer.cornerRadius = 17
            v.backgroundColor = UIColor(red: CGFloat(p.color >> 16 & 0xFF) / 255, green: CGFloat(p.color >> 8 & 0xFF) / 255, blue: CGFloat(p.color & 0xFF) / 255, alpha: 1)
            let i = UIImageView(image: UIImage(systemName: p.symbol))
            i.tintColor = .black
            i.contentMode = .scaleAspectFit
            i.frame = v.bounds.insetBy(dx: 8, dy: 8)
            v.addSubview(i)
            return v
        }
        public func mapView(_ mapView: MLNMapView, annotationCanShowCallout annotation: MLNAnnotation) -> Bool { annotation is PinAnnotation }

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
                // the style has one colour ramp from 0 to 70, so speed uses km/h on the same scale
                f.attributes = ["ea": colour == .speed ? p.speed * 3.6 : max(abs(p.edgeLeft), abs(p.edgeRight))]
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
            // somebody who stands still has a track without size
            sw.latitude -= 0.0005; sw.longitude -= 0.0005; ne.latitude += 0.0005; ne.longitude += 0.0005
            v.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: sw, ne: ne),
                                         edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
                                         animated: false, completionHandler: nil)
        }
    }
}
#endif
