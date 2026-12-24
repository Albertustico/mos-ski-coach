import MosFusion
import SwiftUI

extension View {
    /// Stands on every screen with saved scores, places or trophies. In focus mode it takes their place until the recording has ended.
    func scoreCurtain(_ place: FocusCurtain.Place) -> some View { modifier(CurtainBeforeScores(place: place)) }
}

private struct CurtainBeforeScores: ViewModifier {
    @Environment(AppModel.self) private var model
    let place: FocusCurtain.Place
    @ViewBuilder func body(content: Content) -> some View {
        if model.hidesScores { FocusCurtain(place: place) } else { content }
    }
}

struct FocusCurtain: View {
    enum Place { case tab, page, sheet }
    @Environment(\.dismiss) private var dismiss
    let place: Place

    var body: some View {
        if place == .page { note.pageTitle("Focus mode") } else { note }
    }
    private var note: some View {
        VStack(spacing: 22) {
            FocusNote()
            if place == .sheet { Button("DONE") { dismiss() }.buttonStyle(MainPillStyle(outlined: true)) }
        }
        .padding(.horizontal, 15).frame(maxWidth: 620).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MosColor.background).foregroundStyle(MosColor.text)
    }
}

/// Stands where a score would be.
struct FocusNote: View {
    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: "eye.slash").font(.system(size: 24)).foregroundStyle(MosColor.deepTeal)
            Text("Focus mode").font(MosFont.of(16, .medium))
            Text("Your runs, scores and friends are back when you stop the recording. Everything is still recorded.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
        }
        .padding(22).frame(maxWidth: .infinity, minHeight: 140).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The switch in the settings.
struct FocusModeSwitch: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Focus mode", isOn: Binding(get: { model.focusOnly }, set: { model.setFocusOnly($0) }))
                .font(MosFont.of(15, .medium)).disabled(!model.canSwitchFocusOnly)
            Text("Hides \(ScoreName.title), best values, places and trophies while you record, on the screen and in the voice. You see them after STOP. Tips, sensor states and warnings stay.")
                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            if !model.canSwitchFocusOnly {
                Text("Pause or stand still to switch it off.").font(MosFont.of(12)).foregroundStyle(MosColor.warning)
            }
        }.padding(.horizontal, 20).padding(.vertical, 14)
    }
}
