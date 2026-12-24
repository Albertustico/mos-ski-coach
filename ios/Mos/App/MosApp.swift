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
                RootView()
                    .environment(CoachDevice.model)
                    .modelContainer(CoachDevice.model.store.container)
                    .preferredColorScheme(.light)
                    .tint(MosColor.iceBlue)
            } else {
                ErasureFailedView(failed: $notErased).preferredColorScheme(.light)
            }
        }
    }
}
