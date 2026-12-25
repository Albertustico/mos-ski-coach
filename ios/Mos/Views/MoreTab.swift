import AVFoundation
import MosBLE
import MosCoach
import MosCoachCore
import MosFusion
import MosMap
import MosStore
import SwiftUI

enum MorePage: Hashable { case settings, audio, voices, hardware, map, resorts, history, video, programs, chat, diagnostics, lesson, sources, skied, whatsNew }

struct MorePageView: View {
    let page: MorePage
    var openSki: () -> Void = {}
    var body: some View {
        switch page {
        case .settings: SettingsHub()
        case .audio: AudioPage()
        case .voices: VoicesPage()
        case .hardware: HardwarePage(done: openSki)
        case .map: MapPage()
        case .resorts: ResortsView()
        case .history: ActivityView().scoreCurtain(.page)
        case .video: AnalysisStudio().pageTitle("")
        case .programs: ProgramView().pageTitle("")
        case .chat: CoachView().pageTitle("")
        case .diagnostics: SettingsView().pageTitle("")
        case .lesson: LessonPage()
        case .skied: SkiedMapPage()
        case .whatsNew: WhatsNewPage()
        case .sources:
            Screen(title: "Map sources") {
                Card {
                    Text(MosMapView.fullAttribution)
                    Text("Fonts: Outfit and Noto Sans (OFL). Map engine: MapLibre Native (BSD).")
                }.font(MosFont.of(14))
            }.pageTitle("")
        }
    }
}

/// White group of rows that lead to other screens.
struct RowGroup<Content: View>: View {
    var title = ""
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !title.isEmpty { Caps(title).padding(.leading, 20) }
            VStack(spacing: 0) { content }.instrumentCard()
        }
    }
}

struct RowLabel: View {
    var title: String
    var symbol: String
    var value = ""
    var trailing = "chevron.right"
    var body: some View {
        HStack(spacing: 15) {
            Image(systemName: symbol).font(.system(size: 17)).frame(width: 24)
            Text(title).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            if !value.isEmpty { Text(value).font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            Image(systemName: trailing).font(.system(size: 13, weight: .semibold)).foregroundStyle(trailing == "checkmark" ? MosColor.iceBlue : MosColor.text)
        }.padding(.horizontal, 20).frame(minHeight: 60).contentShape(Rectangle())
    }
}

struct MoreTab: View {
    @Environment(AppModel.self) private var model
    let runs: [Run]
    /// Untyped, because the pages here lead on to runs and resorts. A path of `MorePage` alone would not take their links.
    @Binding var path: NavigationPath
    let openSki: () -> Void
    @State private var rider = false
    @AppStorage("whatsNewSeen") private var seen = 0

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 20) {
                    RowGroup {
                        link("Settings", "gearshape", .settings)
                        link("My sensors", "sensor", .hardware, SensorPair.status(model))
                        link("Audio coaching", "waveform", .audio)
                    }
                    RowGroup(title: "Skiing") {
                        link("All runs and records", "list.bullet", .history, runs.isEmpty ? "" : String(runs.counted.count))
                        link("Training and challenges", "medal", .programs)
                        Button { rider = true } label: { RowLabel(title: "Trophies and rider data", symbol: "trophy") }
                        link("Where you skied", "point.topleft.down.to.point.bottomright.curvepath", .skied)
                        link("Resorts and pistes", "mountain.2", .resorts)
                        link("Video studio", "video", .video)
                        link("Ask the coach", "bubble.left", .chat)
                    }
                    RowGroup(title: "Help") {
                        link("How \(ScoreName.title) works", "questionmark.circle", .lesson)
                        link("Map sources", "map", .sources)
                        link("What's new", "sparkles", .whatsNew, WhatsNew.unseen(since: seen) ? "New" : "")
                    }
                    VStack(spacing: 9) {
                        AltoMark().fill(.black).frame(width: 38, height: 36)
                        Text("Alto").font(MosFont.of(14, .medium))
                        Text("Private training aid. Values are estimates, not safety information.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    }.multilineTextAlignment(.center).padding(.top, 8)
                }
                .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.background)
            .pageTitle("More", root: true)
            .navigationDestination(for: MorePage.self) { MorePageView(page: $0, openSki: openSki) }
            .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
            .navigationDestination(for: ResortPage.self) { ResortScreen(page: $0) }
        }
        .environment(\.pushRoute) { path.append($0) }
        .sheet(isPresented: $rider) { RiderWall(runs: runs) }
    }
    private func link(_ title: String, _ symbol: String, _ page: MorePage, _ value: String = "") -> some View {
        NavigationLink(value: page) { RowLabel(title: title, symbol: symbol, value: value) }
    }
}

struct SettingsHub: View {
    @Environment(AppModel.self) private var model
    @State private var mapPicker = false
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RowGroup(title: "My equipment") {
                    NavigationLink(value: MorePage.hardware) { RowLabel(title: "Sensors or iPhone", symbol: "sensor", value: SensorPair.status(model)) }
                    NavigationLink(value: MorePage.diagnostics) { RowLabel(title: "Calibration and diagnostics", symbol: "gyroscope") }
                }
                RowGroup(title: "Feedback") {
                    NavigationLink(value: MorePage.audio) { RowLabel(title: "Audio coaching", symbol: "waveform") }
                    NavigationLink(value: MorePage.voices) { RowLabel(title: "Coach voices", symbol: "speaker.wave.2") }
                    FocusModeSwitch()
                }
                RowGroup(title: "Map") {
                    NavigationLink(value: MorePage.map) { RowLabel(title: "Map style and path colour", symbol: "map") }
                    Button { mapPicker = true } label: { RowLabel(title: "Import map files", symbol: "square.and.arrow.down") }
                        .disabled(model.active || model.importing)
                    if model.importing { ProgressView().padding() }
                    if !model.mapNotice.isEmpty { Text(model.mapNotice).font(MosFont.of(12)).padding([.horizontal, .bottom], 20) }
                }
                RowGroup(title: "Data") {
                    NavigationLink(value: MorePage.diagnostics) { RowLabel(title: "Export, Apple Health and all options", symbol: "square.and.arrow.up") }
                }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("Settings")
        .fileImporter(isPresented: $mapPicker, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.installMap(urls) }
        }
    }
}

/// Two boot sensors as a small drawing with their state.
struct SensorPair: View {
    var size: CGFloat = 1
    static func connected(_ model: AppModel) -> Int { model.sensors.values.filter { $0.connected }.count }
    static func status(_ model: AppModel) -> String { model.usesPhone ? "iPhone" : "\(connected(model)) of 2 connected" }
    var body: some View {
        HStack(spacing: 3 * size) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4 * size, style: .continuous).fill(MosColor.navy).frame(width: 11 * size, height: 21 * size)
                    .overlay(AltoMark().fill(.white).frame(width: 6 * size, height: 6 * size))
            }
        }.accessibilityHidden(true)
    }
}

struct HardwarePage: View {
    @Environment(AppModel.self) private var model
    var done: () -> Void
    @State private var phone = false
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Which hardware do you use?").font(MosFont.of(20, .medium)).padding(.vertical, 18)
                option(false, "Boot sensors", "Two M5StickC PLUS2, one on each boot. Full technique analysis.")
                option(true, "iPhone only", "Records route, speed, vertical and turns. No edge angles and no \(ScoreName.title).")
                if !phone { NavigationLink(value: MorePage.diagnostics) { RowLabel(title: "Check and calibrate sensors", symbol: "gyroscope", value: SensorPair.status(model)).instrumentCard() } }
                Button("SELECT") {
                    if model.prefer(phone: phone) { done() }
                }.buttonStyle(MainPillStyle()).disabled(model.active).opacity(model.active ? 0.4 : 1).padding(.top, 14)
                if model.active { Text("Stop the recording to change this.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("Equipment")
        .onAppear { phone = model.prefersPhone }
    }
    private func option(_ value: Bool, _ title: String, _ text: String) -> some View {
        Button { phone = value } label: {
            HStack(spacing: 18) {
                Group { if value { Image(systemName: "iphone").font(.system(size: 40, weight: .light)) } else { SensorPair(size: 2) } }.frame(width: 60)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(MosFont.of(16, .medium))
                    Text(text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if phone == value { Image(systemName: "checkmark").foregroundStyle(MosColor.iceBlue) }
            }
            .padding(20).frame(minHeight: 116).instrumentCard()
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(MosColor.iceBlue, lineWidth: phone == value ? 1.5 : 0))
        }.accessibilityAddTraits(phone == value ? .isSelected : [])
    }
}

struct AudioPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RowGroup(title: "What you hear") {
                    choice("Off", "speaker.slash", model.muted || model.mode == .track) { model.muted = true }
                    choice("\(ScoreName.title) only", "number", spoken && model.mode == .flow && model.scoreOnly) { flow(true) }
                    choice("\(ScoreName.title) and tips", "headphones", spoken && model.mode == .flow && !model.scoreOnly) { flow(false) }
                    ForEach([SkiMode.active, .monitor], id: \.self) { item in
                        choice(item.menuTitle, "waveform", spoken && model.mode == item) {
                            model.mode = item; model.muted = false; model.liveAudio = true; model.scoreOnly = false
                        }
                    }
                }
                FeedbackOptions()
                RowGroup { NavigationLink(value: MorePage.voices) { RowLabel(title: "Coach voices", symbol: "speaker.wave.2") } }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("Audio")
    }
    private var spoken: Bool { !model.muted }
    private func flow(_ only: Bool) { model.mode = .flow; model.muted = false; model.liveAudio = false; model.scoreOnly = only }
    private func choice(_ title: String, _ symbol: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { RowLabel(title: title, symbol: symbol, trailing: on ? "checkmark" : "circle") }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension AppModel {
    /// Why the voice test cannot play right now, nil if it can.
    var voiceTestBlock: String? {
        if muted { return "The coach is off." }
        if canTestVoice { return nil }
        return mode == .track ? "The voice is off in Track mode." : "While recording, the test does not play during a run, on the lift or while you move."
    }
}

struct VoicesPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("voiceID") private var voice = ""
    private func sample() { if model.voiceTestBlock == nil { model.testVoice() } }
    private func mark(_ on: Bool) -> String { on ? "checkmark" : model.voiceTestBlock == nil ? "play" : "circle" }
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RowGroup(title: "Coach voice, recommended") {
                    Button { voice = ""; sample() } label: { RowLabel(title: "Studio recordings", symbol: "waveform", trailing: mark(MosVoice.choice(voice) == .studio || MosVoice.choice(voice) == .missing)) }
                }
                RowGroup(title: "iOS voices") {
                    ForEach(MosVoice.iOSVoices, id: \.identifier) { v in
                        Button { voice = v.identifier; sample() } label: {
                            RowLabel(title: "\(v.name) · \(v.language)", symbol: "speaker.wave.1", trailing: mark(voice == v.identifier))
                        }
                    }
                }
                Text(MosVoice.choice(voice).note).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                if !voice.isEmpty, let note = model.ridePaceNote { Text(note).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
                VStack(alignment: .leading, spacing: 9) {
                    Caps("Private recordings").padding(.leading, 20)
                    PrivateRecordings().padding(20).instrumentCard()
                }
                Text(model.voiceTestBlock.map { "You can choose a voice, but no sample plays now. " + $0 } ?? "Choosing a voice plays a sample.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("Coach voices")
    }
}

struct MapPage: View {
    @AppStorage("lightMap") private var light = true
    @AppStorage("speedPath") private var speed = false
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RowGroup(title: "Map") {
                    Button { light = true } label: { RowLabel(title: "Default", symbol: "sun.max", trailing: light ? "checkmark" : "circle") }
                    Button { light = false } label: { RowLabel(title: "Night", symbol: "moon", trailing: light ? "circle" : "checkmark") }
                }
                RowGroup(title: "Path colour") {
                    Button { speed = false } label: { RowLabel(title: "Edge angle", symbol: "angle", trailing: speed ? "circle" : "checkmark") }
                    Button { speed = true } label: { RowLabel(title: "Speed", symbol: "speedometer", trailing: speed ? "checkmark" : "circle") }
                }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("Map")
    }
}

/// What the score means and where it comes from.
struct LessonPage: View {
    private struct Part: Identifiable { let id: Int; let title, text: String }
    private let parts = [
        Part(id: 0, title: "Every ski creates segments", text: "Alto splits each run into segments. A segment needs at least three turns in a row in the same style."),
        Part(id: 1, title: "Each segment gets a score", text: "Balance, edging, rotary and rhythm are scored from the motion of both boots and combined to a number from 0 to 160. The mix depends on the style."),
        Part(id: 2, title: "Skills show the next step", text: "Your best five of the last 50 segments set your level for each skill. The skill with the lowest level is recommended."),
        Part(id: 3, title: "What Alto cannot see", text: "The sensors measure motion, not pressure on the snow. With the iPhone alone or after a data gap there is no score."),
    ]
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                CurveTrail(rolls: (0...120).map { sin(Double($0) / 19) * 42 }).frame(height: 170).overlay(alignment: .bottomTrailing) { ExampleTag() }.instrumentCard()
                ForEach(parts) { part in
                    VStack(alignment: .leading, spacing: 9) {
                        Caps("\(part.id + 1)", size: 12)
                        Text(part.title).font(MosFont.of(17, .medium))
                        Text(part.text).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
                }
                Text("\(ScoreName.title) is Alto's own model and still unverified on snow.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .pageTitle("How \(ScoreName.title) works")
    }
}

// MARK: Community

struct CommunityTab: View {
    @Environment(AppModel.self) private var model
    let openMap: () -> Void
    @State private var crew = false
    private var friends: [CrewEntry] { model.crew.filter { !model.isMe($0) } }
    private var ranking: [CrewEntry] { model.crewRanking.ranked }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Button { crew = true } label: { Label("ADD A FRIEND", systemImage: "person.badge.plus") }.buttonStyle(MainPillStyle())
                    Button { crew = true } label: {
                        VStack(alignment: .leading, spacing: 17) {
                            head("Friends (\(friends.count))")
                            if friends.isEmpty {
                                Text("Skiing is better with friends. Exchange scores over AirDrop, without an account.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.leading)
                            } else {
                                HStack(spacing: -9) {
                                    ForEach(friends.prefix(7)) { f in
                                        Text(f.name.prefix(2).uppercased()).font(MosFont.of(13, .semibold)).frame(width: 46, height: 46)
                                            .background(Color(hex: 0xC3D2DE), in: Circle()).overlay(Circle().stroke(MosColor.card, lineWidth: 2))
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard(37)
                    }
                    Button { crew = true } label: { board }
                    Button(action: openMap) {
                        VStack(alignment: .leading, spacing: 15) {
                            head("Resorts")
                            MosMapView(styleVersion: model.maps.version).dayStyle(true).fullPistes().frame(height: 160)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).allowsHitTesting(false)
                                .overlay(alignment: .bottomLeading) { MapCredit() }
                            Text("SkiWelt Wilder Kaiser – Brixental").font(MosFont.of(15, .medium))
                            Text("Included offline map").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }.padding(22).instrumentCard(37)
                    }
                }.padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.background)
            .pageTitle("Community", root: true)
        }
        .onAppear { model.updateCrew() }
        .sheet(isPresented: $crew) { CrewView() }
    }

    private func head(_ title: String) -> some View {
        HStack { Caps(title, size: 12, color: MosColor.text); Spacer(); Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)) }
    }

    private var board: some View {
        VStack(alignment: .leading, spacing: 15) {
            head("Friends leaderboard")
            if ranking.isEmpty {
                Text("No scores yet. Ski with both sensors to enter the board.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.leading)
            }
            ForEach(Array(ranking.prefix(3).enumerated()), id: \.element.id) { i, entry in
                HStack {
                    Text("\(i + 1)").foregroundStyle(MosColor.secondary).frame(width: 24, alignment: .leading)
                    Text(model.isMe(entry) ? model.riderName : entry.name)
                    Spacer()
                    Text(String(entry.msi)).monospacedDigit()
                }.font(MosFont.of(15, .medium))
            }
            if let place = ranking.firstIndex(where: { model.isMe($0) }), ranking.count > 1 {
                (Text("You're ranked ") + Text("\(place + 1)").foregroundStyle(MosColor.teal).bold() + Text(" out of \(ranking.count)."))
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if let style = model.crewRanking.style {
                Text("\(style.title) only. Other kinds of turns are not compared.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard(37)
    }
}
