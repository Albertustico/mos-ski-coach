import CoreLocation
import MapKit
import MosCore
import MosFusion
import MosMap
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: bus stop alarm

struct TransitView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "stop" }, sort: \Item.created) private var stops: [Item]
    @Query(filter: #Predicate<Activity> { $0.kind == "transit" }, sort: \Activity.start, order: .reverse) private var history: [Activity]
    @State private var pick = false
    @State private var edit: Item?
    @State private var test: String?
    private var t: Transit { suite.transit }

    var body: some View {
        Screen(title: "Haltestellen-Wecker") {
            if suite.locator.denied { ErrorNote(text: "Ohne Standort kann der Wecker nicht funktionieren.", settings: true) }
            if !suite.locator.denied && suite.locator.status != .notDetermined && !suite.locator.precise { ErrorNote(text: "Der genaue Standort ist ausgeschaltet. Schalte ihn in den iOS-Einstellungen für MO'S ein, sonst ist der Wecker zu ungenau.", settings: true) }
            if t.active { live }
            Button("Haltestelle auf der Karte wählen") { pick = true }.buttonStyle(BigButtonStyle(filled: stops.isEmpty)).accessibilityIdentifier("pick-stop")
            if stops.isEmpty { EmptyNote(icon: "bus.fill", title: "Noch keine Haltestelle", text: "Suche deine Haltestelle oder tippe sie auf der Karte an. Etwa 300 Meter vorher meldet sich JARVIS über deine Kopfhörer.") }
            ForEach(stops.sorted { $0.favorite && !$1.favorite }) { s in
                Card {
                    Row(icon: "bus.fill", title: s.title, detail: "Alarm bei etwa \(Show.int(s.number > 0 ? s.number : 300)) m\(s["route"].isEmpty ? "" : " · Route \(s["route"])")", tint: Module.explore.tint) {
                        Button { s.favorite.toggle(); try? context.save() } label: { Image(systemName: s.favorite ? "star.fill" : "star").frame(width: 44, height: 44) }.accessibilityLabel(s.favorite ? "Kein Favorit" : "Favorit")
                    }
                    HStack {
                        Button("Aktivieren") { t.start([s]); Haptic.success() }.buttonStyle(SmallButtonStyle(filled: true))
                        Button("Bearbeiten") { edit = s }.buttonStyle(SmallButtonStyle())
                        Button("Testfahrt") { test = Self.simulate(s) }.buttonStyle(SmallButtonStyle())
                    }
                }
            }
            if let test { Card { Text("Simulierte Testfahrt").font(MosFont.of(17, .semibold)); Text(test).font(MosFont.of(15)) } }
            routes
            Button("Auch bei geschlossener App melden") { suite.locator.askAlways() }.buttonStyle(SmallButtonStyle())
            Hint("Die Auslösung ist nicht auf den Meter genau. Im Tunnel, bei schlechtem Empfang oder wenn iOS die App beendet, kann der Alarm später oder gar nicht kommen. Achte bei wichtigen Fahrten auch selbst auf die Haltestelle.")
            if !t.log.isEmpty {
                SectionTitle("Diagnose")
                Card { ForEach(t.log.prefix(12)) { l in Text("\(l.date.formatted(date: .omitted, time: .standard)) \(l.text)").font(MosFont.of(13)) } }
            }
            if !history.isEmpty {
                SectionTitle("Alarme")
                ForEach(history.prefix(10)) { a in Text("\(Show.due(a.start)) \(Show.clock(a.start)): \(a.title), bei \(Show.int(a.distance)) m, GPS ±\(Show.int(a.value)) m").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            }
        }
        .sheet(isPresented: $pick) { StopPicker() }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .stop) }
    }

    private var live: some View {
        Card {
            Text(t.ringing ? "Aussteigen" : "Wecker aktiv").font(MosFont.of(20, .bold)).foregroundStyle(t.ringing ? MosColor.warning : MosColor.mint)
            Text(t.stop_?.name ?? "").font(MosFont.of(18, .medium))
            Text(t.distance.map(Show.metres) ?? "GPS sucht").font(MosFont.number(54)).contentTransition(.numericText())
            Text(t.accuracy.map { "GPS ±\(Show.int($0)) m" } ?? "Noch keine Position").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            if t.ringing { Button("Verstanden") { t.acknowledge() }.buttonStyle(BigButtonStyle(filled: true)) }
            HStack {
                if t.current + 1 < t.stops.count { Button("Nächste Haltestelle") { t.next() }.buttonStyle(SmallButtonStyle(filled: !t.ringing)) }
                Button("Wieder scharf stellen") { t.rearm() }.buttonStyle(SmallButtonStyle())
            }
            Button("Wecker beenden") { t.stop() }.buttonStyle(BigButtonStyle())
        }
    }

    @ViewBuilder private var routes: some View {
        let r = Dictionary(grouping: stops.filter { !$0["route"].isEmpty }) { $0["route"] }.sorted { $0.key < $1.key }
        if !r.isEmpty {
            SectionTitle("Routen")
            ForEach(r, id: \.key) { n, l in
                Card { Row(icon: "point.topleft.down.to.point.bottomright.curvepath", title: n, detail: l.map(\.title).joined(separator: ", "), tint: Module.explore.tint) { Button("Start") { t.start(l) }.buttonStyle(SmallButtonStyle(filled: true)) } }
            }
            Hint("Die Haltestellen einer Route folgen in der Reihenfolge, in der du sie angelegt hast.")
        }
    }

    /// Runs the real alarm logic on an invented ride. It shows what the settings do, nothing is stored.
    static func simulate(_ s: Item) -> String {
        let lat = Double(s["lat"]) ?? 0, lon = Double(s["lon"]) ?? 0
        return [30.0, 50, 80].map { kmh in
            var l = TransitAlarmLogic(stop: .init(name: s.title, lat: lat, lon: lon, radius: s.number > 0 ? s.number : 300))
            let v = kmh / 3.6
            for t in 0..<600 {
                let d = 3000 - v * Double(t)
                if d < 0 { break }
                let p = GeoPoint(lat: lat + d / 111_195, lon: lon, alt: nil, time: Double(t), speed: v, accuracy: 12, course: 180)
                if case .alarm(let a, _) = l.update(p) { return "Bei \(Int(kmh)) km/h: Alarm etwa \(Show.int(a)) m vorher, das sind \(Show.int(a / v)) Sekunden." }
            }
            return "Bei \(Int(kmh)) km/h: kein Alarm."
        }.joined(separator: "\n")
    }
}

struct StopPicker: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var position = MapCameraPosition.userLocation(fallback: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 50, longitude: 11), span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8))))
    @State private var visible: MKCoordinateRegion?
    @State private var point: CLLocationCoordinate2D?
    @State private var name = ""
    @State private var route = ""
    @State private var radius = 300.0
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var problem: String?

    var body: some View {
        Screen(title: "Haltestelle") {
            HStack { Field("Name der Haltestelle und Ort", text: $query).onSubmit(search); Button("Suchen", action: search).buttonStyle(SmallButtonStyle()).disabled(query.isEmpty) }
            ForEach(Array(results.prefix(5).enumerated()), id: \.offset) { _, r in
                Button { take(r.placemark.coordinate, r.name ?? ""); results = [] } label: { Label("\(r.name ?? "Ort"), \(r.placemark.locality ?? "")", systemImage: "mappin") }.font(MosFont.of(16)).frame(minHeight: 44)
            }
            MapReader { proxy in
                Map(position: $position) {
                    UserAnnotation()
                    if let point {
                        Marker(name.isEmpty ? "Haltestelle" : name, systemImage: "bus.fill", coordinate: point).tint(MosColor.mint)
                        MapCircle(center: point, radius: radius).foregroundStyle(MosColor.mint.opacity(0.2))
                    }
                }
                .mapStyle(.standard(pointsOfInterest: .including([.publicTransport])))
                .mapControls { MapUserLocationButton(); MapCompass() }
                .onMapCameraChange { visible = $0.region }
                .onTapGesture { p in if let c = proxy.convert(p, from: .local) { point = c } }
                .frame(height: 360).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            Text(point == nil ? "Tippe auf die Karte, um die Haltestelle zu setzen." : "Position gesetzt.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            if suite.locator.point != nil { Button("Meine Position nehmen") { if let p = suite.locator.point { take(.init(latitude: p.lat, longitude: p.lon), name) } }.buttonStyle(SmallButtonStyle()) }
            if let problem { ErrorNote(text: problem) }
            Field("Name", text: $name).accessibilityIdentifier("title")
            Field("Route, zum Beispiel Schulweg (freiwillig)", text: $route)
            Text("Alarm etwa \(Show.int(radius)) Meter vorher").font(MosFont.of(16))
            Slider(value: $radius, in: 100...1500, step: 50).accessibilityLabel("Alarmradius")
            Button("Speichern") {
                guard let point else { return }
                let i = Item(.stop, title: name.isEmpty ? "Haltestelle" : name)
                i.number = radius; i["lat"] = "\(point.latitude)"; i["lon"] = "\(point.longitude)"; i["route"] = route
                context.add(i); dismiss()
            }.buttonStyle(BigButtonStyle(filled: true)).disabled(point == nil)
            Button("Abbrechen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear { suite.locator.start("picker") }
        .onDisappear { suite.locator.stop("picker") }
    }
    private func take(_ c: CLLocationCoordinate2D, _ n: String) { point = c; name = n; position = .region(MKCoordinateRegion(center: c, latitudinalMeters: 1200, longitudinalMeters: 1200)) }
    private func search() {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = query
        if let visible { r.region = visible }
        problem = nil
        Task {
            do { results = try await MKLocalSearch(request: r).start().mapItems; if results.isEmpty { problem = "Nichts gefunden. Tippe die Haltestelle direkt auf der Karte an." } }
            catch { problem = "Die Suche braucht Internet. Du kannst die Stelle auf der Karte antippen." }
        }
    }
}

// MARK: maps

struct MapsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "place" }, sort: \Item.created, order: .reverse) private var places: [Item]
    @Query(filter: #Predicate<Activity> { $0.kind == "track" }, sort: \Activity.start, order: .reverse) private var tracks: [Activity]
    @State private var online = false
    @State private var edit: Item?
    @State private var shown: Activity?
    @State private var points: [GeoPoint] = []
    @State private var pick = false
    @State private var message: String?
    @State private var drawing = false
    @State private var route: [GeoPoint] = []

    var body: some View {
        Screen(title: "Karte") {
            Picker("Karte", selection: $online) { Text("Offline").tag(false); Text("Weltweit, 3D").tag(true) }.pickerStyle(.segmented)
            if online { TerrainMap(points: drawing ? route : points, places: places) { press($0, $1) } } else {
                CreditedMap(track: (drawing ? route : points).map { TrackPoint(t: $0.time, lat: $0.lat, lon: $0.lon, speed: max($0.speed, 0), alt: $0.alt ?? 0, edgeLeft: 0, edgeRight: 0, g: 0) }, fit: !drawing && !points.isEmpty, colour: .speed,
                            pins: places.compactMap(pin) , onPress: { press($0, $1) })
                    .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                Hint("Offline sind die SkiWelt immer und ganz Österreich nach dem Download dabei, mit Höhenlinien und Gelände. Für andere Gebiete nimm die weltweite Karte von Apple, die braucht Internet.")
            }
            if drawing {
                Card {
                    Text("Route zeichnen").font(MosFont.of(17, .semibold))
                    Text("Halte die Karte gedrückt, um Punkte zu setzen. \(route.count) Punkte, \(Show.metres(length(route))) Luftlinie.").font(MosFont.of(15))
                    HStack {
                        Button("Speichern") { save(route, "Geplante Route"); drawing = false; route = [] }.buttonStyle(SmallButtonStyle(filled: true)).disabled(route.count < 2)
                        Button("Letzten Punkt weg") { _ = route.popLast() }.buttonStyle(SmallButtonStyle()).disabled(route.isEmpty)
                        Button("Abbrechen") { drawing = false; route = [] }.buttonStyle(SmallButtonStyle())
                    }
                }
            } else {
                Hint("Halte die Karte gedrückt, um einen Ort zu speichern.")
                HStack {
                    Button { pick = true } label: { Label("GPX importieren", systemImage: "square.and.arrow.down") }.buttonStyle(SmallButtonStyle())
                    Button { drawing = true; points = []; shown = nil } label: { Label("Route zeichnen", systemImage: "scribble") }.buttonStyle(SmallButtonStyle())
                }
            }
            if let message { Text(message).font(MosFont.of(15)) }
            if !points.isEmpty { ElevationProfile(points: ActivityDetail.profile(points), axis: "Meter"); Button("Strecke ausblenden") { points = []; shown = nil }.buttonStyle(SmallButtonStyle()) }
            package
            if !tracks.isEmpty {
                SectionTitle("Strecken")
                ForEach(tracks.prefix(20)) { a in
                    Card { Row(icon: "map", title: a.title, detail: Show.date(a.start), tint: Module.explore.tint) { Button(shown === a ? "Sichtbar" : "Zeigen") { shown = a; points = Files.track(a.track) }.buttonStyle(SmallButtonStyle()) } }
                }
            }
            if !places.isEmpty {
                SectionTitle("Orte")
                ForEach(places) { p in ItemRow(item: p, form: .place) { edit = p } }
                ExportButton("Orte als GPX") {
                    let u = Files.temporary("Orte.gpx")
                    try GPXFile(name: "Orte", waypoints: places.compactMap { i in Double(i["lat"]).flatMap { a in Double(i["lon"]).map { GPXFile.Waypoint(name: i.title, lat: a, lon: $0) } } }).data().write(to: u, options: .atomic)
                    return u
                }
            }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .place) }
        .fileImporter(isPresented: $pick, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { r in
            guard let u = try? r.get(), let d = try? ImportFile.data(u, limit: 50_000_000), let g = GPXFile.parse(d) else { message = "Das ist keine lesbare GPX-Datei."; return }
            for w in g.waypoints { let i = Item(.place, title: w.name.isEmpty ? "Wegpunkt" : w.name); i["lat"] = "\(w.lat)"; i["lon"] = "\(w.lon)"; context.insert(i) }
            if g.points.count > 1 { points = g.points; save(g.points, g.name.isEmpty ? u.deletingPathExtension().lastPathComponent : g.name) }
            try? context.save()
            message = "\(g.points.count) Punkte und \(g.waypoints.count) Orte übernommen."
        }
    }

    @ViewBuilder private var package: some View {
        Card {
            Text("Kartenpakete").font(MosFont.of(18, .semibold))
            Row(icon: "checkmark.circle.fill", title: "SkiWelt", detail: "Im Programm enthalten, offline", tint: MosColor.mint)
            switch model.maps.state {
            case .idle:
                Row(icon: "arrow.down.circle", title: "Österreich", detail: "Nicht geladen. Download nur im WLAN.", tint: Module.explore.tint)
                Button("Österreich laden") { model.maps.start() }.buttonStyle(SmallButtonStyle(filled: true))
            case .loading(let p, let mb):
                ProgressView(value: p) { Text("Österreich wird geladen, \(Show.int(mb)) MB").font(MosFont.of(15)) }
            case .done:
                Row(icon: "checkmark.circle.fill", title: "Österreich", detail: "Offline verfügbar, \(Show.int(model.maps.sizeOnDisk)) MB", tint: MosColor.mint)
                Button("Paket löschen", role: .destructive) { model.maps.delete() }.buttonStyle(SmallButtonStyle())
            case .failed(let e):
                ErrorNote(text: e)
                Button("Erneut versuchen") { model.maps.start() }.buttonStyle(SmallButtonStyle())
            }
            Text("Freier Speicher: \(ByteCountFormatter.string(fromByteCount: Files.free, countStyle: .file))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
    }
    private func pin(_ i: Item) -> MosMap.MapPin? {
        guard let a = Double(i["lat"]), let o = Double(i["lon"]) else { return nil }
        return MosMap.MapPin(id: i.id.uuidString, title: i.title, lat: a, lon: o)
    }
    private func press(_ lat: Double, _ lon: Double) {
        if drawing { route.append(GeoPoint(lat: lat, lon: lon, alt: nil, time: 0, speed: -1, accuracy: 0, course: -1)); return }
        let i = Item(.place, title: "")
        i["lat"] = String(format: "%.6f", lat); i["lon"] = String(format: "%.6f", lon)
        edit = i
    }
    private func length(_ p: [GeoPoint]) -> Double { zip(p, p.dropFirst()).map { GeoMath.distance($0, $1) }.reduce(0, +) }
    private func save(_ p: [GeoPoint], _ title: String) {
        let t = (p.last?.time ?? 0) - (p.first?.time ?? 0)
        let a = Activity(kind: "track", title: title, start: (p.first?.time).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } ?? Date(), duration: max(t, 0), distance: length(p))
        a.track = Files.saveTrack(p)
        context.add(a)
    }
}

/// Apple map with real terrain and a flight along the track.
struct TerrainMap: View {
    var points: [GeoPoint]
    var places: [Item]
    var onPress: (Double, Double) -> Void
    @State private var position = MapCameraPosition.automatic
    @State private var place = 0.0
    @State private var flying: Task<Void, Never>?

    var body: some View {
        let step = max(points.count / 1500, 1)
        let line = stride(from: 0, to: points.count, by: step).map { CLLocationCoordinate2D(latitude: points[$0].lat, longitude: points[$0].lon) }
        MapReader { proxy in
            Map(position: $position) {
                UserAnnotation()
                if line.count > 1 { MapPolyline(coordinates: line).stroke(MosColor.mint, lineWidth: 5) }
                ForEach(places) { p in if let a = Double(p["lat"]), let o = Double(p["lon"]) { Marker(p.title, coordinate: .init(latitude: a, longitude: o)).tint(MosColor.violet) } }
            }
            .mapStyle(.hybrid(elevation: .realistic))
            .mapControls { MapUserLocationButton(); MapCompass(); MapPitchToggle(); MapScaleView() }
            .gesture(LongPressGesture(minimumDuration: 0.5).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local)).onEnded { v in
                if case .second(true, let d?) = v, let c = proxy.convert(d.location, from: .local) { onPress(c.latitude, c.longitude) }
            })
            .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        if line.count > 5 {
            HStack {
                Button(flying == nil ? "Strecke abfliegen" : "Stopp") { flying == nil ? fly(line) : stop() }.buttonStyle(SmallButtonStyle(filled: true))
                Slider(value: $place, in: 0...1) { editing in if editing { stop() }; look(line) }.accessibilityLabel("Position auf der Strecke")
            }
            .onDisappear(perform: stop)
        }
    }
    private func stop() { flying?.cancel(); flying = nil }
    private func look(_ l: [CLLocationCoordinate2D]) {
        let n = min(Int(place * Double(l.count - 1)), l.count - 2), ahead = l[min(n + 5, l.count - 1)]
        position = .camera(MapCamera(centerCoordinate: l[n], distance: 900, heading: GeoMath.bearing(l[n].latitude, l[n].longitude, ahead.latitude, ahead.longitude), pitch: 65))
    }
    private func fly(_ l: [CLLocationCoordinate2D]) {
        if place >= 1 { place = 0 }
        flying = Task {
            while place < 1, !Task.isCancelled {
                withAnimation(.linear(duration: 0.5)) { look(l) }
                try? await Task.sleep(for: .seconds(0.5))
                place = min(place + 1.0 / 80, 1)
            }
            flying = nil
        }
    }
}

// MARK: navigation

struct CompassView: View {
    @Environment(Suite.self) private var suite
    @Query(filter: #Predicate<Item> { $0.kind == "place" }, sort: \Item.title) private var places: [Item]
    @Query(filter: #Predicate<Activity> { $0.kind == "track" }, sort: \Activity.start, order: .reverse) private var tracks: [Activity]
    @State private var target: Item?
    @State private var back: [GeoPoint] = []
    private var t: Tracker { suite.tracker }

    var body: some View {
        let p = suite.locator.point, h = suite.locator.heading
        let north = h.map { $0.trueHeading >= 0 ? $0.trueHeading : $0.magneticHeading }
        let goal = goalPoint(p)
        Screen(title: "Navigation") {
            if suite.locator.denied { ErrorNote(text: "Ohne Standort gibt es keine Navigation.", settings: true) }
            Card {
                ZStack {
                    Circle().stroke(MosColor.elevated, lineWidth: 3)
                    ForEach(["N", "O", "S", "W"].indices, id: \.self) { i in
                        Text(["N", "O", "S", "W"][i]).font(MosFont.of(20, .bold)).foregroundStyle(i == 0 ? MosColor.warning : MosColor.text).rotationEffect(.degrees((north ?? 0) - Double(i) * 90)).offset(y: -105).rotationEffect(.degrees(Double(i) * 90 - (north ?? 0)))
                    }
                    if let p, let goal { Image(systemName: "location.north.fill").font(.system(size: 80)).foregroundStyle(MosColor.mint).rotationEffect(.degrees(GeoMath.bearing(p.lat, p.lon, goal.lat, goal.lon) - (north ?? 0))) } else { Text(north.map { "\(Show.int($0))°" } ?? "–").font(MosFont.number(44)) }
                }
                .frame(height: 250).frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore).accessibilityLabel(north.map { "Blickrichtung \(Show.int($0)) Grad" } ?? "Kein Kompass verfügbar")
                if let p, let goal { Text(Show.metres(GeoMath.distance(p.lat, p.lon, goal.lat, goal.lon))).font(MosFont.number(40)).frame(maxWidth: .infinity) }
                if let h, h.headingAccuracy < 0 || h.headingAccuracy > 25 { Hint("Der Kompass ist ungenau. Bewege das iPhone in einer Acht und halte Abstand zu Metall.") }
                if north == nil { Hint("Auf diesem Gerät liefert der Kompass gerade keine Werte.") }
            }
            Card {
                StatGrid(stats: [Stat("Breite", p.map { String(format: "%.5f", $0.lat) } ?? "–"), Stat("Länge", p.map { String(format: "%.5f", $0.lon) } ?? "–"), Stat("Höhe", p?.alt.map { "\(Show.int($0)) m" } ?? "–"), Stat("Genauigkeit", p.map { "±\(Show.int($0.accuracy)) m" } ?? "–")], size: 18)
                if let p { Button("Koordinaten kopieren") { UIPasteboard.general.string = String(format: "%.6f, %.6f", p.lat, p.lon) }.buttonStyle(SmallButtonStyle()) }
            }
            Picker("Ziel", selection: $target) { Text("Kein Ziel").tag(Item?.none); ForEach(places) { Text($0.title).tag(Optional($0)) } }.onChange(of: target?.id) { _, n in if n != nil { back = [] } }
            if places.isEmpty { Hint("Orte legst du in der Karte an.") }
            if t.active && t.mode == .track {
                Card {
                    StatGrid(stats: [Stat("Strecke", Show.metres(t.stats.distance)), Stat("Zeit", Show.time(t.elapsed)), Stat("Aufstieg", "\(Show.int(t.stats.ascent)) m")], size: 24)
                    HStack { Button("Rückweg zeigen") { back = t.points; target = nil }.buttonStyle(SmallButtonStyle(filled: true)); Button("Beenden") { t.stop() }.buttonStyle(SmallButtonStyle()) }
                }
                LineMap(points: t.points, follow: true)
            } else { Button("Strecke aufzeichnen") { t.start(.track) }.buttonStyle(BigButtonStyle(filled: true)).disabled(t.active) }
            if !back.isEmpty { Button("Rückweg beenden") { back = [] }.buttonStyle(SmallButtonStyle()) }
            if let l = tracks.first(where: { $0.track != nil }), back.isEmpty { Button("Rückweg auf: \(l.title)") { back = Files.track(l.track); target = nil }.buttonStyle(SmallButtonStyle()) }
            Hint("Für Touren im Gebirge reicht ein Handy nicht. Nimm Karte, Wetterbericht und einen geladenen Akku mit.")
        }
        .onAppear { suite.locator.start("compass") }
        .onDisappear { suite.locator.stop("compass") }
    }
    /// Way back along the own track: the point about 40 m further towards the start.
    private func goalPoint(_ p: GeoPoint?) -> (lat: Double, lon: Double)? {
        if let target, let a = Double(target["lat"]), let o = Double(target["lon"]) { return (a, o) }
        guard let p, !back.isEmpty, var i = back.indices.min(by: { GeoMath.distance(back[$0], p) < GeoMath.distance(back[$1], p) }) else { return nil }
        while i > 0, GeoMath.distance(back[i], p) < 40 { i -= 1 }
        return (back[i].lat, back[i].lon)
    }
}

// MARK: aircraft

struct FlightsView: View {
    @Environment(\.modelContext) private var context
    @Environment(Suite.self) private var suite
    @Query(filter: #Predicate<Item> { $0.kind == "flight" }, sort: \Item.created, order: .reverse) private var favorites: [Item]
    @State private var position = MapCameraPosition.userLocation(fallback: .region(MKCoordinateRegion(center: .init(latitude: 50.03, longitude: 8.55), span: .init(latitudeDelta: 2, longitudeDelta: 2))))
    @State private var region: MKCoordinateRegion?
    @State private var planes: [Aircraft] = []
    @State private var time: Date?
    @State private var stale = false
    @State private var problem: String?
    @State private var selected: String?
    @State private var follow = false
    @State private var busy = false

    var body: some View {
        let plane = planes.first { $0.id == selected }
        Screen(title: "Flugzeugradar") {
            Map(position: $position, selection: $selected) {
                UserAnnotation()
                ForEach(planes) { p in
                    Annotation(p.callsign.isEmpty ? p.id : p.callsign, coordinate: .init(latitude: p.lat, longitude: p.lon)) {
                        Image(systemName: "airplane").font(.system(size: p.id == selected ? 26 : 18, weight: .bold)).rotationEffect(.degrees((p.track ?? 90) - 90)).foregroundStyle(p.onGround ? MosColor.secondary : p.id == selected ? MosColor.warning : MosColor.mint).shadow(radius: 2)
                    }.tag(p.id)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .including([.airport])))
            .onMapCameraChange(frequency: .onEnd) { region = $0.region }
            .frame(height: 420).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            HStack {
                Button(busy ? "Lädt" : "Hier laden") { Task { await load() } }.buttonStyle(SmallButtonStyle(filled: true)).disabled(busy)
                Text(time.map { "\(planes.count) Flugzeuge, Stand \($0.formatted(date: .omitted, time: .standard))\(stale ? ", veraltet" : "")" } ?? "Noch nichts geladen").font(MosFont.of(14)).foregroundStyle(stale ? MosColor.warning : MosColor.secondary)
            }
            if let problem { ErrorNote(text: problem) }
            if let p = plane {
                Card {
                    Text(p.callsign.isEmpty ? "Ohne Rufzeichen" : p.callsign).font(MosFont.of(24, .bold))
                    StatGrid(stats: [Stat("Höhe", p.altitude.map { "\(Show.int($0)) m" } ?? "–"), Stat("Tempo", p.speed.map(Show.speed) ?? "–"), Stat("Kurs", p.track.map { "\(Show.int($0))°" } ?? "–"), Stat("Status", p.onGround ? "Am Boden" : "In der Luft"), Stat("Land", p.country.isEmpty ? "–" : p.country), Stat("Gesehen", p.seen.formatted(date: .omitted, time: .standard))], size: 17)
                    Toggle("Verfolgen, alle 20 Sekunden", isOn: $follow).font(MosFont.of(16))
                    Button(favorites.contains { $0["id"] == p.id } ? "Gemerkt" : "Merken") { let i = Item(.flight, title: p.callsign.isEmpty ? p.id : p.callsign); i["id"] = p.id; context.add(i) }.buttonStyle(SmallButtonStyle()).disabled(favorites.contains { $0["id"] == p.id })
                    Hint("Das Rufzeichen ähnelt oft der Flugnummer, ist aber nicht immer gleich. Start, Ziel und Ankunftszeit liefert die freie Quelle nicht.")
                }
            }
            if !favorites.isEmpty {
                SectionTitle("Gemerkt")
                ForEach(favorites) { f in
                    HStack {
                        Button { Task { await find(f["id"]) } } label: { Label(f.title, systemImage: "airplane") }.buttonStyle(SmallButtonStyle())
                        Button { context.delete(f); try? context.save() } label: { Image(systemName: "trash").frame(width: 44, height: 44) }.accessibilityLabel("Entfernen")
                    }
                }
            }
            Hint("Daten: The OpenSky Network, opensky-network.org. Freiwillige empfangen die Signale, deshalb fehlen Flugzeuge, vor allem tief und in abgelegenen Gebieten. Ohne Konto sind die Abrufe pro Tag begrenzt.")
        }
        .task(id: follow) {
            while follow, let id = selected, !Task.isCancelled { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { await find(id) } }
        }
        .onAppear { suite.locator.start("flights") }
        .onDisappear { suite.locator.stop("flights"); follow = false }
    }
    private func load() async {
        guard let r = region else { return }
        // a smaller area costs fewer credits of the free quota
        let a = min(r.span.latitudeDelta, 5) / 2, b = min(r.span.longitudeDelta, 5) / 2
        func n(_ v: Double) -> String { String(format: "%.2f", v) }
        await get("lamin=\(n(r.center.latitude - a))&lomin=\(n(r.center.longitude - b))&lamax=\(n(r.center.latitude + a))&lomax=\(n(r.center.longitude + b))", merge: false)
    }
    private func find(_ id: String) async {
        await get("icao24=\(id)", merge: true)
        if let p = planes.first(where: { $0.id == id }) { selected = id; withAnimation { position = .region(.init(center: .init(latitude: p.lat, longitude: p.lon), span: region?.span ?? .init(latitudeDelta: 1, longitudeDelta: 1))) } } else if problem == nil { problem = "Dieses Flugzeug sendet gerade keine Position." }
    }
    private func get(_ q: String, merge: Bool) async {
        guard let u = URL(string: "https://opensky-network.org/api/states/all?" + q) else { return }
        busy = true; defer { busy = false }
        do {
            let l = try await Net.shared.get(u, cache: "opensky-" + q, maxAge: 12)
            guard let r = FlightParser.openSky(l.data) else { problem = "Die Antwort war nicht lesbar."; return }
            planes = merge ? planes.filter { p in !r.aircraft.contains { $0.id == p.id } } + r.aircraft : r.aircraft
            time = r.time; stale = l.stale; problem = l.problem
        } catch { problem = error.localizedDescription; stale = time != nil }
    }
}
