import AppIntents
import CoreHaptics
import Foundation
import MosCoachCore
import MosFusion

@MainActor
enum CoachDevice {
    static let model: AppModel = {
        _ = ErasureAtLaunch.failed      // a requested deletion comes before anything is read
        let settings = SettingsTransfer.Waiting().apply()          // then the settings from another iPhone
        return AppModel(settings: settings)
    }()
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
    static var title: LocalizedStringResource = "Start ski recording"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = CoachDevice.model
        if !model.active && !RawDataCleaner.shared.working { model.toggleSession() }
        let answer = model.active ? (model.isSecuredOnly ? model.storageProblem ?? "Recording is on." : model.usesPhone ? "Recording is on, with the iPhone." : "Recording is on, with the boot sensors.") : model.asksForSource ? "The boot sensors are not both connected, so nothing is recorded yet. Choose in Alto." : model.asksToSecure != nil ? "Your runs cannot be opened, so nothing is recorded yet. Choose in Alto." : RawDataCleaner.shared.working ? "The raw data is being deleted. Try again in a moment." : DataErasure().isRequested ? "Alto is waiting to delete all data. Open it to finish or to keep the data." : model.startWaits ?? model.storageProblem ?? "Nothing is recorded yet. Open Alto and tap START."
        return .result(dialog:"\(answer)")
    }
}
/// Siri would read a dialog aloud, past the mute button and during the descent. So both answers come from the coach, who
/// knows when to be silent. The reason for a silence is on the screen.
struct ReadIQ: AppIntent {
    static var title: LocalizedStringResource = "Ask for Alto:IQ"
    @MainActor func perform() async throws -> some IntentResult {
        CoachDevice.model.readIQ()
        return .result()
    }
}
struct RepeatSkiTip: AppIntent {
    static var title: LocalizedStringResource = "Repeat the last tip"
    @MainActor func perform() async throws -> some IntentResult {
        CoachDevice.model.repeatLastTip()
        return .result()
    }
}
struct SkiFlow: AppIntent {
    static var title: LocalizedStringResource = "Choose Flow mode"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = CoachDevice.model
        model.mode = .flow
        model.muted = true
        return .result(dialog:"Flow is on. The coach is silent.")
    }
}
struct SkiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:StartSki(),phrases:["Start skiing with \(.applicationName)"],shortTitle:"Start skiing",systemImageName:"figure.skiing.downhill")
        AppShortcut(intent:ReadIQ(),phrases:["What is my current IQ in \(.applicationName)"],shortTitle:"Alto:IQ",systemImageName:"gauge")
        AppShortcut(intent:RepeatSkiTip(),phrases:["Repeat the tip in \(.applicationName)"],shortTitle:"Repeat tip",systemImageName:"arrow.counterclockwise")
        AppShortcut(intent:SkiFlow(),phrases:["Switch to Flow in \(.applicationName)"],shortTitle:"Flow",systemImageName:"speaker.slash")
    }
}
