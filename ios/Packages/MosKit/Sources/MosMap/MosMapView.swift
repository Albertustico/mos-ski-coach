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

    /// Map file by name: the imported or downloaded one if it is intact, otherwise the one in the app. nil if none can be read.
    public static func file(_ name: String, bundled: String? = nil, bundle: Bundle = .main) -> URL? {
        let own = MapPack.file(name == "ski_alps.pmtiles" ? "ski_at.pmtiles" : name, in: downloads) ?? downloads.appendingPathComponent(name)
        if (try? PMTilesFile(contentsOf: own, role: name)) != nil { return own }
        guard let bundled, let url = bundle.resourceURL?.appendingPathComponent("Maps").appendingPathComponent(bundled),
              (try? PMTilesFile(contentsOf: url)) != nil else { return nil }
        return url
    }

    public static func styleURL(bundle: Bundle = .main, daylight: Bool = false, fullPistes: Bool = false) -> URL? {
        guard let resources = bundle.resourceURL,
              let template = bundle.url(forResource: "mos_style", withExtension: "json"),
              let data = try? Data(contentsOf: template) else { return nil }
        var files = StyleBuilder.Files(
            base: file("skiwelt_base.pmtiles", bundled: "skiwelt_base.pmtiles", bundle: bundle),
            austria: file("at_base.pmtiles"),
            ski: file("ski_alps.pmtiles", bundled: "ski_at.pmtiles", bundle: bundle),
            contours: file("contours_at.pmtiles", bundled: "contours_skiwelt.pmtiles", bundle: bundle))
        if files.contours?.lastPathComponent == "contours_at.pmtiles" {
            files.detailContours = bundle.resourceURL?.appendingPathComponent("Maps/contours_skiwelt.pmtiles")
        }
        // file:// instead of asset://, so that map files and fonts are loaded in the same way
        let glyphs = resources.absoluteURL.absoluteString + (resources.absoluteString.hasSuffix("/") ? "" : "/") + "Glyphs"
        guard let style = try? StyleBuilder.build(template: data, files: files, glyphs: glyphs, daylight: daylight, fullPistes: fullPistes) else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("mos_style_\(daylight ? "day" : "night")_\(files.austria == nil ? "sw" : "at")\(fullPistes ? "_full" : "").json")
        do { try style.write(to: out, options: .atomic) } catch { return nil }
        return out
    }
}

extension MapStyleLoader {
    /// An empty local style for the case that the offline style cannot be built. The map engine must never get nil,
    /// because it then loads a style of its own from the internet. If even this cannot be written, the address leads nowhere.
    static func emptyStyle() -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mos_style_empty.json")
        try? Data(#"{"version":8,"sources":{},"layers":[]}"#.utf8).write(to: out, options: .atomic)
        return out
    }
}

/// A place on the map. `color` is 0xRRGGBB, `symbol` an SF Symbol.
public struct MapPin: Equatable, Sendable, Identifiable {
    public var id: String, title: String, lat: Double, lon: Double, color: UInt32, symbol: String
    /// A small dot without its symbol, for places that lie close to each other.
    public var small: Bool
    public init(id: String, title: String, lat: Double, lon: Double, color: UInt32 = 0x38BDF8, symbol: String = "mappin", small: Bool = false) {
        self.id = id; self.title = title; self.lat = lat; self.lon = lon; self.color = color; self.symbol = symbol
        self.small = small
    }
}

/// What the colour of the track shows.
public enum TrackColour: Sendable { case edge, speed }

final class PinAnnotation: MLNPointAnnotation { var pin = MapPin(id: "", title: "", lat: 0, lon: 0) }

public struct MosMapView: UIViewRepresentable {
    public static let attribution = "Data from OpenSkiData / OpenSkiMap.org, © OpenStreetMap contributors (ODbL), Skimap.org, Who's On First, © Mapterhorn · Elevation AWS Terrain Tiles · Maps © Protomaps"
    /// Complete wording for the info screen, see maps/DATA_SOURCES.md. The short line stays on the map.
    public static let fullAttribution = attribution + "\n\nElevation: Austria terrain data © offene Daten Österreichs – Digitales Geländemodell (DGM) Österreich; Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers; global GMTED2010 and SRTM terrain data courtesy of the U.S. Geological Survey."
    public static let skiwelt = CLLocationCoordinate2D(latitude: 47.475, longitude: 12.22)

    private static let noteTag = 147
    fileprivate static let dotTag = 148
    var track: [TrackPoint]
    var tilted: Bool
    var follow: Bool
    var fitTrack: Bool
    private var daylight = false
    /// The pistes in their full colour, for the maps whose subject they are.
    public func fullPistes() -> MosMapView { var v = self; v.showsFullPistes = true; return v }
    public func dayStyle(_ enabled:Bool) -> MosMapView { var v = self; v.daylight = enabled; return v }
    var styleVersion: Int
    private var showsFullPistes = false
    var pins: [MapPin] = []
    var colour = TrackColour.edge
    var onPress: ((Double, Double) -> Void)?
    var selection: ((String) -> Void)?
    public func onSelection(_ action: ((String) -> Void)?) -> Self {
        var copy = self; copy.selection = action; return copy
    }
    var center: CLLocationCoordinate2D?
    var highlight: [[PisteDirectory.Place]] = []
    private var history = false
    var cursor: ReplayPosition?
    var section: ClosedRange<Double>?
    var tap: ((Double, Double, Double) -> Void)?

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

    /// Draws these lines on top and moves the map so that all of them are visible.
    public func highlight(_ lines: [[PisteDirectory.Place]]) -> MosMapView { var v = self; v.highlight = lines; return v }
    /// Many tracks at once, thin and see-through instead of the marked piste, so that ground skied often gets darker.
    public func history(_ lines: [[PisteDirectory.Place]]) -> MosMapView { var v = self; v.highlight = lines; v.history = true; return v }

    /// Position of the replay. The disc around it shows how far the skier can have been away from it.
    public func cursor(_ p: ReplayPosition?) -> MosMapView { var v = self; v.cursor = p; return v }
    /// Highlights the part of the track between two times.
    public func section(_ r: ClosedRange<Double>?) -> MosMapView { var v = self; v.section = r; return v }
    /// Gives latitude, longitude and the metres that a finger covers at the current zoom.
    public func onTap(_ f: ((Double, Double, Double) -> Void)?) -> MosMapView { var v = self; v.tap = f; return v }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> MLNMapView {
        let style = MapStyleLoader.styleURL(daylight:daylight, fullPistes:showsFullPistes)
        let v = MLNMapView(frame: .zero, styleURL: style ?? MapStyleLoader.emptyStyle())
        if style == nil {
            let note = UILabel()
            note.text = "Offline map unavailable"
            note.font = .preferredFont(forTextStyle: .footnote)
            note.tag = Self.noteTag
            note.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(note)
            NSLayoutConstraint.activate([note.centerXAnchor.constraint(equalTo: v.centerXAnchor), note.centerYAnchor.constraint(equalTo: v.centerYAnchor)])
        }
        v.delegate = context.coordinator
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.logoView.isHidden = true
        v.attributionButton.isHidden = true     // the app shows its own attribution line
        v.minimumZoomLevel = 5
        v.maximumZoomLevel = 17
        v.setCenter(center ?? Self.skiwelt, zoomLevel: center == nil ? 11 : 13, animated: false)
        v.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:))))
        if tap != nil {
            let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
            // the map's own taps (zoom, pins) go first
            for r in v.gestureRecognizers ?? [] where r is UITapGestureRecognizer { single.require(toFail: r) }
            v.addGestureRecognizer(single)
        }
        context.coordinator.styleVersion = styleVersion
        return v
    }

    public func updateUIView(_ v: MLNMapView, context: Context) {
        let c = context.coordinator
        if c.styleVersion != styleVersion {
            c.styleVersion = styleVersion
            // a style that cannot be built leaves the last good one in place
            if let style = MapStyleLoader.styleURL(daylight:daylight, fullPistes:showsFullPistes) {
                v.styleURL = style
                v.viewWithTag(Self.noteTag)?.removeFromSuperview()
            }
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
        c.tap = tap
        if c.colour != colour { c.colour = colour; c.redraw() }
        c.show(pins, on: v)
        c.track = track
        c.draw(on: v)
        c.history = history
        c.show(highlight: highlight, on: v)
        c.show(cursor: cursor, section: section, on: v)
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
        var tap: ((Double, Double, Double) -> Void)?
        /// What of `track` was drawn. A recording grows for hours, so only its open end is drawn again.
        private var line = GrowingTrack()
        /// False: the map has nothing of it, or in the wrong colours.
        private var drawn = false
        private var cursor: ReplayPosition?
        private var section: ClosedRange<Double>?
        private var overlaid = false
        private var fitted = false
        private var shown: [MapPin] = []

        func redraw() { drawn = false }

        private var highlight: [[PisteDirectory.Place]] = []
        private var highlighted = false
        var history = false
        private var centred = false

        func show(highlight lines: [[PisteDirectory.Place]], on v: MLNMapView) {
            if lines != highlight {
                highlight = lines
                highlighted = false
                centred = false
            }
            // the style loads later than the view appears, see didFinishLoading; by then the view also has its size
            guard !highlighted, let style = v.style else { return }
            highlighted = true
            // only once per line, a reloaded style keeps where the rider has moved the map
            if !centred, let box = PisteDirectory.bounds(lines) {
                centred = true
                v.setVisibleCoordinateBounds(
                    MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: box.sw.lat, longitude: box.sw.lon),
                                        ne: CLLocationCoordinate2D(latitude: box.ne.lat, longitude: box.ne.lon)),
                    edgePadding: UIEdgeInsets(top: 90, left: 40, bottom: 150, right: 40), animated: false, completionHandler: nil)
            }
            let shape = MLNShapeCollectionFeature(shapes: lines.map { line in
                var c = line.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                return MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
            })
            if let source = style.source(withIdentifier: "highlight") as? MLNShapeSource {
                source.shape = shape
            } else if !lines.isEmpty {
                let source = MLNShapeSource(identifier: "highlight", shape: shape, options: nil)
                style.addSource(source)
                // a wide soft band under a solid line, so that the difficulty colour is not needed to find it
                let marked = [("highlight_glow", 16.0, UIColor.systemYellow, 0.55), ("highlight_line", 5.0, UIColor.systemOrange, 1.0)]
                for (id, width, colour, opacity) in history ? [("history_line", 4.0, UIColor.systemBlue, 0.35)] : marked {
                    let layer = MLNLineStyleLayer(identifier: id, source: source)
                    layer.lineWidth = NSExpression(forConstantValue: width)
                    layer.lineColor = NSExpression(forConstantValue: colour)
                    layer.lineOpacity = NSExpression(forConstantValue: opacity)
                    layer.lineCap = NSExpression(forConstantValue: "round")
                    layer.lineJoin = NSExpression(forConstantValue: "round")
                    style.addLayer(layer)
                }
            }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let v = g.view as? MLNMapView else { return }
            let c = v.convert(g.location(in: v), toCoordinateFrom: v)
            tap?(c.latitude, c.longitude, 28 * v.metersPerPoint(atLatitude: c.latitude))
        }

        func show(cursor: ReplayPosition?, section: ClosedRange<Double>?, on v: MLNMapView) {
            guard !overlaid || cursor != self.cursor || section != self.section else { return }
            let newSection = !overlaid || section != self.section
            self.cursor = cursor
            self.section = section
            guard let style = v.style, let dot = style.source(withIdentifier: "cursor") as? MLNShapeSource,
                  let area = style.source(withIdentifier: "area") as? MLNShapeSource,
                  let marked = style.source(withIdentifier: "section") as? MLNShapeSource else { overlaid = false; return }
            overlaid = true
            if let p = cursor {
                let f = MLNPointFeature()
                f.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
                dot.shape = f
                var ring = TrackReplay.ring(lat: p.lat, lon: p.lon, radius: max(p.radius, 0.1))
                    .map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                area.shape = MLNPolygonFeature(coordinates: &ring, count: UInt(ring.count))
            } else {
                dot.shape = nil
                area.shape = nil
            }
            guard newSection else { return }
            let steps = section.map { line.steps(in: $0) } ?? []
            marked.shape = steps.isEmpty ? nil : MLNShapeCollectionFeature(shapes: steps.map { feature($0) })
        }

        private func feature(_ s: GrowingTrack.Step) -> MLNPolylineFeature {
            var c = [CLLocationCoordinate2D(latitude: s.from.lat, longitude: s.from.lon), CLLocationCoordinate2D(latitude: s.to.lat, longitude: s.to.lon)]
            return MLNPolylineFeature(coordinates: &c, count: 2)
        }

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
            let fill = UIColor(red: CGFloat(p.color >> 16 & 0xFF) / 255, green: CGFloat(p.color >> 8 & 0xFF) / 255, blue: CGFloat(p.color & 0xFF) / 255, alpha: 1)
            if p.small {
                // 28 points to touch, 8 points to see: the dots must not hide the track under them
                v.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
                let dot = UIView(frame: v.bounds.insetBy(dx: 10, dy: 10))
                dot.backgroundColor = fill
                dot.layer.cornerRadius = 4
                dot.layer.borderWidth = 1.5
                dot.layer.borderColor = UIColor.white.cgColor
                dot.tag = MosMapView.dotTag
                dot.isHidden = !dotsFit(mapView)
                v.addSubview(dot)
                return v
            }
            v.frame = CGRect(x: 0, y: 0, width: 34, height: 34)
            v.layer.cornerRadius = 17
            v.backgroundColor = fill
            let i = UIImageView(image: UIImage(systemName: p.symbol))
            i.tintColor = .black
            i.contentMode = .scaleAspectFit
            i.frame = v.bounds.insetBy(dx: 8, dy: 8)
            v.addSubview(i)
            return v
        }
        private func dotsFit(_ v: MLNMapView) -> Bool {
            DotRoom.fits(shown.filter(\.small).map { ($0.lat, $0.lon) }, metresPerPoint: v.metersPerPoint(atLatitude: v.centerCoordinate.latitude))
        }
        /// Zoomed out, the turn dots would run into each other and hide the track. They can still be tapped.
        public func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            guard shown.contains(where: \.small) else { return }
            let hidden = !dotsFit(mapView)
            for pin in mapView.annotations ?? [] where (pin as? PinAnnotation)?.pin.small == true {
                mapView.view(for: pin)?.viewWithTag(MosMapView.dotTag)?.isHidden = hidden
            }
        }
        public func mapView(_ mapView: MLNMapView, annotationCanShowCallout annotation: MLNAnnotation) -> Bool { annotation is PinAnnotation }

        public func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            drawn = false
            overlaid = false
            draw(on: mapView)
            highlighted = false
            show(highlight: highlight, on: mapView)
            show(cursor: cursor, section: section, on: mapView)
        }

        /// One line feature per GPS step with its value as property `ea`. Without a measured value the property is missing
        /// and the line is grey. The colours are in TrackScale.
        func draw(on v: MLNMapView) {
            guard let source = v.style?.source(withIdentifier: "track") as? MLNShapeSource,
                  let end = v.style?.source(withIdentifier: "track_open") as? MLNShapeSource else { return }
            var change = line.update(track)
            if !drawn { change = .all }
            guard change != .none else { return }
            drawn = true
            overlaid = false        // the section belongs to the old track
            func shape(_ steps: [GrowingTrack.Step]) -> MLNShape {
                MLNShapeCollectionFeature(shapes: steps.map { s in
                    let f = feature(s)
                    // one colour ramp from 0 to 70, so speed uses km/h on the same scale
                    if let value = colour == .speed ? s.speed.map({ $0 * 3.6 }) : s.edge { f.attributes = ["ea": value] }
                    return f
                })
            }
            if change == .all { source.shape = shape(line.closed) }
            end.shape = shape(line.open)
            guard fitTrack, !fitted else { return }
            let placed = track.filter(\.hasPosition)
            guard let first = placed.first else { return }
            fitted = true       // only once, the replay shows growing parts of the same track
            var sw = CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon), ne = sw
            for p in placed {
                sw.latitude = min(sw.latitude, p.lat); sw.longitude = min(sw.longitude, p.lon)
                ne.latitude = max(ne.latitude, p.lat); ne.longitude = max(ne.longitude, p.lon)
            }
            // somebody who stands still has a track without size
            sw.latitude -= 0.0005; sw.longitude -= 0.0005; ne.latitude += 0.0005; ne.longitude += 0.0005
            // some maps reach under the status bar, the track must not end behind the Dynamic Island
            let window = v.window
            let covered = MapFit.extraTop(windowInset: Double(window?.safeAreaInsets.top ?? 0),
                                          mapTop: Double(window.map { v.convert(v.bounds, to: $0).minY } ?? 0),
                                          viewInset: Double(v.safeAreaInsets.top), applied: Double(v.contentInset.top))
            v.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: sw, ne: ne),
                                         edgePadding: UIEdgeInsets(top: 40 + CGFloat(covered), left: 40, bottom: 40, right: 40),
                                         animated: false, completionHandler: nil)
        }
    }
}
#endif
