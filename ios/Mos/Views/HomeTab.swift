import MosCoachCore
import MosFusion
import MosStore
import PhotosUI
import SwiftData
import SwiftUI

struct HomeTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    let runs: [Run]
    let index: SeasonIndex
    @Binding var path: [Route]
    @State private var year = SeasonIndex.year(of: Date())
    @State private var history = false

    private struct Day: Identifiable { let id: Date; let runs: [Run] }
    private struct Month: Identifiable { let id: Date; let days: [Day] }

    private var season: [Run] { runs.filter { SeasonIndex.year(of: $0.shownStart) == year } }
    private var neighbours: (earlier: Int?, later: Int?) {
        SeasonCalendar.neighbours(of: year, seasonsWithRuns: runs.map { SeasonIndex.year(of: $0.shownStart) }, current: SeasonIndex.year(of: Date()))
    }
    private var earlier: Int? { neighbours.earlier }
    private var later: Int? { neighbours.later }

    private var months: [Month] {
        let calendar = Calendar.ski
        let days = Dictionary(grouping: season) { calendar.startOfDay(for: $0.shownStart) }
            .map { Day(id: $0.key, runs: $0.value.sorted { $0.start < $1.start }) }
        return Dictionary(grouping: days) { calendar.dateInterval(of: .month, for: $0.id)?.start ?? $0.id }
            .map { Month(id: $0.key, days: $0.value.sorted { $0.id > $1.id }) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                // the season stays at the top while everything else scrolls away
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    header
                    Section {
                        VStack(spacing: 15) {
                            hero
                            if model.usesPhone { PhoneComparison(runs: season) }
                            if season.isEmpty { empty }
                            ForEach(months) { month in card(month) }
                            if !season.isEmpty {
                                NavigationLink(value: Route.recap(year)) { RowLabel(title: "Season recap", symbol: "chart.xyaxis.line").instrumentCard(39) }
                            }
                        }
                    } header: { seasonBar }
                }
                .padding(.horizontal, 15).padding(.bottom, 20)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
        }
        .environment(\.pushRoute) { path.append($0) }
        .sheet(isPresented: $history) { HomeView() }
        #if DEBUG
        .onAppear { if UserDefaults.standard.string(forKey: "review") == "44" { year = SeasonIndex.year(of: Date()) - 1 } }
        #endif
    }

    private var header: some View {
        HStack(spacing: 14) {
            NavigationLink(value: Route.profile) {
                HStack(spacing: 14) {
                    RiderPortrait(size: 58).overlay(alignment: .bottomTrailing) {
                        if !model.usesPhone { Text(index.best.map { String($0.iq) } ?? "--").font(MosFont.of(12, .medium)).monospacedDigit().foregroundStyle(GradientText.color(contrast))
                            .frame(width: 37, height: 37)
                            .background(LinearGradient(colors: [Color(hex: 0x7F8BE8), MosColor.glacier], startPoint: .top, endPoint: .bottom), in: Circle())
                            .overlay(Circle().stroke(MosColor.background, lineWidth: 1.5)).offset(x: 11, y: 3) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.riderName).font(MosFont.of(20, .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        Caps(model.usesPhone ? "iPhone" : index.best.map { "Best in \($0.discipline.rawValue)" } ?? "No score yet", size: 12)
                    }.padding(.leading, 8)
                }
            }.accessibilityHint("Opens your profile")
            Spacer(minLength: 0)
            Button { history = true } label: { Image(systemName: "chart.bar").font(.system(size: 19)).frame(width: 44, height: 44) }
                .accessibilityLabel("Score history")
        }.padding(.top, 8)
    }

    private var seasonBar: some View {
        ZStack {
            Caps(SeasonIndex.name(year), size: 12, color: MosColor.text)
            HStack {
                if let earlier { arrow("chevron.left", "Earlier season") { year = earlier } }
                Spacer()
                if let later { arrow("chevron.right", "Later season") { year = later } }
            }
        }.frame(minHeight: 48).background { MosColor.background.padding(.horizontal, -15) }
    }
    private func arrow(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(duration: 0.35)) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44)
        }.accessibilityLabel(label)
    }

    private var hero: some View {
        let best = index.entries(year).bestLikeNewest(\.segment)
        let counted = season.counted
        let days = Set(counted.map { Calendar.current.startOfDay(for: $0.shownStart) }).count
        let banner = HStack(spacing: 12) {
            ScoreTile(score: best?.segment.iq, label: "Segment")
            VStack(alignment: .leading, spacing: 4) {
                Caps("Season best", size: 13, color: GradientText.color(contrast))
                Caps(best.map { $0.segment.discipline.rawValue + " segment" } ?? "No scored segment yet", size: 10, color: GradientText.color(contrast))
            }
            Spacer()
            Image(systemName: "figure.skiing.downhill").font(.system(size: 62, weight: .ultraLight)).foregroundStyle(.white.opacity(0.35))
                .padding(.trailing, 10).accessibilityHidden(true)
        }.contentShape(Rectangle())
        return VStack(alignment: .leading, spacing: 14) {
            if model.usesPhone {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Caps("Season · all recordings", size: 12, color: GradientText.color(contrast))
                        Text(Show.distance(counted.reduce(0.0) { $0 + $1.distance })).font(MosFont.of(34, .medium)).foregroundStyle(GradientText.color(contrast))
                    }
                    Spacer()
                    Image(systemName: "figure.skiing.downhill").font(.system(size: 48, weight: .light)).foregroundStyle(.white)
                }.padding(.horizontal, 10)
            } else if let best { NavigationLink(value: best.route) { banner }.accessibilityHint("Opens the segment") } else { banner }
            HStack {
                StatLink(title: "Days", value: counted.isEmpty ? "--" : String(days), route: .season(year, .runs), strong: true)
                StatLink(title: "Turns", value: Show.turns(counted.reduce(0) { $0 + $1.turnCount }), route: .season(year, .turns), strong: true)
                StatLink(title: "Vert", value: Show.height(counted.reduce(0.0) { $0 + $1.descent }), route: .season(year, .vertical), strong: true)
                StatLink(title: "Top speed", value: Show.topSpeed(counted.map(\.topSpeed).max() ?? 0), route: .season(year, .speed), strong: true)
            }.padding(.horizontal, 10)
        }
        .padding(12).frame(minHeight: 156)
        .background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 39, style: .continuous))
    }

    private func card(_ month: Month) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Caps(month.id.formatted(.dateTime.month(.wide).locale(Locale(identifier: "en_US"))), size: 12).padding(.horizontal, 24).padding(.vertical, 22)
            ForEach(month.days) { day in
                NavigationLink(value: Route.day(day.id)) { row(day) }
                if day.id != month.days.last?.id { Rectangle().fill(MosColor.line).frame(height: 1).padding(.leading, 84).padding(.trailing, 22) }
            }
        }.padding(.bottom, 10).instrumentCard(39)
    }

    private func row(_ day: Day) -> some View {
        HStack(spacing: 16) {
            DayRoute(runs: day.runs).frame(width: 45, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Caps(Show.shortDay(day.id), size: 11)
                Text(day.runs.counted.isEmpty ? day.runs.countText : "\(day.runs.countText) · \(Show.height(day.runs.counted.reduce(0.0) { $0 + $1.descent }))")
                    .font(MosFont.of(15, .medium)).lineLimit(2).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            ScoreText(score: index.best(on: day.id), size: 19, label: "Segment")
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
        }
        .padding(.horizontal, 23).frame(minHeight: 75).contentShape(Rectangle())
    }

    private var empty: some View {
        VStack(spacing: 13) {
            Image(systemName: "figure.skiing.downhill").font(.system(size: 36, weight: .light)).foregroundStyle(MosColor.teal)
            Text(runs.isEmpty ? "Start skiing to see your days here." : "No runs in this season.").font(MosFont.of(15, .medium))
            Text("With both boot sensors you also get your \(ScoreName.title).").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            OpenSkiButton().padding(.top, 6)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(28).instrumentCard(39)
    }
}

extension AppModel {
    /// Name typed by the rider. The stored default "Ich" is not a name.
    var riderName: String { userName.isEmpty || userName == "Ich" ? "My profile" : userName }
}

/// All runs of a day as one small route.
private struct DayRoute: View {
    let runs: [Run]
    @State private var lines = [[CGPoint]]()
    var body: some View {
        ZStack {
            if lines.isEmpty { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").foregroundStyle(MosColor.line) }
            Canvas { context, size in
                let all = lines.flatMap { $0 }
                guard all.count > 1 else { return }
                let xs = all.map(\.x), ys = all.map(\.y)
                let x0 = xs.min() ?? 0, x1 = xs.max() ?? 0, y0 = ys.min() ?? 0, y1 = ys.max() ?? 0
                let k = min((size.width - 4) / max(x1 - x0, 1e-7), (size.height - 4) / max(y1 - y0, 1e-7))
                for line in lines {
                    var path = Path()
                    path.addLines(line.map { CGPoint(x: size.width / 2 + ($0.x - (x0 + x1) / 2) * k, y: size.height / 2 - ($0.y - (y0 + y1) / 2) * k) })
                    context.stroke(path, with: .color(MosColor.teal), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .task(id: runs.map(\.persistentModelID)) {
            var result = [[CGPoint]]()
            var origin: TrackPoint?
            for run in runs {
                let track = RunAnalysis.of(run).track.filter { $0.lat.isFinite && $0.lon.isFinite && ($0.lat != 0 || $0.lon != 0) }
                guard let first = origin ?? track.first else { continue }
                origin = first
                let k = cos(first.lat * .pi / 180)
                result.append(stride(from: 0, to: track.count, by: max(1, track.count / 60)).map {
                    CGPoint(x: (track[$0].lon - first.lon) * k, y: track[$0].lat - first.lat)
                })
                await Task.yield()
            }
            lines = result
        }
        .accessibilityHidden(true)
    }
}

// MARK: Profile

struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("riderPhoto") private var data = Data()
    let runs: [Run]
    @State private var index = SeasonIndex()
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var camera = false
    @State private var naming = false
    @State private var rider = false
    @State private var problem = ""

    private var bests: [Discipline: Int] {
        Dictionary(uniqueKeysWithValues: DayBest.perStyle(index.entries.map(\.segment).comparable { $0 }.map { (style: $0.discipline, score: $0.iq, key: 0) }).map { ($0.style, $0.score) })
    }

    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Menu {
                    Button("Take picture", systemImage: "camera") {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true } else { problem = "No camera available on this device." }
                    }
                    Button("Choose existing", systemImage: "photo") { picking = true }
                    Button("Edit name", systemImage: "pencil") { naming = true }
                    if !data.isEmpty { Button("Remove picture", systemImage: "trash", role: .destructive) { data = Data(); photo = nil } }
                } label: {
                    RiderPortrait(size: 94).overlay(alignment: .topTrailing) {
                        Image(systemName: "pencil").font(.system(size: 12)).frame(width: 30, height: 30).background(MosColor.card, in: Circle())
                    }
                }.accessibilityLabel("Change picture or name")
                VStack(spacing: 5) {
                    Text(model.riderName).font(MosFont.of(18, .medium))
                    Caps("\(runs.counted.count) runs in total", size: 11)
                }
                // one card: the gradient lies on the upper edge of the net
                VStack(spacing: 0) {
                    bestEver
                    VStack(spacing: 14) {
                        Radar(best: bests)
                        Text("Best segment score per style, all seasons").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    }.frame(maxWidth: .infinity).padding(.top, 16).padding(.bottom, 22)
                }.instrumentCard()
                skills
                Button { rider = true } label: {
                    HStack { Label("Trophies, records and rider data", systemImage: "medal"); Spacer(); Image(systemName: "chevron.right") }
                        .padding(.horizontal, 22).frame(minHeight: 64).instrumentCard()
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle("")
        .task(id: runs.map { "\($0.persistentModelID.hashValue) \($0.summary.countsInTotals)" }) {
            let all = await SeasonIndex.load(runs.reversed())
            if !Task.isCancelled { index.entries = all }
        }
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .task(id: photo) {
            guard let photo else { return }
            let bytes = try? await photo.loadTransferable(type: Data.self)
            // another choice, the camera or "remove" came meanwhile: this answer is old
            guard !Task.isCancelled, self.photo == photo else { return }
            if let bytes, let image = UIImage(data: bytes) { save(image) }
            else if !Task.isCancelled { problem = "The picture could not be loaded." }
        }
        .fullScreenCover(isPresented: $camera) {
            PortraitCamera { image in if let image { photo = nil; save(image) }; camera = false }.ignoresSafeArea()
        }
        .sheet(isPresented: $rider) { RiderWall(runs: runs) }
        .alert("Your name", isPresented: $naming) {
            TextField("Name", text: Binding(get: { model.userName == "Ich" ? "" : model.userName }, set: { model.userName = $0 }))
            Button("Done") {}
        }
        .alert(problem, isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) { Button("OK") {} }
    }

    @ViewBuilder private var bestEver: some View {
        if let top = index.top { NavigationLink(value: top.route) { bestCard }.accessibilityHint("Opens the segment") } else { bestCard }
    }
    private var bestCard: some View {
        HStack {
            ScoreTile(score: index.best?.iq, label: "Segment")
            Spacer()
            VStack(spacing: 11) {
                Caps("Best ever", size: 13, color: GradientText.color(contrast))
                if let best = index.best { DisciplineChip(discipline: best.discipline) }
            }.padding(.trailing, 4)
        }
        .padding(.horizontal, 18).frame(minHeight: 117).background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
    }

    private var skills: some View {
        VStack(alignment: .leading, spacing: 4) {
            Caps("Segment score by style", size: 12, color: MosColor.text)
            ForEach(Discipline.allCases, id: \.self) { d in
                NavigationLink(value: Route.style(d)) {
                    HStack(spacing: 12) {
                        DisciplineIcon(discipline: d)
                        Text(d.rawValue).font(MosFont.of(14)).frame(width: 88, alignment: .leading)
                        GeometryReader { geo in
                            // an empty bar would look like 0
                            if let best = bests[d] {
                                Capsule().fill(MosColor.tile)
                                Capsule().fill(MosColor.teal).frame(width: geo.size.width * CGFloat(min(160, best)) / 160)
                            }
                        }.frame(height: 7)
                        Text(bests[d].map(String.init) ?? "--").font(MosFont.of(15, .medium)).monospacedDigit().frame(width: 34, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityElement(children: .combine).accessibilityHint("Opens all segments in this style")
            }
        }.padding(22).instrumentCard(37)
    }

    private func save(_ image: UIImage) {
        if let small = image.preparingThumbnail(of: CGSize(width: 400, height: 400)), let bytes = small.jpegData(compressionQuality: 0.85) { data = bytes }
    }
}

/// Five styles around a circle that ends at 200 points, best score of each. A style without a score stays in the middle and shows "--".
struct Radar: View {
    let best: [Discipline: Int]
    private let order: [Discipline] = [.short, .moguls, .powder, .parallel, .carving]
    private func at(_ i: Int, _ r: CGFloat, _ c: CGPoint) -> CGPoint {
        let a = (Double(i) * 72 - 54) * .pi / 180
        return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }
    private static let limit = 200
    private func corner(_ i: Int, _ r: CGFloat, _ c: CGPoint) -> CGPoint? {
        best[order[i]].map { at(i, r * CGFloat(min(Self.limit, max(0, $0))) / CGFloat(Self.limit), c) }
    }
    /// Corners joined by edges that bend a little towards the middle. A style without a score has no corner: no area
    /// leads to it, so that it does not look like a measured 0.
    private func net(_ r: CGFloat, _ c: CGPoint) -> Path {
        let corners = order.indices.map { corner($0, r, c) }
        let whole = corners.allSatisfy { $0 != nil }
        var p = Path()
        for i in corners.indices {
            guard let a = corners[i], let b = corners[(i + 1) % corners.count] else { continue }
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if !whole { p.move(to: c); p.addLine(to: a) } else if i == 0 { p.move(to: a) }
            p.addQuadCurve(to: b, control: CGPoint(x: middle.x + (c.x - middle.x) * 0.16, y: middle.y + (c.y - middle.y) * 0.16))
            if !whole { p.closeSubpath() }
        }
        if whole { p.closeSubpath() }
        // a dot keeps a score visible whose neighbours are both unknown
        else { for case let dot? in corners { p.addEllipse(in: CGRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6)) } }
        return p
    }
    var body: some View {
        GeometryReader { geo in
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let r: CGFloat = 74.5
            ZStack {
                Circle().fill(MosColor.background).frame(width: r * 2, height: r * 2).position(c)
                Path { p in for i in 0..<5 { p.move(to: c); p.addLine(to: at(i, r, c)) } }.stroke(MosColor.card, lineWidth: 1.5)
                net(r, c).fill(RadialGradient(colors: [MosColor.mint, Color(hex: 0x86A2EC)], center: .center, startRadius: 2, endRadius: r))
                ForEach(order.indices, id: \.self) { i in
                    NavigationLink(value: Route.style(order[i])) {
                        // name above the number at the top, below it at the sides and at the bottom
                        let name = HStack(spacing: 5) { DisciplineIcon(discipline: order[i], size: 19); Caps(order[i].rawValue, size: 9.3) }
                        let number = Text(best[order[i]].map(String.init) ?? "--").font(MosFont.of(21, .medium)).monospacedDigit()
                        VStack(spacing: 4) {
                            if i == 0 || i == 4 { name; number } else { number; name }
                        }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .fixedSize().accessibilityElement(children: .combine).accessibilityHint("Opens all segments in this style")
                    .position(Self.label(i, r, c, geo.size.width))
                }
            }
        }.frame(height: 290)
    }
    /// The side labels keep to the edge of the card, so that they fit on the narrow screen.
    private static func label(_ i: Int, _ r: CGFloat, _ c: CGPoint, _ width: CGFloat) -> CGPoint {
        let side = min(width / 2 - 48, r + 50)
        switch i {
        case 0: return CGPoint(x: c.x + min(side, r), y: c.y - r - 14)
        case 1: return CGPoint(x: c.x + side, y: c.y + 32)
        case 2: return CGPoint(x: c.x, y: c.y + r + 30)
        case 3: return CGPoint(x: c.x - side, y: c.y + 32)
        default: return CGPoint(x: c.x - min(side, r), y: c.y - r - 14)
        }
    }
}

struct PortraitCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ view: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(_ finish: @escaping (UIImage?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}
