import AppIntents
import CoreHaptics
import Foundation
import MosFusion

@MainActor
enum CoachDevice {
    static let model = AppModel()
}

@MainActor
final class SkiHaptics {
    private var engine: CHHapticEngine?
    func tap() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                let driver = try CHHapticEngine()
                driver.playsHapticsOnly = true
                driver.isAutoShutdownEnabled = true
                engine = driver
            }
            guard let engine else { return }
            try engine.start()
            let event = CHHapticEvent(eventType:.hapticTransient,parameters:[
                .init(parameterID:.hapticIntensity,value:0.72),
                .init(parameterID:.hapticSharpness,value:0.54)
            ],relativeTime:0)
            let pattern = try CHHapticPattern(events:[event],parameters:[])
            try engine.makePlayer(with:pattern).start(atTime:CHHapticTimeImmediate)
        } catch { engine = nil }
    }
}

struct StartSki: AppIntent {
    static var title: LocalizedStringResource = "Ski-Aufzeichnung starten"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = CoachDevice.model
        if !model.active && !RawDataCleaner.shared.working { model.toggleSession() }
        let answer = model.active ? "Die Aufzeichnung läuft." : RawDataCleaner.shared.working ? "Die Rohdaten werden gerade gelöscht. Versuche es gleich noch einmal." : "Der vorherige Skitag wird noch gespeichert."
        return .result(dialog:"\(answer)")
    }
}
struct ReadIQ: AppIntent {
    static var title: LocalizedStringResource = "Alto:IQ abfragen"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = CoachDevice.model
        let value = model.active ? model.latestTurn?.quality?.iq : nil
        let answer = value.map { "Dein letzter Schwung hat \(ScoreName.title) \($0)." } ?? "Noch kein gewerteter Schwung."
        return .result(dialog:"\(answer)")
    }
}
struct SkiFlow: AppIntent {
    static var title: LocalizedStringResource = "Flow-Modus wählen"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = CoachDevice.model
        model.mode = .flow
        model.muted = true
        return .result(dialog:"Flow ist aktiv. Der Coach ist stumm.")
    }
}
struct SkiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:StartSki(),phrases:["Starte \(.applicationName) Skifahren"],shortTitle:"Ski starten",systemImageName:"figure.skiing.downhill")
        AppShortcut(intent:ReadIQ(),phrases:["Wie ist mein aktueller IQ bei \(.applicationName)"],shortTitle:"Alto:IQ",systemImageName:"gauge")
        AppShortcut(intent:SkiFlow(),phrases:["Wechsle auf Flow bei \(.applicationName)"],shortTitle:"Flow",systemImageName:"speaker.slash")
    }
}
