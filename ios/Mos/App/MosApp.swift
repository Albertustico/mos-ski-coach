import MosStore
import SwiftData
import SwiftUI

@main
struct MosApp: App {
    /// Not empty: a requested deletion is not complete, and the app model must not be created.
    @State private var notErased = ErasureAtLaunch.failed

    var body: some Scene {
        WindowGroup {
            if notErased.isEmpty {
                AltoRoot()
            } else {
                ErasureFailedView(failed: $notErased).preferredColorScheme(.light)
            }
        }
    }
}

private struct AltoRoot: View {
    private let model = CoachDevice.model
    var body: some View {
        RootView()
            .environment(model)
            .modelContainer(model.store.container)
            .id(model.storeOpened)          // another database: no screen may hold on to what it had from the first one
            .preferredColorScheme(.light)
            .tint(MosColor.iceBlue)
    }
}
