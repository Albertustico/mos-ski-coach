import MosStore
import SwiftData
import SwiftUI
import UserNotifications

@main
struct MosApp: App {
    @State private var suite: Suite
    @Environment(\.scenePhase) private var phase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        _suite = State(initialValue: Suite(ski: AppModel()))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(suite.ski)
                .environment(suite)
                .environment(suite.router)
                .modelContainer(suite.ski.store.container)
                .preferredColorScheme(ThemeStore.shared.palette.dark ? .dark : .light)
                .tint(MosColor.mint)
                .overlay { if phase != .active && suite.vault.open { PrivacyCover() } }
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .active: suite.fire(.tick)
                Task { await suite.syncBridge() }
            case .background:
                suite.vault.lock()
                try? suite.db.save()
            default: break
            }
        }
    }
}

/// iOS takes a picture of the app for the app switcher. Nothing from the vault may be on it.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            MosColor.background.ignoresSafeArea()
            Label("MO'S ist geschützt", systemImage: "lock.fill").font(MosFont.of(20, .semibold)).foregroundStyle(MosColor.text)
        }
    }
}
