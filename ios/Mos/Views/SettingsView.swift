import AVFoundation
import MosBLE
import MosCoachCore
import MosFusion
import MosMap
import SwiftUI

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
    @State private var resetProfile = false
    @State private var confirmDelete = false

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
            Button("Calibrate again") { model.recalibrate() }.buttonStyle(BigButtonStyle()).disabled(!model.active || model.recordsWithPhone)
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
            Card {
                Text("Raw data journal. It contains location and sensor data, including runs you removed from the history.")
                Button("Create offline copy") {
                    Task {
                        do {
                            snapshot = try await Task.detached { try RunJournal().snapshot() }.value
                        } catch { snapshotError = error.localizedDescription }
                    }
                }.buttonStyle(BigButtonStyle()).disabled(model.active)
                if let snapshot { ShareLink(item:snapshot) { Text("Export journal") }.buttonStyle(BigButtonStyle()) }
                if !snapshotError.isEmpty { Text(snapshotError) }
            }
            Button("Ask the coach") { chat = true }.buttonStyle(BigButtonStyle())
            Button("Friends") { crew = true }.buttonStyle(BigButtonStyle())
            Card {
                Text("Info").font(MosFont.of(18, .semibold))
                Text("Alto, a private project. All values are training aids, not safety information.").font(MosFont.of(14))
                Text(MosMapView.attribution).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                Text("Elevation: Terrain Tiles (Mapzen, AWS Open Data). Fonts: Outfit and Noto Sans (OFL). Map engine: MapLibre Native (BSD).")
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
                Text(info.connected ? "Connected" : "Searching")
                    .font(MosFont.of(15)).foregroundStyle(info.connected ? MosColor.text : MosColor.warning)
            }
            if info.connected {
                HStack {
                    Value(title: "Battery", value: info.battery.map { "\($0) %" } ?? "--",
                          color: (info.battery ?? 100) < 15 ? MosColor.warning : MosColor.text)
                    Value(title: info.firmware == "2.2" ? "ESP32" : "IMU", value: info.temperature.map { "\($0) °C" } ?? "--")
                    Value(title: "Firmware", value: info.firmware ?? "--")
                }
                if info.imuError {
                    Text("The motion sensor reports an error.").font(MosFont.of(15)).foregroundStyle(MosColor.warning)
                }
                HStack {
                    Button("Blink LED") { model.blink(side) }.buttonStyle(BigButtonStyle())
                    Button("Sleep") { model.sleep(side) }.buttonStyle(BigButtonStyle())
                }
            }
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
                ForEach(CoachingFocus.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Carve ping at the apex", isOn: $settings.ping)
            Text("Ice sensitivity: \(Show.int(model.sensitivity * 100)) %")
            Slider(value: $settings.sensitivity, in: 0.6...1.4, step: 0.05)
            Text("Edge offset: \(Show.decimal(model.edgeOffset))°")
            Slider(value: $settings.edgeOffset, in: -4...4, step: 0.1)
            Button("Reset fine tuning") {
                model.sensitivity = 1
                model.edgeOffset = 0
            }
        }
    }

    private var voice: some View {
        Card {
            Toggle("Coach voice", isOn: Binding(get: { !model.muted }, set: { model.muted = !$0 }))
                .font(MosFont.of(18, .semibold)).frame(minHeight: 64)
            Picker("Voice", selection:$voiceID) {
                Text("Studio recordings").tag("")
                ForEach(AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" },id:\.identifier) { voice in
                    Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                }
            }.frame(minHeight:48)
            Button("Test voice and music ducking") { model.testVoice() }.buttonStyle(BigButtonStyle()).disabled(model.muted)
        }
    }

    private var data: some View {
        Card {
            Text("Data export").font(MosFont.of(18, .semibold))
            if let export {
                ShareLink(item: export) { Text("Share export file") }.buttonStyle(BigButtonStyle(filled: true))
            } else {
                Button("Create export (JSON)") { export = try? model.store.export() }.buttonStyle(BigButtonStyle())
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
