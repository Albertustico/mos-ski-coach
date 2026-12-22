import SwiftUI
import SwiftData
import MosStore
import MosCoachCore
import MosFusion
import MosMap
import MosBLE
import CoreMotion
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

private enum Detail: String, Identifiable {
    case history, cockpit, friends, programs, configuration, score, camera
    var id:String { rawValue }
}

private enum Page: Int {
    case you, activity, community, coach, ski, settings, preferences, voices, hardware, audio, lesson, segment, layers, expanded, disconnected, improve, meaning, welcome
}

private let sky = Color(hex:0xE2EBF2)
private let ink = Color(hex:0x121F2C)
private let ocean = Color(hex:0x096CCA)
private let mint = Color(hex:0x00F2D1)
private let dusk = LinearGradient(colors:[Color(hex:0x00605E),Color(hex:0x263957),Color(hex:0x45467B)],startPoint:.topLeading,endPoint:.bottomTrailing)

private extension View {
    func snow(_ radius:CGFloat = 27) -> some View {
        background(.white.opacity(0.82),in:RoundedRectangle(cornerRadius:radius,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).stroke(.white.opacity(0.6),lineWidth:0.6))
    }
    func floating() -> some View {
        background(.regularMaterial,in:Capsule()).overlay(Capsule().stroke(.white.opacity(0.8),lineWidth:0.7))
            .shadow(color:.black.opacity(0.13),radius:10,y:5)
    }
}

private struct Peaks: View {
    var body: some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            for i in 0..<4 {
                let x = w * [0.24,0.65,0.43,0.8][i]
                let y = h * [0.31,0.05,0.23,0.42][i]
                var slope = Path()
                slope.move(to:CGPoint(x:x-w*0.42,y:h))
                slope.addLine(to:CGPoint(x:x,y:y))
                slope.addLine(to:CGPoint(x:x+w*0.36,y:h))
                context.fill(slope,with:.linearGradient(Gradient(colors:[.white,sky.opacity(0.2)]),startPoint:CGPoint(x:x,y:y),endPoint:CGPoint(x:x,y:h)))
                var face = Path()
                face.move(to:CGPoint(x:x,y:y))
                face.addLine(to:CGPoint(x:x+w*0.36,y:h))
                face.addLine(to:CGPoint(x:x+w*0.08,y:h))
                face.addLine(to:CGPoint(x:x-w*0.02,y:h*0.63))
                context.fill(face,with:.linearGradient(Gradient(colors:[Color.gray.opacity(0.36),.clear]),startPoint:CGPoint(x:x,y:y),endPoint:CGPoint(x:x,y:h)))
            }
        }.accessibilityHidden(true)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Query(sort:\Run.start,order:.reverse) private var runs:[Run]
    @State private var page = Page.you
    @State private var previous = Page.you
    @State private var detail:Detail?
    @State private var showRider = false
    @AppStorage("riderSetup") private var riderSetup = false
    @State private var showPhoto = false
    @State private var jumpToFriends = false
    @State private var picker = false
    @State private var mapPicker = false
    @State private var photo:PhotosPickerItem?
    @AppStorage("riderPhoto") private var data = Data()
    @AppStorage("voiceID") private var voice = ""
    @AppStorage("lightMap") private var day = true
    @AppStorage("speedPath") private var speed = false
    @State private var tilted = false
    @State private var recenter = 0
    @State private var phone = false
    @State private var stop = false
    @State private var showName = false
    @State private var error = ""
    @State private var selectedRun:Run?
    @State private var segments = [SkillSegment]()
    private let tabs = ["Home","Coaching","Ski","Community","More"]
    private let destinations: [Page] = [.you,.coach,.ski,.community,.activity]
    private let symbols = ["house","scope","record.circle","person.2","ellipsis"]
    private var name:String { model.userName == "Ich" ? "Moritz" : model.userName }
    private var score:Int? { runs.compactMap { $0.summary.quality?.iq }.max() }
    private var welcome:String { "Welcome to Mo’s, \(name). I'm your ski coach for this season!" }

    private var shell: some View {
        ZStack {
            sky.ignoresSafeArea()
            switch page {
            case .ski,.layers,.expanded,.disconnected: recording
            case .lesson,.segment: tutorial
            case .hardware: hardware
            case .audio: audio
            case .voices: voices
            default:
                VStack(spacing:0) {
                    ScrollViewReader { reader in
                      ScrollView {
                        content.padding(.horizontal,16).padding(.top,10)
                            .frame(maxWidth:620).frame(maxWidth:.infinity)
                      }
                      .onChange(of:jumpToFriends) { _, jump in
                          if jump { reader.scrollTo("friends",anchor:.bottom) }
                      }
                    }
                    dock
                }
            }
        }
        .font(MosFont.of(15,.medium)).foregroundStyle(ink).buttonStyle(.plain)
    }

    private func panel(_ item:Detail) -> some View {
            Group {
                switch item {
                case .history: ActivityView()
                case .cockpit: SkiView()
                case .friends: CrewView()
                case .programs: ProgramView()
                case .configuration: SettingsView()
                case .score: HomeView()
                case .camera: PortraitCamera { image in
                    if let image { save(image) }
                    detail = nil
                }
                }
            }.padding(.top,16).background(MosColor.background).preferredColorScheme(.dark)
                .environment(\.colorScheme,.dark).tint(.white).foregroundStyle(.white).buttonStyle(.automatic)
                .presentationDragIndicator(.visible)
        }
    private var panels: some View {
        shell.sheet(item:$detail) { item in panel(item) }
        .sheet(item: Binding<AppModel.Report?>(get:{ detail == nil ? model.report : nil },set:{ model.report=$0 })) { report in
            ReportView(report:report).environment(\.colorScheme,.dark).preferredColorScheme(.dark).tint(.white)
        }
        .confirmationDialog("End recording?",isPresented:$stop,titleVisibility:.visible) {
            Button("Stop",role:.destructive) { if model.active { model.toggleSession() } }
        }
        .alert("My info",isPresented:$showName) {
            TextField("Name",text:Binding(get:{name},set:{model.userName=$0}))
            Button("Done") {}
        }
        .alert(error,isPresented:Binding(get:{ !error.isEmpty },set:{ if !$0 { error="" } })) { Button("OK") {} }
    }

    var body: some View {
        panels.task(id:runs.map(\.persistentModelID)) {
            var result = [SkillSegment]()
            for run in runs where run.start >= seasonStart && run.summary.phone == nil && run.summary.hasGap != true {
                if Task.isCancelled { return }
                let turns = run.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }
                result.append(contentsOf:SkillSegment.split(turns.sorted { $0.start < $1.start }).reversed())
                await Task.yield()
            }
            segments = result
            model.rebuildAwards(runs)
        }
        .sheet(item:$selectedRun) { run in
            NavigationStack { RunDetailView(run:run) }.preferredColorScheme(.dark)
        }
        .fileImporter(isPresented:$mapPicker,allowedContentTypes:[.data]) { result in
            if case .success(let url) = result { model.installMap(url) }
        }
        .photosPicker(isPresented:$picker,selection:$photo,matching:.images)
        .task(id:photo) {
            guard let photo else { return }
            if let bytes = try? await photo.loadTransferable(type:Data.self),let image = UIImage(data:bytes) { save(image) }
            else { error="Photo unavailable" }
        }
        .onChange(of:phase) { _,state in if state == .background { model.assistant.finish(cancel:true) } }
        .onChange(of:model.active) { _,active in if active && detail == nil { page = .ski } }
        .onAppear {
            #if DEBUG
            previewRoute()
            #endif
            if !riderSetup && UserDefaults.standard.string(forKey:"review") == nil { showRider = true }
        }
        .sheet(isPresented:$showRider) {
            RiderWall(runs:runs).interactiveDismissDisabled(!riderSetup)
        }
        #if DEBUG
        .overlay {
            if UserDefaults.standard.bool(forKey:"checkMotion") {
                TimelineView(.periodic(from:.now,by:1)) { _ in
                    Text(CMMotionActivityManager.authorizationStatus() == .authorized || CMAltimeter.authorizationStatus() == .authorized || CMPedometer.authorizationStatus() == .authorized ? "motion-authorized" : "motion-pending")
                }
            }
        }
        #endif
    }

    private func save(_ image:UIImage) {
        if let small = image.preparingThumbnail(of:CGSize(width:400,height:400)),let bytes = small.jpegData(compressionQuality:0.85) { data=bytes }
    }

    #if DEBUG
    private static let activityProbe = CMMotionActivityManager()
    private static let stepsProbe = CMPedometer()
    private func previewRoute() {
        let d = UserDefaults.standard
        if d.bool(forKey:"checkMotion") {
            let from = Date().addingTimeInterval(-120)
            Self.activityProbe.queryActivityStarting(from:from,to:Date(),to:.main) { _, e in
                print("Motion query",e?.localizedDescription ?? "done")
            }
            Self.stepsProbe.queryPedometerData(from:from,to:Date()) { _, e in
                print("Step query",e?.localizedDescription ?? "done")
            }
            return
        }
        guard let key = d.string(forKey:"review"),let id = Int(key), (0...21).contains(id) else { return }
        let pages:[Page] = [.you,.lesson,.segment,.settings,.preferences,.voices,.layers,.hardware,.audio,.expanded,.improve,.disconnected,.ski,.ski,.meaning,.ski,.coach,.you,.activity,.community,.you,.welcome]
        page = pages[id]
        showPhoto = id == 0
        if id == 17 {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { jumpToFriends = true }
        }
        if id == 12 || id == 15 { model.prefersPhone=true; if !model.active { model.toggleSession() } }
        if id == 15 { tilted=true }
    }
    #endif

    private var dock:some View {
        HStack(spacing:10) {
            HStack(spacing:0) {
                ForEach(0..<5,id:\.self) { i in
                    let selected = page == destinations[i] || (i == 0 && [.settings,.preferences].contains(page)) || (i == 1 && [.welcome,.improve,.meaning].contains(page))
                    Button { showPhoto=false; previous=page; page=destinations[i] } label: {
                        VStack(spacing:3) {
                            Image(systemName:symbols[i]).font(.system(size:20))
                            Text(tabs[i]).font(MosFont.of(10,.semibold)).minimumScaleFactor(0.75).lineLimit(1)
                        }.frame(maxWidth:.infinity,minHeight:52)
                            .foregroundStyle(selected ? ocean : ink)
                            .background(selected ? Color.gray.opacity(0.12) : Color.clear,in:Capsule())
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(4).floating()
        }.padding(.horizontal,14).padding(.vertical,6).frame(maxWidth:620)
    }

    private func circle(_ symbol:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:symbol).font(.system(size:17)).frame(width:44,height:44).floating() }
    }
    private func pill(_ text:String, teal:Bool=false, _ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Text(text).font(MosFont.of(14,.bold)).tracking(1).foregroundStyle(teal ? ink : .white)
                .frame(maxWidth:.infinity,minHeight:55).background(teal ? mint : ocean,in:Capsule())
        }
    }
    private func row(_ title:String,_ symbol:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:15) {
                Image(systemName:symbol).frame(width:22)
                Text(title)
                Spacer()
                Image(systemName:"chevron.right").font(.caption)
            }.padding(.horizontal,20).frame(minHeight:68).contentShape(Rectangle())
        }
    }
    private var friends:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(page == .community ? "F R I E N D S" : "Skiing is better with friends!").font(MosFont.of(19,.semibold))
            Spacer()
            pill("＋  ADD FRIENDS") { detail = .friends }
        }.padding(16).frame(height:218).background(Peaks().padding(.top,40)).snow()
    }
    private var sensorRow:some View {
        HStack {
            Image(systemName:model.sensors.values.filter { $0.connected }.count >= 2 ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(model.sensors.values.filter { $0.connected }.count >= 2 ? Color.green : Color.red)
            Text("Set up sensors")
            Spacer()
            pair
            Image(systemName:"chevron.right").font(.caption)
        }.padding(18).snow().onTapGesture { previous=page; page = .hardware }
    }
    private var pair:some View {
        HStack(spacing:3) {
            ForEach(0..<2,id:\.self) { _ in
                RoundedRectangle(cornerRadius:9).stroke(.gray.opacity(0.5)).frame(width:23,height:48)
                    .overlay(Text("M\nΛ\nL\n/").font(.system(size:7)))
            }
        }
    }

    @ViewBuilder private var content:some View {
        switch page {
        case .you: profile
        case .settings,.preferences: settings
        case .community:
            VStack(spacing:24) {
                Text("Community").font(.headline).padding(.vertical,10)
                friends
                VStack(alignment:.leading,spacing:20) {
                    Label("R E S O R T S",systemImage:"magnifyingglass")
                    Text("SkiWelt Wilder Kaiser – Brixental").frame(maxWidth:.infinity)
                    MosMapView(styleVersion:model.maps.version).dayStyle(true).frame(height:170).clipShape(RoundedRectangle(cornerRadius:18))
                    Text("Explore the offline map").frame(maxWidth:.infinity)
                }.padding().snow().onTapGesture { previous = .community; page = .expanded }
            }
        case .activity:
            VStack(spacing:32) {
                Text("More").font(.headline)
                VStack(spacing:0) {
                    row("Settings","gearshape") { previous = page; page = .settings }
                    row("Audio coaching","waveform") { previous = page; page = .audio }
                    row("Training & challenges","medal") { detail = .programs }
                }.snow()
                Text(season).font(.caption.bold()).tracking(1).padding().floating()
                VStack(spacing:24) {
                    Text(score.map { "Personal best · \($0) Ski:IQ" } ?? "Find out your Ski:IQ").font(.headline)
                    pill("VIEW ACTIVITY  ›",teal:true) { detail = .history }
                }.padding(20).snow()
                if runs.isEmpty { Text("⛷  Start skiing to see your activity here!").padding(.top,90) }
                else {
                    ForEach(runs.prefix(12)) { run in
                        row(Show.day(run.start)+" · "+Show.int(run.descent)+" m","figure.skiing.downhill") { selectedRun = run }.snow()
                    }
                }
            }
        case .coach:
            SkillLibrary(segments:segments) { page = .ski }
            Button("How Ski:IQ works") { page = .meaning }.padding()
        case .meaning,.improve,.welcome: coach
        default: EmptyView()
        }
    }
    private var seasonStart:Date {
        let c = Calendar.current
        let now = Date()
        let year = c.component(.year,from:now) - (c.component(.month,from:now) < 7 ? 1 : 0)
        return c.date(from:DateComponents(year:year,month:7,day:1)) ?? .distantPast
    }
    private var season:String {
        let c = Calendar.current
        let y = c.component(.year,from:Date()) - (c.component(.month,from:Date()) < 7 ? 1 : 0)
        return "SEASON  \(y%100) | \((y+1)%100)"
    }

    private var profile:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Button { showPhoto.toggle() } label: {
                    HStack {
                        if let image=UIImage(data:data) {
                            Image(uiImage:image).resizable().scaledToFill().frame(width:38,height:38).clipShape(Circle())
                        } else { Text(model.userName == "Ich" ? "ML" : name.split(separator:" ").prefix(2).compactMap(\.first).map { String($0) }.joined().uppercased()).font(.headline) }
                        if !showPhoto { Text(name).font(.headline) }
                    }.padding(.horizontal,16).frame(height:56).floating()
                }
                Spacer()
                circle("gearshape") { page = .settings }
            }
            if !model.awardMessage.isEmpty {
                Button { showRider = true; model.awardMessage = "" } label: {
                    Label("Unlocked · " + model.awardMessage,systemImage:"medal.fill").padding().snow()
                }
            }
            if !showPhoto {
                Button { detail = .score } label: {
                    HStack {
                        VStack { Text(score.map(String.init) ?? "– –").font(.title2.bold()); Text("Ski:IQ").font(.caption) }
                            .frame(width:78,height:78).background(.white.opacity(0.38),in:Circle())
                        Spacer()
                    }.padding(12).background(Peaks().padding(.leading,100))
                        .background(LinearGradient(colors:[Color.pink.opacity(0.27),Color.cyan.opacity(0.23),Color.indigo.opacity(0.32)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:32))
                }
            }
            if !showPhoto {
                Versatility(best:SkillReport(newestFirst:segments,discipline:model.discipline).best)
                if !runs.isEmpty {
                    SeasonRecords(runs:runs.filter { $0.start >= seasonStart },segments:segments) { selectedRun = $0 }
                }
                if !runs.isEmpty { row("Latest runs","calendar") { detail = .history }.snow() }
            }
            if !showPhoto { Text("Technique").padding(.top,14) }
            Button { page = .lesson } label: {
                HStack { Text("Welcome to Mo’s, \(name). Tap here to learn more about how Ski:IQ works…").font(MosFont.of(18,.medium)).multilineTextAlignment(.leading); Spacer(); Image(systemName:"chevron.right") }
                    .foregroundStyle(.white).padding(20).frame(minHeight:152).background(dusk,in:RoundedRectangle(cornerRadius:28))
            }
            Button { showRider = true } label: {
                Label("Trophies · Personal Bests",systemImage:"medal").frame(maxWidth:.infinity,minHeight:52).snow()
            }
            Text("My sensors").padding(.top,showPhoto ? 2 : 12)
            sensorRow
            Text("Friends").padding(.top,showPhoto ? 0 : 12)
            friends.id("friends")
        }.overlay(alignment:.top) {
            if showPhoto {
                ZStack(alignment:.top) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { showPhoto=false }
                    VStack(spacing:8) {
                        Text("Add profile picture")
                        Button("Take picture") {
                            showPhoto=false
                            if UIImagePickerController.isSourceTypeAvailable(.camera) { detail = .camera } else { error="Camera unavailable" }
                        }.frame(maxWidth:.infinity,minHeight:46).background(.black.opacity(0.12),in:Capsule())
                        Button("Choose Existing") { showPhoto=false; picker=true }.frame(maxWidth:.infinity,minHeight:46).background(.black.opacity(0.12),in:Capsule())
                    }.padding(14).frame(width:226).background(.regularMaterial,in:RoundedRectangle(cornerRadius:26)).shadow(radius:14).padding(.top,5)
                }
            }
        }
    }

    private var settings:some View {
        VStack(alignment:.leading,spacing:18) {
            ZStack {
                Text("Settings").font(.headline)
                HStack { circle("chevron.left") { page = page == .settings ? .you : .settings }; Spacer() }
            }
            if page == .settings {
                Text("MY EQUIPMENT").font(.caption).tracking(1)
                sensorRow
                Text("HELP & SUPPORT").font(.caption).tracking(1).padding(.top,22)
                VStack(spacing:0) {
                    row("Fitting instructions","figure.skiing.downhill") { previous=page; page = .hardware }
                    row("Sensor diagnostics","sensor") { detail = .configuration }
                }.snow()
            }
            Text("FEEDBACK").font(.caption).tracking(1).padding(.top,18)
            VStack(spacing:0) {
                row("Audio","waveform") { previous=page; page = .audio }
                row("Coach voices","speaker.wave.2") { previous=page; page = .voices }
                row("Import Alpine trails or elevation","square.and.arrow.down") { mapPicker = true }
                    .disabled(model.active || model.importing)
                if model.importing { ProgressView() }
                if !model.mapNotice.isEmpty { Text(model.mapNotice).font(.caption) }
                row("Map settings","map") { previous=page; page = .layers }
            }.snow()
            if page == .settings { row("All app settings","slider.horizontal.3") { page = .preferences }.snow() }
            Text("APP SETTINGS").font(.caption).tracking(1).padding(.top,18)
            VStack(spacing:0) {
                row("Preferences","gearshape") { detail = .configuration }
                row("My Info","person") { showName=true }
                row("Session history & export","square.and.arrow.up") { detail = .history }
                row("Sensors & calibration","gyroscope") { detail = .configuration }
            }.snow()
        }
    }

    private func bar(_ title:String,back:@escaping ()->Void) -> some View {
        ZStack {
            Text(title).font(.headline)
            HStack { Button("Close",action:back).frame(minHeight:44); Spacer() }
        }.padding(.horizontal,18)
    }
    private var voices:some View {
        VStack(spacing:24) {
            bar(model.active ? "• Recording" : "Audio") { page=previous }
            ScrollView {
                VStack(alignment:.leading) {
                    Text("COACH VOICES     RECOMMENDED").font(.caption.bold()).tracking(1).padding()
                    row("JARVIS",voice.isEmpty ? "checkmark" : "waveform") { voice=""; model.testVoice() }
                }.snow()
                VStack(alignment:.leading) {
                    Text("iOS VOICES").font(.caption.bold()).tracking(1).padding()
                    ForEach(AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" },id:\.identifier) { v in
                        row(v.name,voice == v.identifier ? "checkmark" : "speaker.wave.1") { voice=v.identifier; model.testVoice() }
                    }
                }.snow()
            }.padding(.horizontal,16)
        }.frame(maxWidth:620)
    }
    private var hardware:some View {
        VStack(spacing:24) {
            bar(model.active ? "• Recording" : "Equipment") { page=previous }
            Text("Which hardware do you have?").font(.title3.bold()).padding(.top,32)
            ForEach([false,true],id:\.self) { usePhone in
                Button { phone=usePhone } label: {
                    HStack(spacing:18) {
                        if usePhone { Image(systemName:"iphone").font(.system(size:44)).frame(width:58) }
                        else { pair.padding(6).background(ink,in:RoundedRectangle(cornerRadius:12)).foregroundStyle(.white) }
                        VStack(alignment:.leading) {
                            Text(usePhone ? "iPhone" : "M5StickC PLUS2").font(.headline)
                            Text(usePhone ? "Record without sensors" : "One sensor on each boot strap").font(.caption)
                        }
                        Spacer()
                    }.padding(16).frame(minHeight:122)
                        .background(phone == usePhone ? mint.opacity(0.17) : .clear,in:RoundedRectangle(cornerRadius:30))
                        .overlay(RoundedRectangle(cornerRadius:30).stroke(phone == usePhone ? mint : .clear))
                }
            }
            Spacer()
            pill("SELECT") {
                if !model.active { model.prefersPhone=phone }
                page = .ski
                if !phone { detail = .configuration }
            }.padding(.bottom,24)
        }.padding(.horizontal,16).frame(maxWidth:620).background(Color.white.ignoresSafeArea())
    }
    private var audio:some View {
        VStack(spacing:22) {
            bar("Audio") { page=previous }
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text("Audio coaching").font(.title2.bold())
                    VStack(spacing:0) {
                        row("Off",model.muted || model.mode == .track ? "checkmark" : "speaker.slash") {
                            model.muted = true
                        }
                        ForEach([true,false],id:\.self) { only in
                            let on = !model.muted && model.mode == .flow && model.scoreOnly == only
                            row(only ? "Ski:IQ only" : "Ski:IQ + Tips",on ? "checkmark" : "headphones") {
                                model.mode = .flow
                                model.muted = false
                                model.liveAudio = false
                                model.scoreOnly = only
                            }
                        }
                        ForEach([SkiMode.active,.monitor],id:\.self) { choice in
                            row(choice.menuTitle,!model.muted && model.mode == choice ? "checkmark" : "waveform") {
                                model.mode = choice
                                model.muted = false
                                model.liveAudio = true
                                model.scoreOnly = false
                            }
                        }
                        row("Custom","slider.horizontal.3") {
                            model.mode = .monitor
                            model.monitorIQ = false
                            model.muted = false
                            model.liveAudio = true
                            model.scoreOnly = false
                        }
                    }.snow()
                    FeedbackOptions()
                    row("Coach voices","waveform") { page = .voices }.snow()
                    pill("ALL PROGRAMS  ›",teal:true) { detail = .programs }
                }
            }
            Spacer()
        }.padding(.horizontal,16).frame(maxWidth:620)
    }
    private var tutorial:some View {
        VStack(spacing:28) {
            HStack { circle("xmark") { page = .you }.foregroundStyle(ink); Spacer() }
            Text("How Ski:IQ works").font(.title2)
            Text(page == .lesson ? "Each time you stop skiing, you create a segment." : "Each segment has a Ski:IQ score.")
                .multilineTextAlignment(.center).padding(.horizontal,32).padding(.top,43)
            ZStack {
                Path { p in
                    p.move(to:CGPoint(x:88,y:12))
                    p.addCurve(to:CGPoint(x:146,y:65),control1:CGPoint(x:141,y:22),control2:CGPoint(x:177,y:30))
                }.stroke(mint,style:StrokeStyle(lineWidth:2,dash:page == .lesson ? [] : [4,5]))
                Circle().fill(mint).frame(width:page == .lesson ? 18 : 38,height:page == .lesson ? 18 : 38)
                    .overlay { if page == .segment { Image(systemName:"figure.skiing.downhill").foregroundStyle(ink) } }
                    .shadow(color:mint,radius:8).position(x:146,y:65)
                if page == .segment {
                    VStack { Text(score.map(String.init) ?? "–").font(.headline); Text("Ski:IQ").font(.caption) }
                        .foregroundStyle(ink).padding(10).frame(minWidth:66).background(.white,in:RoundedRectangle(cornerRadius:14)).position(x:213,y:65)
                }
            }.frame(width:250,height:120)
            Spacer()
            Button("NEXT   ›") {
                if page == .lesson { page = .segment } else { page = .you; detail = .score }
            }.frame(maxWidth:.infinity,minHeight:55).background(.white.opacity(0.3),in:Capsule()).padding(.bottom,36)
        }.padding(.horizontal,22).foregroundStyle(.white).frame(maxWidth:.infinity)
            .toolbarColorScheme(.dark,for:.navigationBar)
            .background(Peaks().opacity(page == .segment ? 0.32 : 0).frame(height:300).offset(y:95))
            .background(dusk.ignoresSafeArea())
    }
    private var coach:some View {
        VStack(alignment:.leading,spacing:22) {
            if page == .welcome { Spacer().frame(height:250) }
            if page == .coach || page == .welcome {
                Button { page = page == .welcome ? .coach : .welcome } label: {
                    Label(welcome,systemImage:"waveform.circle.fill").font(MosFont.of(page == .welcome ? 22 : 17,.medium)).multilineTextAlignment(.leading)
                }
                if page == .coach { Divider() }
            }
            if page == .improve || page == .meaning {
                Button { page = .coach } label: {
                    HStack {
                        Image(systemName:"chevron.left")
                        Text("Coach").font(.headline)
                        Spacer()
                        IQDial(score:score,size:94)
                    }.padding(20).foregroundStyle(.white).background(dusk).clipShape(RoundedRectangle(cornerRadius:30))
                }
            }
            if page != .welcome {
                ForEach([Page.coach,.meaning,.improve],id:\.rawValue) { section in
                    if page == .coach || section == page {
                        Button { page = section == .coach ? .lesson : section } label: {
                            Label(section == .coach ? "How it works" : section == .meaning ? "What the number means" : "How to improve",systemImage:"figure.skiing.downhill")
                        }
                        VStack(alignment:.leading,spacing:20) {
                            CurveTrail(rolls:(0...120).map { sin(Double($0)/19)*42 }).frame(height:165)
                            Text(section == .coach ? "Explore your technique" : section == .meaning ? "Balance · Edging · Rotary · Rhythm" : "Choose a drill and track each turn").font(.title3)
                            pill(section == .meaning ? "VIEW SKI:IQ  ›" : "OPEN COACH  ›",teal:true) {
                                detail = section == .meaning ? .score : .programs
                            }
                        }.padding(20).foregroundStyle(.white).background(dusk,in:RoundedRectangle(cornerRadius:30))
                    }
                }
            }
        }.padding(.top,16)
    }
    private var recording:some View {
        ZStack {
            MosMapView(track:model.track,tilted:tilted,follow:model.active,styleVersion:model.maps.version)
                .dayStyle(day).colour(speed ? .speed : .edge).id("\(day)-\(recenter)").ignoresSafeArea()
            VStack(spacing:12) {
                if page == .expanded {
                    HStack { circle("chevron.left") { page = .ski }; Spacer() }
                } else {
                    HStack {
                        circle("chevron.down") { page = .you }
                        Button { previous = .ski; page = .audio } label: {
                            HStack {
                                Image(systemName:"headphones")
                                Text("A U D I O").font(.caption2)
                                Spacer()
                                Text(model.muted || model.mode == .track ? "Off" : model.liveAudio ? "Live" : "Lift")
                                Image(systemName:"chevron.up.chevron.down")
                            }.padding(.horizontal,14).frame(height:46).floating()
                        }
                        circle("sensor") { previous = .ski; page = .hardware }
                    }
                }
                Spacer()
                HStack {
                    Spacer()
                    VStack {
                        circle("location") { recenter += 1 }
                        VStack(spacing:0) {
                            Button { page = .layers } label: { Image(systemName:"square.3.layers.3d").frame(width:44,height:44) }
                            Button(tilted ? "2D" : "3D") { tilted.toggle() }.frame(width:44,height:44)
                            Button { page = page == .expanded ? .ski : .expanded } label: { Image(systemName:"viewfinder").frame(width:44,height:44) }
                        }.floating()
                    }
                }
                Text(MosMapView.attribution).font(.system(size:9)).padding(3).background(.white.opacity(0.8))
                if page != .expanded {
                    VStack(spacing:10) {
                        Capsule().fill(.gray).frame(width:56,height:4)
                        SkiPanel(report:SkillReport(newestFirst:segments,discipline:model.discipline),
                                 dayBest:runs.filter { Calendar.current.isDateInToday($0.start) }.compactMap { $0.summary.quality?.iq }.max(),
                                 recent:runs.first?.summary.quality?.iq,programs:{ detail = .programs },openHistory:{ detail = .history })
                        if let drill = model.offered { Button("Start " + drill.rawValue) { model.acceptDrill() } }
                        Button { detail = .cockpit } label: {
                            HStack { Text("Live cockpit").font(.headline); Spacer(); Image(systemName:"chevron.up") }.frame(minHeight:40)
                        }
                        if model.active {
                            HStack {
                                TimelineView(.periodic(from:.now,by:1)) { c in
                                    Value(title:"Time",value:Show.time(c.date.timeIntervalSince(model.started ?? c.date)),size:19,color:ink)
                                }
                                Value(title:"Turns",value:String(model.live.turnsTotal),size:19,color:ink)
                                Value(title:"Vert",value:Show.int(model.live.descent)+" m",size:19,color:ink)
                                Button { stop=true } label: { Image(systemName:"stop.circle").font(.largeTitle).foregroundStyle(.red).frame(width:48,height:48) }
                            }
                        } else {
                            pill("◉  START") {
                                if model.sensors.values.filter({ $0.connected }).count < 2 { page = .disconnected }
                                else { model.toggleSession() }
                            }
                        }
                    }.padding(18).background(.regularMaterial,in:UnevenRoundedRectangle(topLeadingRadius:32,topTrailingRadius:32)).background(.white.opacity(0.84),in:UnevenRoundedRectangle(topLeadingRadius:32,topTrailingRadius:32)).padding(.horizontal,-14)
                }
            }.padding(.horizontal,14).frame(maxWidth:620).background(alignment:.bottom) {
                if page != .expanded { Rectangle().fill(.white.opacity(0.95)).frame(height:50).offset(y:49) }
            }
            if page == .layers || page == .disconnected {
                if page == .layers {
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { page = .ski }
                } else {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea().onTapGesture { page = .ski }
                }
                if page == .layers { mapOptions }
                else {
                    VStack(spacing:17) {
                        pair
                        Text("Sensors not connected").font(.title3.bold())
                        Text("Sensors are required for Ski:IQ and metrics.").font(.caption)
                        pill("CONNECT SENSORS") { page = .ski; detail = .configuration }
                        Button("RECORD WITHOUT SENSORS") { page = .ski; model.prefersPhone=true; if !model.active { model.toggleSession() } }
                            .frame(maxWidth:.infinity,minHeight:54).foregroundStyle(ocean).overlay(Capsule().stroke(ocean))
                    }.padding(20).frame(maxWidth:405).snow().padding().offset(y:68)
                }
            }
        }
    }
    private var mapOptions:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack { Text("Map").font(.headline); Spacer(); circle("xmark") { page = .ski } }
            HStack {
                ForEach([true,false],id:\.self) { light in
                    Button { day=light } label: {
                        VStack {
                            Peaks().frame(height:90).background(light ? sky : ink).clipShape(RoundedRectangle(cornerRadius:18))
                            Text((day == light ? "✓ " : "")+(light ? "Default" : "Night"))
                        }
                    }
                }
            }
            Text("Path styling").font(.headline)
            HStack {
                ForEach([false,true],id:\.self) { fast in
                    Button { speed=fast } label: {
                        VStack {
                            Image(systemName:"point.topleft.down.to.point.bottomright.curvepath").font(.largeTitle).foregroundStyle(fast ? Color.orange : ocean)
                            Text((speed == fast ? "✓ " : "")+(fast ? "Speed" : "Edge Angle"))
                        }.padding().snow()
                    }
                }
            }
        }.padding(20).frame(maxWidth:620).background(.regularMaterial,in:RoundedRectangle(cornerRadius:28)).frame(maxHeight:.infinity,alignment:.bottom)
    }
}

private struct PortraitCamera:UIViewControllerRepresentable {
    let finish:(UIImage?)->Void
    func makeCoordinator()->Coordinator { Coordinator(finish) }
    func makeUIViewController(context:Context)->UIImagePickerController {
        let picker=UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ view:UIImagePickerController,context:Context) {}
    final class Coordinator:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate {
        let finish:(UIImage?)->Void
        init(_ finish:@escaping (UIImage?)->Void) { self.finish=finish }
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]) { finish(info[.originalImage] as? UIImage) }
    }
}
