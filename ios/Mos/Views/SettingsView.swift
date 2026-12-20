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
        Screen(title: "Einstellungen") {
            HealthSettings()
            bootCoaching
            Card {
                Toggle("Sperrbildschirm & AirPods",isOn:Binding(get:{model.useRemote},set:{model.useRemote=$0}))
                Text("Play/Pause schaltet die Stimme um. Weiter setzt eine Markierung, Zurück wechselt das Programm. Nur verfügbar, wenn iOS dieser App die Mediensteuerung zuweist.").font(.footnote)
            }
            Card {
                Toggle("iPhone fest am Oberkörper",isOn:$chest).disabled(model.active)
                Text("Für Upper/Lower Body Separation vor START aktivieren. Misst die Änderung der Drehung zwischen Oberkörper und Schuhen. Bei losem Handy ausschalten.").font(.footnote)
            }
            ForEach(Side.allCases, id: \.self) { side in sensor(side) }
            Button("Seiten prüfen · links bewegen") { model.verifyLeft() }.buttonStyle(BigButtonStyle())
                .disabled(!model.active || model.recordsWithPhone || model.live.state != .pause)
            Text(model.sideResult.isEmpty ? "Nach START im Stand beide Sensoren verbinden. Beim Test nur den linken Schuh bewegen." : model.sideResult)
            Button("Neu kalibrieren") { model.recalibrate() }.buttonStyle(BigButtonStyle())
            maps
            voice
            Card {
                Text("iPhone in der Tasche").font(MosFont.of(18, .semibold))
                Text("1. Auf „Ski“ tippen, „iPhone in der Tasche“ wählen, START drücken.\n2. Bildschirm mit der Seitentaste sperren und das iPhone in eine enge, geschlossene Tasche am Oberschenkel stecken. Seite und Lage sind egal, es darf nur nicht herumrutschen.\n3. Fahren. Eine Kalibrierung ist nicht nötig. Abfahrt und Lift erkennt die App selbst.").font(MosFont.of(15))
                Text("Die Schräglage ist geschätzt. Stürze oder Gefahren erkennt die App nicht.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Card {
                Text("Video-Overlay").font(MosFont.of(18, .semibold))
                Text("Analyse → Lauf wählen → „Video mit Overlay“.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            }
            data
            Card {
                Text("Rohdatenjournal · enthält Standort und Sensordaten, auch aus der Historie entfernte Läufe.")
                Button("Offline-Kopie erstellen") {
                    Task {
                        do {
                            snapshot = try await Task.detached { try RunJournal().snapshot() }.value
                        } catch { snapshotError = error.localizedDescription }
                    }
                }.buttonStyle(BigButtonStyle()).disabled(model.active)
                if let snapshot { ShareLink(item:snapshot) { Text("Journal exportieren") }.buttonStyle(BigButtonStyle()) }
                if !snapshotError.isEmpty { Text(snapshotError) }
            }
            Button("Trainerfragen") { chat = true }.buttonStyle(BigButtonStyle())
            Button("Crew") { crew = true }.buttonStyle(BigButtonStyle())
            Card {
                Text("Info").font(MosFont.of(18, .semibold))
                Text("Mo's Ski Coach, privates Projekt. Die Werte sind Trainingshilfen und keine Sicherheitsangaben.").font(MosFont.of(14))
                Text(MosMapView.attribution).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                Text("Höhendaten: Terrain Tiles (Mapzen, AWS Open Data). Schriften: Outfit und Noto Sans (OFL). Karte: MapLibre Native (BSD).")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .sheet(isPresented: $crew) { CrewView().padding(.top,16).background(MosColor.background) }
        .sheet(isPresented: $chat) { CoachView().padding(.top,16).background(MosColor.background) }
        .padding(.top, 16)
        .background(MosColor.background)
    }

    private func sensor(_ side: Side) -> some View {
        let info = model.sensors[side] ?? SensorInfo()
        return Card {
            HStack {
                Text(side == .left ? "Linker Sensor" : "Rechter Sensor").font(MosFont.of(18, .semibold))
                Spacer()
                Text(info.connected ? "Verbunden" : "Wird gesucht")
                    .font(MosFont.of(15)).foregroundStyle(info.connected ? MosColor.text : MosColor.warning)
            }
            if info.connected {
                HStack {
                    Value(title: "Akku", value: info.battery.map { "\($0) %" } ?? "–",
                          color: (info.battery ?? 100) < 15 ? MosColor.warning : MosColor.text)
                    Value(title: info.firmware == "2.2" ? "ESP32" : "IMU", value: info.temperature.map { "\($0) °C" } ?? "–")
                    Value(title: "Firmware", value: info.firmware ?? "–")
                }
                if info.imuError {
                    Text("Der Bewegungssensor meldet einen Fehler.").font(MosFont.of(15)).foregroundStyle(MosColor.warning)
                }
                HStack {
                    Button("LED blinken") { model.blink(side) }.buttonStyle(BigButtonStyle())
                    Button("Schlafen") { model.sleep(side) }.buttonStyle(BigButtonStyle())
                }
            }
        }
    }

    private var bootCoaching: some View {
        @Bindable var settings = model
        return Card {
            Text("Lernprofil · \(model.profileRuns) Abfahrten")
            Button("Lernprofil zurücksetzen", role: .destructive) { resetProfile = true }
                .confirmationDialog("Gelerntes Profil löschen? Deine Runs bleiben erhalten.",isPresented: $resetProfile) {
                    Button("Profil löschen",role: .destructive) { model.resetLearning() }
                }
            Text("Skischuh-Sensoren").font(MosFont.of(18, .semibold))
            Picker("Coaching-Fokus", selection: $settings.coaching) {
                ForEach(CoachingFocus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Carve-Ping am Scheitelpunkt", isOn: $settings.ping)
            Text("Eis-Empfindlichkeit · \(Show.int(model.sensitivity * 100)) %")
            Slider(value: $settings.sensitivity, in: 0.6...1.4, step: 0.05)
            Text("Kanten-Offset · \(Show.decimal(model.edgeOffset))°")
            Slider(value: $settings.edgeOffset, in: -4...4, step: 0.1)
            Button("Feinabstimmung zurücksetzen") {
                model.sensitivity = 1
                model.edgeOffset = 0
            }
        }
    }

    private var voice: some View {
        Card {
            Toggle("Stimme des Coaches", isOn: Binding(get: { !model.muted }, set: { model.muted = !$0 }))
                .font(MosFont.of(18, .semibold)).frame(minHeight: 64)
            Picker("Stimme", selection:$voiceID) {
                Text("JARVIS").tag("")
                ForEach(AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("de") },id:\.identifier) { voice in
                    Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                }
            }.frame(minHeight:48)
            Button("Stimme und Musikabsenkung testen") { model.testVoice() }.buttonStyle(BigButtonStyle()).disabled(model.muted)
        }
    }

    private var data: some View {
        Card {
            Text("Datenexport").font(MosFont.of(18, .semibold))
            if let export {
                ShareLink(item: export) { Text("Exportdatei teilen") }.buttonStyle(BigButtonStyle(filled: true))
            } else {
                Button("Export erstellen (JSON)") { export = try? model.store.export() }.buttonStyle(BigButtonStyle())
            }
            if model.store.isTemporary {
                Text("Die Datenbank ließ sich nicht öffnen. Neue Läufe gehen beim Schließen verloren.")
                    .font(MosFont.of(15)).foregroundStyle(MosColor.warning)
            }
        }
    }

    private var maps: some View {
        Card {
            Text("Österreich-Karte").font(MosFont.of(18, .semibold))
            Text("Die SkiWelt Wilder Kaiser – Brixental ist schon in der App. Die Karte für ganz Österreich lädst du einmal im WLAN.")
                .font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            switch model.maps.state {
            case .loading(let p, let mb):
                ProgressView(value: p)
                Text("\(Show.int(p * 100)) % von \(Show.int(mb)) MB").font(MosFont.number(16))
            case .done:
                Text("Geladen: \(Show.int(model.maps.sizeOnDisk)) MB").font(MosFont.of(15)).foregroundStyle(MosColor.text)
                Button("Karte löschen", role: .destructive) { confirmDelete = true }.buttonStyle(BigButtonStyle())
            case .idle:
                Button("Österreich-Karte laden") { model.maps.start() }.buttonStyle(BigButtonStyle(filled: true))
            case .failed(let text):
                Text(text).font(MosFont.of(15)).foregroundStyle(MosColor.warning)
                Button("Noch einmal versuchen") { model.maps.start() }.buttonStyle(BigButtonStyle(filled: true))
            }
        }
        .confirmationDialog("Österreich-Karte löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { model.maps.delete() }
        }
    }
}
