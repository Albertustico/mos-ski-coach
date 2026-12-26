import SwiftUI
import UIKit

/// Keeps the screen on while something runs that the lock would break off: the camera and the rendering of a video.
/// At every other time it may switch off, because in the pocket the leg presses buttons.
private struct ScreenAwake: ViewModifier {
    let on: Bool
    @State private var id = UUID()
    @MainActor private static var holders = Set<UUID>()

    func body(content: Content) -> some View {
        content
            .onChange(of: on, initial: true) { _, on in hold(on) }
            .onDisappear { hold(false) }
    }

    private func hold(_ on: Bool) {
        if on { Self.holders.insert(id) } else { Self.holders.remove(id) }
        UIApplication.shared.isIdleTimerDisabled = !Self.holders.isEmpty
    }
}

extension View {
    func keepsScreenOn(while on: Bool) -> some View { modifier(ScreenAwake(on: on)) }
}
