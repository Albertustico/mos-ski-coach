import AVFoundation
import MosBLE
import MosCoach
import MosCoachCore
import MosFusion
import MosMap
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("chestMotion") private var chest = false
    @AppStorage("voiceID") private var voiceID = ""
    @State private var snapshot: URL?
    @State private var snapshotError = ""
    @State private var crew = false
    @State private var chat = false
    @State private var export: URL?
    @State private var exportError = ""
    @State private var copying = false
    @State private var resetProfile = false
    @State private var confirmDelete = false
    @State private var forgetting: Side?

    var body: some View {
        Screen(title: "Sensors and options") {
            HealthSettings()
            bootCoaching
            Card {
                Toggle("Lock screen and AirPods controls",isOn:Binding(get:{model.useRemote},set:{model.useRemote=$0}))
                Text("Play/pause toggles the voice. Next sets a marker, previous changes the mode. Works only while iOS gives this app the media controls.").font(.footnote)
            }
            Card {
                Toggle("iPhone fixed to the upper body",isOn:$chest).disabled(model.active)
                Text("Turn on before START to measure the rotation between upper body and boots. Turn off when the phone is loose.").font(.footnote)
            }
            ForEach(Side.allCases, id: \.self) { side in sensor(side) }
            Button("Check sides: move the left boot") { model.verifyLeft() }.buttonStyle(BigButtonStyle())
                .disabled(!model.active || model.recordsWithPhone || model.live.state != .pause)
            Text(model.sideResult.isEmpty ? "Press START, stand still with both sensors connected, then move only the left boot." : model.sideResult)
            Button("Calibrate again") { model.recalibrate() }.buttonStyle(BigButtonStyle())
                .disabled(!model.active || model.recordsWithPhone || model.live.state != .pause)
            maps
            voice
            Card {
                Text("iPhone in the pocket").font(MosFont.of(18, .semibold))
                Text("1. Choose iPhone under Equipment and press START.\n2. Lock the screen and put the iPhone into a tight, closed thigh pocket. Side and position do not matter, but it must not slide.\n3. Ski. No calibration needed. Alto detects runs and lifts.").font(MosFont.of(15))
                Text("Lean is an estimate. Alto does not detect falls or hazards.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Card {
                Text("Video overlay").font(MosFont.of(18, .semibold))
                Text("Open a run and choose Video with overlay.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            }
            data
            DataTransferCard()
            Card {
                Text("Raw data journal. It contains location and sensor data, including runs you removed from the history.")
                Button(copying ? "Creating copy" : "Create offline copy") {
                    copying = true
                    Task {
                        defer { copying = false }
                        do {
                            let copy = try await Task.detached { try RunJournal().snapshot() }.value
                            // deleting the raw data may have removed it in the meantime
                            snapshot = FileManager.default.fileExists(atPath: copy.path) ? copy : nil
                            snapshotError = ""
                        } catch {
                            // the earlier copy goes only when a new one is complete
                            snapshot = snapshot.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                            snapshotError = error.localizedDescription + (snapshot == nil ? "" : " The earlier copy is still there.")
                        }
                    }
                }.buttonStyle(BigButtonStyle()).disabled(model.active || copying)
                if let snapshot { ShareLink(item:snapshot) { Text("Export journal") }.buttonStyle(BigButtonStyle()) }
                if !snapshotError.isEmpty { Text(snapshotError) }
            }
            RawDataCard { snapshot = nil }
            DeleteAllCard()
            Button("Ask the coach") { chat = true }.buttonStyle(BigButtonStyle())
            Button("Friends") { crew = true }.buttonStyle(BigButtonStyle())
            Card {
                Text("Info").font(MosFont.of(18, .semibold))
                Text("Alto, a private project. All values are training aids, not safety information.").font(MosFont.of(14))
                Text(MosMapView.fullAttribution).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                Text("Fonts: Outfit and Noto Sans (OFL). Map engine: MapLibre Native (BSD).")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Button("Done") { dismiss() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .sheet(isPresented: $crew) { CrewView() }
        .sheet(isPresented: $chat) { CoachView().padding(.top,20).background(MosColor.background) }
        .padding(.top, 16)
        .background(MosColor.background)
    }

    private func sensor(_ side: Side) -> some View {
        let info = model.sensors[side] ?? SensorInfo()
        return Card {
            HStack {
                Text(side == .left ? "Left sensor" : "Right sensor").font(MosFont.of(18, .semibold))
                Spacer()
                Text(info.stage.title)
                    .font(MosFont.of(15)).foregroundStyle(info.stage.warns ? MosColor.warning : MosColor.text)
            }
            // checked again from time to time, because a value that is not renewed turns old
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                let battery = info.batteryReading(at: MosClock.now)
                if info.connected || battery != .unknown {
                    Value(title: "Battery, estimate", value: battery.text, color: battery.warns ? MosColor.warning : MosColor.text)
                }
            }
            if info.connected {
                HStack {
                    Value(title: info.firmware == "2.2" ? "ESP32" : "IMU", value: info.temperature.map { "\($0) °C" } ?? "--")
                    Value(title: "Firmware", value: info.firmware ?? "--")
                }
                if info.imuError {
                    Text("The motion sensor reports an error.").font(MosFont.of(15)).foregroundStyle(MosColor.warning)
                }
                HStack {
                    Button("Blink LED") { model.blink(side) }.buttonStyle(BigButtonStyle())
                    Button("Sleep") { model.sleep(side) }.buttonStyle(BigButtonStyle()).disabled(model.active)
                }
                if model.active { Text("Sleep is off while a run is recorded.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
                Text(info.timeGapText).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                if let text = info.linkText { Text(text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            }
            pairing(side)
        }
    }

    @ViewBuilder private func pairing(_ side: Side) -> some View {
        let name = side == .left ? "left" : "right"
        switch model.pairings[side] ?? .unpaired {
        case .paired:
            Button("Forget sensor", role: .destructive) { forgetting = side }
                .font(MosFont.of(15)).frame(minHeight: 44).disabled(model.active)
                .confirmationDialog("Forget the \(name) sensor? Pairing, mounting and battery state are deleted. Your runs stay.",
                                    isPresented: Binding(get: { forgetting == side }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
                    Button("Forget sensor", role: .destructive) { model.forgetSensor(side) }
                }
        case .awaitingReplacement:
            let found = model.foundSensors[side] ?? []
            Text(found.isEmpty ? "Switch on the new \(name) sensor. It appears here." : "Pair your \(name) sensor. Blink LED then shows whether it is the right one.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            ForEach(found) { sensor in
                Button(sensor.isOld ? "Use the old sensor again" : "Pair sensor \(sensor.code)") { model.pairSensor(sensor, as: side) }
                    .font(MosFont.of(15)).frame(minHeight: 44)
            }
        case .unpaired:
            EmptyView()
        }
    }

    private var bootCoaching: some View {
        @Bindable var settings = model
        return Card {
            Text("Learning profile from \(model.profileRuns) runs")
            Button("Reset learning profile", role: .destructive) { resetProfile = true }
                .confirmationDialog("Delete the learned profile? Your runs stay.",isPresented: $resetProfile) {
                    Button("Delete profile",role: .destructive) { model.resetLearning() }
                }
            Text("Boot sensors").font(MosFont.of(18, .semibold))
            Picker("Coaching focus", selection: $settings.coaching) {
                ForEach(CoachingFocus.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Carve ping at the apex", isOn: $settings.ping)
            Text("Ice sensitivity: \(Show.int(model.sensitivity * 100)) %")
            Slider(value: $settings.sensitivity, in: 0.6...1.4, step: 0.05)
            Text("Edge offset: \(Show.decimal(model.edgeOffset))°")
            Slider(value: $settings.edgeOffset, in: -4...4, step: 0.1).disabled(model.active)
            Button("Reset fine tuning") {
                model.sensitivity = 1
                model.edgeOffset = 0
            }.disabled(model.active)
            Text("Ice sensitivity only changes the hints on ice, never a score. The edge offset can be changed after STOP.").font(.footnote)
        }
    }

    private var voice: some View {
        Card {
            Toggle("Coach voice", isOn: Binding(get: { !model.muted }, set: { model.muted = !$0 }))
                .font(MosFont.of(18, .semibold)).frame(minHeight: 64)
            Picker("Voice", selection:$voiceID) {
                Text("Studio recordings").tag("")
                if MosVoice.choice(voiceID) == .missing { Text("Not installed").tag(voiceID) }
                ForEach(MosVoice.iOSVoices,id:\.identifier) { voice in
                    Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                }
            }.frame(minHeight:48)
            Text(MosVoice.choice(voiceID).note).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            Button("Test voice and music ducking") { model.testVoice() }.buttonStyle(BigButtonStyle()).disabled(model.voiceTestBlock != nil)
            if let block = model.voiceTestBlock { Text(block).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            PrivateRecordings()
        }
    }

    private var data: some View {
        Card {
            Text("Data export").font(MosFont.of(18, .semibold))
            Text("Runs, their values, your segment notes and your equipment per recording. Photos, day notes and raw data are not in it.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            if let export {
                ShareLink(item: export) { Text("Share \(export.lastPathComponent)") }.buttonStyle(BigButtonStyle(filled: true))
            }
            // the file shows the runs at the time it was made
            Button(export == nil ? "Create export (JSON)" : "Create a new export") {
                do { let made = try model.exportRuns(); export = made.file; exportError = made.missing } catch { export = nil; exportError = error.localizedDescription }
            }.buttonStyle(BigButtonStyle())
            if !exportError.isEmpty { Text(exportError).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
            if !ExportFiles.problemAtLaunch.isEmpty {
                Text(ExportFiles.problemAtLaunch).font(MosFont.of(13)).foregroundStyle(MosColor.warning)
            }
            if model.store.isTemporary {
                Text("The database could not be opened. New runs will be lost when you close the app.")
                    .font(MosFont.of(15)).foregroundStyle(MosColor.warning)
            }
        }
    }

    private var maps: some View {
        Card {
            Text("Offline map").font(MosFont.of(18, .semibold))
            Text("SkiWelt Wilder Kaiser – Brixental is included. Austria maps you already saved stay available.")
                .font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            if case .done = model.maps.state {
                Text("Austria: \(Show.int(model.maps.sizeOnDisk)) MB")
                Button("Delete extra map", role: .destructive) { confirmDelete = true }.buttonStyle(BigButtonStyle())
            }
        }
        .confirmationDialog("Delete the Austria map?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.maps.delete() }
        }
    }
}

/// Deletes raw data in the background. Shared, because no recording may start before it has finished, on any screen.
@MainActor @Observable final class RawDataCleaner {
    static let shared = RawDataCleaner()
    private(set) var working = false
    private(set) var size: Int?
    private(set) var error = ""

    func measure() async {
        do { size = try await Task.detached { try RunJournal().rawDataSize() }.value } catch { size = nil; self.error = error.localizedDescription }
    }
    func delete() async {
        guard !working else { return }
        working = true
        defer { working = false }
        error = ""
        var failure = ""
        do {
            let kept = try await Task.detached { try RunJournal().deleteRawData() }.value
            if kept > 0 { failure = "\(kept) older \(kept == 1 ? "record" : "records") could not be read and may hold turns, so \(kept == 1 ? "it was" : "they were") kept. Everything else is deleted." }
        } catch { failure = error.localizedDescription }
        await measure()
        if !failure.isEmpty { error = failure }
    }
}

/// Space used by the raw sensor data. Runs and statistics are stored separately and stay.
private struct RawDataCard: View {
    @Environment(AppModel.self) private var model
    /// Older offline copies are deleted together with the raw data.
    let deleted: () -> Void
    @State private var confirm = false
    private var cleaner: RawDataCleaner { .shared }

    var body: some View {
        Card {
            HStack {
                Text("Raw sensor data").font(MosFont.of(18, .semibold))
                Spacer()
                if cleaner.working { ProgressView() } else { Text(cleaner.size.map { $0.formatted(.byteCount(style: .file)) } ?? "--").monospacedDigit() }
            }
            Text("Only finished recordings can be deleted. Your runs, turns, scores and statistics stay. The raw data itself cannot be restored.")
                .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            Button("Delete raw data", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
                .disabled(model.active || cleaner.working || (cleaner.size ?? 0) == 0)
            if model.active { Text("Not possible while recording.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            if cleaner.working { Text("Recording can start again when this is done.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            if !cleaner.error.isEmpty { Text(cleaner.error).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
        }
        .task(id: model.active) { if !model.active && !cleaner.working { await cleaner.measure() } }
        .confirmationDialog("Delete the raw sensor data for good? Runs and statistics stay. Offline copies made here are deleted too.",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete raw data", role: .destructive) { if !model.active { Task { await cleaner.delete(); deleted() } } }
        }
    }
}

/// Adds the private studio clips from a folder in the Files app. They stay on this phone.
struct PrivateRecordings: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    @State private var working = false
    @State private var result = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(model.voicePacks.sorted { $0.key < $1.key }, id: \.key) { name, pack in
                HStack {
                    Text(name == "reward" ? "Reward sounds" : name.replacingOccurrences(of: "_", with: " ").capitalized)
                    Spacer()
                    Text(state(pack)).foregroundStyle(MosColor.secondary)
                }.font(MosFont.of(14))
            }
            Button(working ? "Importing" : "Import recordings from Files") { choosing = true }.buttonStyle(BigButtonStyle()).disabled(working || model.active)
            Text(result.isEmpty ? "Unzip the pack in the Files app first, then choose its folder. The recordings stay on this phone." : result)
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
        .onAppear { model.refreshVoicePacks() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { choice in
            switch choice {
            case .success(let folder):
                working = true
                Task {
                    do {
                        let count = try await model.importVoicePacks(folder)
                        result = count == 0 ? "No new recordings found in this folder." : "\(count) recordings imported."
                    } catch { result = error.localizedDescription }
                    working = false
                }
            case .failure(let error): result = error.localizedDescription
            }
        }
    }

    private func state(_ pack: VoiceLibrary.Pack) -> String {
        if pack.complete { return "Complete" }
        if pack.installed == 0 && pack.damaged == 0 { return "Not installed" }
        return "\(pack.installed) of \(pack.installed + pack.missing + pack.damaged)" + (pack.damaged > 0 ? ", \(pack.damaged) damaged" : "")
    }
}
